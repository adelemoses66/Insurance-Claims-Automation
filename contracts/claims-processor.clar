;; Insurance Claims Automation - Claims Processor Contract
;; Automated insurance with parametric triggers and instant payouts

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-policy-expired (err u103))
(define-constant err-claim-exists (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-insufficient-coverage (err u106))

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var claim-counter uint u0)

;; Data Maps

;; Insurance policies
(define-map policies
  uint
  {
    policy-holder: principal,
    coverage-amount: uint,
    premium-paid: uint,
    start-block: uint,
    end-block: uint,
    policy-type: (string-ascii 50),
    is-active: bool,
    claims-paid: uint
  }
)

;; Claims records
(define-map claims
  uint
  {
    policy-id: uint,
    claimant: principal,
    claim-amount: uint,
    submitted-at: uint,
    status: (string-ascii 20),
    processed-at: uint,
    trigger-data: (string-ascii 200)
  }
)

;; Oracle data for parametric triggers
(define-map oracle-data
  { data-type: (string-ascii 50), timestamp: uint }
  {
    value: uint,
    source: principal,
    verified: bool
  }
)

;; Claim disputes
(define-map disputes
  uint
  {
    claim-id: uint,
    raised-by: principal,
    reason: (string-ascii 200),
    raised-at: uint,
    resolved: bool
  }
)

;; Premium payments
(define-map premium-payments
  { policy-id: uint, payment-id: uint }
  {
    amount: uint,
    paid-at: uint,
    paid-by: principal
  }
)

;; Private Functions

(define-private (increment-policy-counter)
  (let ((current (var-get policy-counter)))
    (var-set policy-counter (+ current u1))
    current
  )
)

(define-private (increment-claim-counter)
  (let ((current (var-get claim-counter)))
    (var-set claim-counter (+ current u1))
    current
  )
)

(define-private (is-policy-active (policy-id uint))
  (match (map-get? policies policy-id)
    policy (and 
      (get is-active policy)
      (< stacks-block-height (get end-block policy))
    )
    false
  )
)

(define-private (calculate-payout (policy-id uint) (trigger-value uint))
  (match (map-get? policies policy-id)
    policy 
      (let ((coverage (get coverage-amount policy)))
        (if (> trigger-value u100)
          coverage
          (/ (* coverage trigger-value) u100)
        )
      )
    u0
  )
)

;; Public Functions

;; Issue a new insurance policy
(define-public (issue-policy (policy-holder principal) (coverage-amount uint) (premium uint) (duration uint) (policy-type (string-ascii 50)))
  (let ((policy-id (increment-policy-counter)))
    (if (not (is-eq tx-sender contract-owner))
      err-owner-only
      (begin
        (map-set policies policy-id {
          policy-holder: policy-holder,
          coverage-amount: coverage-amount,
          premium-paid: premium,
          start-block: stacks-block-height,
          end-block: (+ stacks-block-height duration),
          policy-type: policy-type,
          is-active: true,
          claims-paid: u0
        })
        (ok policy-id)
      )
    )
  )
)

;; Submit an insurance claim
(define-public (submit-claim (policy-id uint) (claim-amount uint) (trigger-data (string-ascii 200)))
  (let ((claim-id (increment-claim-counter)))
    (match (map-get? policies policy-id)
      policy (if (and (is-eq (get policy-holder policy) tx-sender) (is-policy-active policy-id))
        (if (<= claim-amount (- (get coverage-amount policy) (get claims-paid policy)))
          (begin
            (map-set claims claim-id {
              policy-id: policy-id,
              claimant: tx-sender,
              claim-amount: claim-amount,
              submitted-at: stacks-block-height,
              status: "pending",
              processed-at: u0,
              trigger-data: trigger-data
            })
            (ok claim-id)
          )
          err-insufficient-coverage
        )
        err-unauthorized
      )
      err-not-found
    )
  )
)

;; Process claim automatically
(define-public (process-claim (claim-id uint) (approved bool))
  (match (map-get? claims claim-id)
    claim (if (is-eq tx-sender contract-owner)
      (let (
        (new-status (if approved "approved" "rejected"))
      )
        (begin
          (map-set claims claim-id
            (merge claim {
              status: new-status,
              processed-at: stacks-block-height
            })
          )
          (if approved
            (match (map-get? policies (get policy-id claim))
              policy (begin
                (map-set policies (get policy-id claim)
                  (merge policy {
                    claims-paid: (+ (get claims-paid policy) (get claim-amount claim))
                  })
                )
                (ok true)
              )
              err-not-found
            )
            (ok true)
          )
        )
      )
      err-owner-only
    )
    err-not-found
  )
)

;; Trigger automatic payout based on oracle data
(define-public (trigger-payout (claim-id uint) (trigger-value uint))
  (match (map-get? claims claim-id)
    claim (if (is-eq tx-sender contract-owner)
      (let (
        (payout-amount (calculate-payout (get policy-id claim) trigger-value))
      )
        (begin
          (map-set claims claim-id
            (merge claim {
              status: "paid",
              processed-at: stacks-block-height
            })
          )
          (ok payout-amount)
        )
      )
      err-owner-only
    )
    err-not-found
  )
)

;; Cancel policy
(define-public (cancel-policy (policy-id uint))
  (match (map-get? policies policy-id)
    policy (if (or (is-eq tx-sender (get policy-holder policy)) (is-eq tx-sender contract-owner))
      (begin
        (map-set policies policy-id
          (merge policy { is-active: false })
        )
        (ok true)
      )
      err-unauthorized
    )
    err-not-found
  )
)

;; Update oracle data
(define-public (update-oracle-data (data-type (string-ascii 50)) (value uint))
  (if (not (is-eq tx-sender contract-owner))
    err-owner-only
    (begin
      (map-set oracle-data
        { data-type: data-type, timestamp: stacks-block-height }
        {
          value: value,
          source: tx-sender,
          verified: true
        }
      )
      (ok true)
    )
  )
)

;; Raise a dispute
(define-public (raise-dispute (claim-id uint) (reason (string-ascii 200)))
  (match (map-get? claims claim-id)
    claim (if (is-eq tx-sender (get claimant claim))
      (begin
        (map-set disputes claim-id {
          claim-id: claim-id,
          raised-by: tx-sender,
          reason: reason,
          raised-at: stacks-block-height,
          resolved: false
        })
        (ok true)
      )
      err-unauthorized
    )
    err-not-found
  )
)

;; Resolve dispute
(define-public (resolve-dispute (claim-id uint) (resolution (string-ascii 20)))
  (match (map-get? disputes claim-id)
    dispute (if (is-eq tx-sender contract-owner)
      (begin
        (map-set disputes claim-id
          (merge dispute { resolved: true })
        )
        (map-set claims claim-id
          (merge (unwrap-panic (map-get? claims claim-id)) {
            status: resolution
          })
        )
        (ok true)
      )
      err-owner-only
    )
    err-not-found
  )
)

;; Record premium payment
(define-public (record-premium-payment (policy-id uint) (payment-id uint) (amount uint))
  (match (map-get? policies policy-id)
    policy (if (is-eq tx-sender (get policy-holder policy))
      (begin
        (map-set premium-payments
          { policy-id: policy-id, payment-id: payment-id }
          {
            amount: amount,
            paid-at: stacks-block-height,
            paid-by: tx-sender
          }
        )
        (ok true)
      )
      err-unauthorized
    )
    err-not-found
  )
)

;; Read-only Functions

(define-read-only (get-policy-info (policy-id uint))
  (ok (map-get? policies policy-id))
)

(define-read-only (get-claim-status (claim-id uint))
  (ok (map-get? claims claim-id))
)

(define-read-only (verify-eligibility (policy-id uint) (claimant principal))
  (match (map-get? policies policy-id)
    policy (ok (and
      (is-eq (get policy-holder policy) claimant)
      (is-policy-active policy-id)
      (< (get claims-paid policy) (get coverage-amount policy))
    ))
    (ok false)
  )
)

(define-read-only (calculate-payout-public (policy-id uint) (trigger-value uint))
  (ok (calculate-payout policy-id trigger-value))
)

(define-read-only (get-coverage-remaining (policy-id uint))
  (match (map-get? policies policy-id)
    policy (ok (some (- (get coverage-amount policy) (get claims-paid policy))))
    (ok none)
  )
)

(define-read-only (get-oracle-data (data-type (string-ascii 50)) (timestamp uint))
  (ok (map-get? oracle-data { data-type: data-type, timestamp: timestamp }))
)

(define-read-only (get-dispute (claim-id uint))
  (ok (map-get? disputes claim-id))
)

(define-read-only (get-premium-payment (policy-id uint) (payment-id uint))
  (ok (map-get? premium-payments { policy-id: policy-id, payment-id: payment-id }))
)

(define-read-only (get-policy-counter)
  (ok (var-get policy-counter))
)

(define-read-only (get-claim-counter)
  (ok (var-get claim-counter))
)

;; title: claims-processor
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;


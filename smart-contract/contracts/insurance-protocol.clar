;; Smart Contract Insurance Protocol
;; A decentralized insurance system for smart contract coverage

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-policy-expired (err u105))
(define-constant err-policy-active (err u106))
(define-constant err-claim-exists (err u107))
(define-constant err-unauthorized (err u108))
(define-constant err-invalid-status (err u109))
(define-constant err-invalid-evidence (err u110))
(define-constant err-invalid-parameter (err u111))

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var claim-counter uint u0)
(define-data-var total-pool uint u0)
(define-data-var min-premium uint u1000000)
(define-data-var max-coverage uint u100000000)

;; Data Maps
(define-map policies
  uint
  {
    owner: principal,
    coverage: uint,
    premium: uint,
    start-block: uint,
    end-block: uint,
    active: bool,
    claimed: bool
  }
)

(define-map claims
  uint
  {
    policy-id: uint,
    claimant: principal,
    amount: uint,
    timestamp: uint,
    status: (string-ascii 20),
    evidence: (string-ascii 256)
  }
)

(define-map user-policies principal (list 50 uint))
(define-map pool-contributions principal uint)

;; Read-only functions
(define-read-only (get-policy (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-claim (claim-id uint))
  (map-get? claims claim-id)
)

(define-read-only (get-user-policies (user principal))
  (default-to (list) (map-get? user-policies user))
)

(define-read-only (get-pool-balance)
  (var-get total-pool)
)

(define-read-only (get-contribution (user principal))
  (default-to u0 (map-get? pool-contributions user))
)

(define-read-only (get-policy-count)
  (var-get policy-counter)
)

(define-read-only (get-min-premium)
  (var-get min-premium)
)

(define-read-only (get-max-coverage)
  (var-get max-coverage)
)

(define-read-only (is-policy-valid (policy-id uint))
  (match (map-get? policies policy-id)
    policy (and (get active policy) 
                (< block-height (get end-block policy))
                (not (get claimed policy)))
    false
  )
)

;; Private functions
(define-private (add-to-user-policies (user principal) (policy-id uint))
  (let ((current-policies (get-user-policies user)))
    (map-set user-policies user (unwrap-panic (as-max-len? (append current-policies policy-id) u50)))
  )
)

(define-private (validate-evidence (evidence (string-ascii 256)))
  (let ((evidence-len (len evidence)))
    (and (> evidence-len u0) (<= evidence-len u256))
  )
)

(define-private (is-valid-premium (amount uint))
  (and (> amount u0) 
       (>= amount u100000) 
       (<= amount u1000000000))
)

(define-private (is-valid-coverage (amount uint))
  (and (> amount u0) 
       (<= amount u10000000000))
)

;; Public functions
(define-public (contribute-to-pool (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount u100000000) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set total-pool (+ (var-get total-pool) amount))
    (map-set pool-contributions tx-sender 
      (+ (get-contribution tx-sender) amount))
    (ok amount)
  )
)

(define-public (create-policy (coverage uint) (duration uint))
  (let
    (
      (policy-id (+ (var-get policy-counter) u1))
      (premium (/ (* coverage u10) u100))
      (start-block block-height)
      (end-block (+ block-height duration))
    )
    (asserts! (>= coverage (var-get min-premium)) err-invalid-amount)
    (asserts! (<= coverage (var-get max-coverage)) err-invalid-amount)
    (asserts! (> duration u0) err-invalid-amount)
    (asserts! (<= duration u52560) err-invalid-amount)
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    (var-set total-pool (+ (var-get total-pool) premium))
    (map-set policies policy-id
      {
        owner: tx-sender,
        coverage: coverage,
        premium: premium,
        start-block: start-block,
        end-block: end-block,
        active: true,
        claimed: false
      }
    )
    (add-to-user-policies tx-sender policy-id)
    (var-set policy-counter policy-id)
    (ok policy-id)
  )
)

(define-public (file-claim (policy-id uint) (claim-amount uint) (evidence (string-ascii 256)))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (claim-id (+ (var-get claim-counter) u1))
      (validated-evidence evidence)
    )
    (asserts! (is-eq tx-sender (get owner policy)) err-unauthorized)
    (asserts! (get active policy) err-policy-expired)
    (asserts! (not (get claimed policy)) err-claim-exists)
    (asserts! (<= claim-amount (get coverage policy)) err-invalid-amount)
    (asserts! (> claim-amount u0) err-invalid-amount)
    (asserts! (< block-height (get end-block policy)) err-policy-expired)
    (asserts! (validate-evidence validated-evidence) err-invalid-evidence)
    (map-set claims claim-id
      {
        policy-id: policy-id,
        claimant: tx-sender,
        amount: claim-amount,
        timestamp: block-height,
        status: "pending",
        evidence: validated-evidence
      }
    )
    (var-set claim-counter claim-id)
    (ok claim-id)
  )
)

(define-public (approve-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims claim-id) err-not-found))
      (policy-id (get policy-id claim))
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (claim-amount (get amount claim))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status claim) "pending") err-invalid-status)
    (asserts! (>= (var-get total-pool) claim-amount) err-insufficient-funds)
    (try! (as-contract (stx-transfer? claim-amount tx-sender (get claimant claim))))
    (var-set total-pool (- (var-get total-pool) claim-amount))
    (map-set claims claim-id (merge claim {status: "approved"}))
    (map-set policies policy-id (merge policy {claimed: true, active: false}))
    (ok true)
  )
)

(define-public (reject-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims claim-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status claim) "pending") err-invalid-status)
    (map-set claims claim-id (merge claim {status: "rejected"}))
    (ok true)
  )
)

(define-public (cancel-policy (policy-id uint))
  (let
    (
      (policy (unwrap! (map-get? policies policy-id) err-not-found))
      (refund (/ (get premium policy) u2))
    )
    (asserts! (is-eq tx-sender (get owner policy)) err-unauthorized)
    (asserts! (get active policy) err-policy-expired)
    (asserts! (not (get claimed policy)) err-claim-exists)
    (asserts! (>= (var-get total-pool) refund) err-insufficient-funds)
    (try! (as-contract (stx-transfer? refund tx-sender (get owner policy))))
    (var-set total-pool (- (var-get total-pool) refund))
    (map-set policies policy-id (merge policy {active: false}))
    (ok refund)
  )
)

(define-public (set-min-premium (new-min uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-premium new-min) err-invalid-parameter)
    (asserts! (< new-min (var-get max-coverage)) err-invalid-parameter)
    (var-set min-premium new-min)
    (ok true)
  )
)

(define-public (set-max-coverage (new-max uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-coverage new-max) err-invalid-parameter)
    (asserts! (> new-max (var-get min-premium)) err-invalid-parameter)
    (var-set max-coverage new-max)
    (ok true)
  )
)

(define-public (withdraw-excess (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (var-get total-pool)) err-insufficient-funds)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (var-set total-pool (- (var-get total-pool) amount))
    (ok amount)
  )
)
;; shared-tanker-logistics.clar
;;
;; This contract allows multiple independent petrol stations to coordinate and share
;; the cost of a full fuel tanker delivery. It manages the lifecycle of a "tanker pool"
;; from formation to payment release.

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;;;;;;;; Constants ;;;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_POOL_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_IN_POOL (err u102))
(define-constant ERR_POOL_LOCKED (err u103))
(define-constant ERR_NOT_IN_POOL (err u104))
(define-constant ERR_POOL_NOT_LOCKED (err u105))
(define-constant ERR_INSUFFICIENT_CAPACITY (err u106))
(define-constant ERR_DELIVERY_ALREADY_CONFIRMED (err u107))
(define-constant ERR_NOT_LOGISTICS_PROVIDER (err u108))
(define-constant ERR_PAYMENT_NOT_READY (err u109))
(define-constant ERR_INVALID_POOL_STATUS (err u110))
(define-constant ERR_ALREADY_FUNDED (err u111))
(define-constant ERR_TRANSFER_FAILED (err u112))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;;;;;; Data Storage ;;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Pool status enumeration values
(define-constant POOL_STATUS_OPEN "Open")
(define-constant POOL_STATUS_LOCKED "Locked")
(define-constant POOL_STATUS_FUNDED "Funded")
(define-constant POOL_STATUS_DELIVERED "Delivered")
(define-constant POOL_STATUS_PAID "Paid")

;; Participant information structure
(define-map participant-info principal
  {
    pool-id: uint,
    amount-liters: uint,
    funded: bool,
    confirmed-delivery: bool
  }
)

;; Tanker pool information structure
(define-map pools uint
  {
    status: (string-ascii 16),
    logistics-provider: (optional principal),
    total-cost: uint,
    total-liters-capacity: uint,
    current-liters-committed: uint,
    num-participants: uint,
    num-funded: uint,
    num-confirmed: uint
  }
)

;; Track which participants are in a pool
(define-map pool-participants uint (list 100 principal))

;; Counter for unique pool IDs
(define-data-var next-pool-id uint u0)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;;;;;; Pool Management ;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; @desc Creates a new, open tanker pool. Can be called by anyone.
;; @param tanker-capacity-liters: The total capacity of the tanker.
;; @returns (response uint) The new pool ID.
(define-public (create-pool (tanker-capacity-liters uint))
  (let
    (
      (pool-id (var-get next-pool-id))
    )
    (map-set pools pool-id
      {
        status: POOL_STATUS_OPEN,
        logistics-provider: none,
        total-cost: u0,
        total-liters-capacity: tanker-capacity-liters,
        current-liters-committed: u0,
        num-participants: u0,
        num-funded: u0,
        num-confirmed: u0
      }
    )
    (map-set pool-participants pool-id (list))
    (var-set next-pool-id (+ pool-id u1))
    (print { action: "create-pool", pool-id: pool-id, creator: tx-sender })
    (ok pool-id)
  )
)

;; @desc A station owner joins a pool with a request for a certain amount of fuel.
;; @param pool-id: The ID of the pool to join.
;; @param amount-liters: The amount of fuel requested.
;; @returns (response bool)
(define-public (join-pool (pool-id uint) (amount-liters uint))
  (let
    (
      (pool-option (map-get? pools pool-id))
    )
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let
      (
        (pool (unwrap-panic pool-option))
      )
      (asserts! (is-eq (get status pool) POOL_STATUS_OPEN) ERR_POOL_LOCKED)
      (asserts! (is-none (map-get? participant-info tx-sender)) ERR_ALREADY_IN_POOL)

      (let
        (
          (new-committed-liters (+ (get current-liters-committed pool) amount-liters))
        )
        (asserts! (<= new-committed-liters (get total-liters-capacity pool)) ERR_INSUFFICIENT_CAPACITY)

        (map-set participant-info tx-sender
          {
            pool-id: pool-id,
            amount-liters: amount-liters,
            funded: false,
            confirmed-delivery: false
          }
        )

        (let
          (
            (current-participants (default-to (list) (map-get? pool-participants pool-id)))
            (new-participants (unwrap! (as-max-len? (append current-participants tx-sender) u100) ERR_INSUFFICIENT_CAPACITY))
          )
          (map-set pool-participants pool-id new-participants)
          (map-set pools pool-id
            (merge pool
              {
                current-liters-committed: new-committed-liters,
                num-participants: (+ (get num-participants pool) u1)
              }
            )
          )
          (print { action: "join-pool", pool-id: pool-id, station: tx-sender, amount: amount-liters })
          (ok true)
        )
      )
    )
  )
)

;; @desc A logistics provider locks the pool, setting the total cost. This prevents new members from joining.
;; @param pool-id: The ID of the pool to lock.
;; @param cost: The total cost for the delivery in microSTX.
;; @returns (response bool)
(define-public (lock-pool-and-set-cost (pool-id uint) (cost uint))
  (let
    (
      (pool-option (map-get? pools pool-id))
    )
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let
      (
        (pool (unwrap-panic pool-option))
      )
      (asserts! (is-eq (get status pool) POOL_STATUS_OPEN) ERR_POOL_LOCKED)
      (asserts! (> (get num-participants pool) u0) ERR_INSUFFICIENT_CAPACITY)

      (map-set pools pool-id
        (merge pool
          {
            status: POOL_STATUS_LOCKED,
            logistics-provider: (some tx-sender),
            total-cost: cost
          }
        )
      )
      (print { action: "lock-pool", pool-id: pool-id, provider: tx-sender, cost: cost })
      (ok true)
    )
  )
)

;; @desc A participant funds their share of the locked pool.
;; @param pool-id: The ID of the pool.
;; @returns (response bool)
(define-public (fund-share (pool-id uint))
  (let
    (
      (pool-option (map-get? pools pool-id))
    )
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let
      (
        (pool (unwrap-panic pool-option))
      )
      (asserts! (is-eq (get status pool) POOL_STATUS_LOCKED) ERR_POOL_NOT_LOCKED)

      (let
        (
          (participant-option (map-get? participant-info tx-sender))
        )
        (asserts! (is-some participant-option) ERR_NOT_IN_POOL)

        (let
          (
            (participant (unwrap-panic participant-option))
          )
          (asserts! (is-eq (get pool-id participant) pool-id) ERR_NOT_IN_POOL)
          (asserts! (not (get funded participant)) ERR_ALREADY_FUNDED)

          (let
            (
              (cost-share (/ (* (get total-cost pool) (get amount-liters participant)) (get current-liters-committed pool)))
            )
            (try! (stx-transfer? cost-share tx-sender (as-contract tx-sender)))
            (map-set participant-info tx-sender (merge participant { funded: true }))

            (let
              (
                (updated-pool (merge pool { num-funded: (+ (get num-funded pool) u1) }))
              )
              (map-set pools pool-id updated-pool)
              (try! (check-and-update-funded-status pool-id))
              (print { action: "fund-share", pool-id: pool-id, station: tx-sender, amount: cost-share })
              (ok true)
            )
          )
        )
      )
    )
  )
)

;; @desc A participant confirms they have received their fuel delivery.
;; @param pool-id: The ID of the pool.
;; @returns (response bool)
(define-public (confirm-delivery (pool-id uint))
  (let
    (
      (pool-option (map-get? pools pool-id))
    )
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let
      (
        (pool (unwrap-panic pool-option))
      )
      (asserts! (is-eq (get status pool) POOL_STATUS_FUNDED) ERR_INVALID_POOL_STATUS)

      (let
        (
          (participant-option (map-get? participant-info tx-sender))
        )
        (asserts! (is-some participant-option) ERR_NOT_IN_POOL)

        (let
          (
            (participant (unwrap-panic participant-option))
          )
          (asserts! (is-eq (get pool-id participant) pool-id) ERR_NOT_IN_POOL)
          (asserts! (not (get confirmed-delivery participant)) ERR_DELIVERY_ALREADY_CONFIRMED)

          (map-set participant-info tx-sender (merge participant { confirmed-delivery: true }))

          (let
            (
              (updated-pool (merge pool { num-confirmed: (+ (get num-confirmed pool) u1) }))
            )
            (map-set pools pool-id updated-pool)
            (try! (check-and-release-payment pool-id))
            (print { action: "confirm-delivery", pool-id: pool-id, station: tx-sender })
            (ok true)
          )
        )
      )
    )
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;; Private Helper Functions ;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; @desc (private) Checks if all participants have funded. If so, updates pool status.
(define-private (check-and-update-funded-status (pool-id uint))
  (match (map-get? pools pool-id)
    pool
    (if (is-eq (get num-funded pool) (get num-participants pool))
      (begin
        (map-set pools pool-id (merge pool { status: POOL_STATUS_FUNDED }))
        (print { action: "pool-fully-funded", pool-id: pool-id })
        (ok true)
      )
      (ok false)
    )
    ERR_POOL_NOT_FOUND
  )
)

;; @desc (private) Checks if all participants have confirmed delivery. If so, pays the provider.
(define-private (check-and-release-payment (pool-id uint))
  (let
    (
      (pool-option (map-get? pools pool-id))
    )
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let
      (
        (pool (unwrap-panic pool-option))
      )
      (if (is-eq (get num-confirmed pool) (get num-participants pool))
        (match (get logistics-provider pool)
          provider
          (let
            (
              (total-cost (get total-cost pool))
              (transfer-result (as-contract (stx-transfer? total-cost tx-sender provider)))
            )
            (asserts! (is-ok transfer-result) ERR_TRANSFER_FAILED)
            (map-set pools pool-id (merge pool { status: POOL_STATUS_PAID }))
            (print { action: "release-payment", pool-id: pool-id, provider: provider, amount: total-cost })
            (ok true)
          )
          ERR_NOT_LOGISTICS_PROVIDER
        )
        (ok false)
      )
    )
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;; Read-Only Functions ;;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; @desc Gets the full details of a specific pool.
(define-read-only (get-pool-details (pool-id uint))
  (map-get? pools pool-id)
)

;; @desc Gets participant information for a specific address.
(define-read-only (get-participant-info (participant principal))
  (map-get? participant-info participant)
)

;; @desc Gets list of participants in a pool.
(define-read-only (get-pool-participants (pool-id uint))
  (map-get? pool-participants pool-id)
)
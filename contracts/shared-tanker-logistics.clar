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
(define-constant ERR_INSUFFICIENT_FUNDS (err u106))
(define-constant ERR_DELIVERY_ALREADY_CONFIRMED (err u107))
(define-constant ERR_NOT_LOGISTICS_PROVIDER (err u108))
(define-constant ERR_PAYMENT_NOT_READY (err u109))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;;;;;; Data Storage ;;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; The structure for a participant's request in a pool
(define-tuple participant-info { amount-liters: uint, funded: bool, confirmed-delivery: bool })

;; The structure for a tanker pool
(define-tuple tanker-pool
  status (string-ascii 16) ;; "Open", "Locked", "Funded", "Delivered", "Paid"
  logistics-provider (optional principal)
  total-cost uint
  total-liters-capacity uint
  current-liters-committed uint
  participants (map principal participant-info)
)

;; A counter for unique pool IDs
(define-data-var next-pool-id uint u0)

;; Map of all tanker pools by ID
(define-map pools uint tanker-pool)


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
      (new-pool {
        status: "Open",
        logistics-provider: none,
        total-cost: u0,
        total-liters-capacity: tanker-capacity-liters,
        current-liters-committed: u0,
        participants: (map)
      })
    )
    (map-set pools pool-id new-pool)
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
  (let ((pool-option (map-get? pools pool-id)))
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let ((pool (unwrap-panic pool-option)))
      (asserts! (is-eq (get status pool) "Open") ERR_POOL_LOCKED)
      (let ((participants (get participants pool)))
        (asserts! (is-none (map-get? participants tx-sender)) ERR_ALREADY_IN_POOL)
        (let
          ((new-committed-liters (+ (get current-liters-committed pool) amount-liters)))
          (asserts! (<= new-committed-liters (get total-liters-capacity pool)) ERR_INSUFFICIENT_FUNDS) ;; Using this error for capacity

          (map-set participants tx-sender { amount-liters: amount-liters, funded: false, confirmed-delivery: false })
          (map-set pools pool-id
            (merge pool {
              current-liters-committed: new-committed-liters,
              participants: participants
            })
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
  (let ((pool-option (map-get? pools pool-id)))
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let ((pool (unwrap-panic pool-option)))
      (asserts! (is-eq (get status pool) "Open") ERR_POOL_LOCKED)
      (map-set pools pool-id
        (merge pool {
          status: "Locked",
          logistics-provider: (some tx-sender),
          total-cost: cost
        })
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
  (let ((pool-option (map-get? pools pool-id)))
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let ((pool (unwrap-panic pool-option)))
      (asserts! (is-eq (get status pool) "Locked") ERR_POOL_NOT_LOCKED)
      (let ((participants (get participants pool))
            (participant-info-option (map-get? participants tx-sender)))
        (asserts! (is-some participant-info-option) ERR_NOT_IN_POOL)
        (let ((participant-info (unwrap-panic participant-info-option)))
          (let ((cost-share (/ (* (get total-cost pool) (get amount-liters participant-info)) (get current-liters-committed pool))))
            (try! (stx-transfer? cost-share tx-sender (as-contract tx-sender)))
            (map-set participants tx-sender (merge participant-info { funded: true }))
            (map-set pools pool-id (merge pool { participants: participants }))
            (try! (check-and-update-funded-status pool-id))
            (print { action: "fund-share", pool-id: pool-id, station: tx-sender, amount: cost-share })
            (ok true)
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
  (let ((pool-option (map-get? pools pool-id)))
    (asserts! (is-some pool-option) ERR_POOL_NOT_FOUND)
    (let ((pool (unwrap-panic pool-option)))
      (asserts! (is-eq (get status pool) "Funded") ERR_POOL_NOT_LOCKED)
      (let ((participants (get participants pool))
            (participant-info-option (map-get? participants tx-sender)))
        (asserts! (is-some participant-info-option) ERR_NOT_IN_POOL)
        (let ((participant-info (unwrap-panic participant-info-option)))
          (asserts! (not (get confirmed-delivery participant-info)) ERR_DELIVERY_ALREADY_CONFIRMED)
          (map-set participants tx-sender (merge participant-info { confirmed-delivery: true }))
          (map-set pools pool-id (merge pool { participants: participants }))
          (try! (check-and-release-payment pool-id))
          (print { action: "confirm-delivery", pool-id: pool-id, station: tx-sender })
          (ok true)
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
  (let ((pool (unwrap! (map-get? pools pool-id) (panic "Pool not found"))))
    (if (is-fully-funded (get participants pool))
      (begin
        (map-set pools pool-id (merge pool { status: "Funded" }))
        (ok true)
      )
      (ok false)
    )
  )
)

;; @desc (private) Checks if all participants have confirmed delivery. If so, pays the provider.
(define-private (check-and-release-payment (pool-id uint))
  (let ((pool (unwrap! (map-get? pools pool-id) (panic "Pool not found"))))
    (if (all-deliveries-confirmed (get participants pool))
      (let ((provider (unwrap! (get logistics-provider pool) (panic "Provider not found")))
            (total-cost (get total-cost pool)))
        (try! (as-contract (stx-transfer? total-cost (as-contract tx-sender) provider)))
        (map-set pools pool-id (merge pool { status: "Paid" }))
        (print { action: "release-payment", pool-id: pool-id, provider: provider, amount: total-cost })
        (ok true)
      )
      (ok false)
    )
  )
)


;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;;;;;;;;; Read-Only & Helpers ;;;;;;;;;;;;;
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; @desc Gets the full details of a specific pool.
(define-read-only (get-pool-details (pool-id uint))
  (map-get? pools pool-id)
)

;; @desc (read-only helper) Checks if every participant in a map has funded.
(define-read-only (is-fully-funded (participants (map principal participant-info)))
  (map-reduce participants (is-funded) (and true))
)

;; @desc (read-only helper) Checks if every participant has confirmed delivery.
(define-read-only (all-deliveries-confirmed (participants (map principal participant-info)))
  (map-reduce participants (is-confirmed) (and true))
)

(define-private (is-funded (key principal) (value participant-info))
  (get funded value)
)

(define-private (is-confirmed (key principal) (value participant-info))
  (get confirmed-delivery value)
)
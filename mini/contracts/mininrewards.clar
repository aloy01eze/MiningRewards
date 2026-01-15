;; Liquidity Mining Rewards Contract
;; Incentivizes liquidity provision with time-weighted reward distribution

(define-constant CONTRACT_ADMIN tx-sender)
(define-constant ERR_ADMIN_ONLY (err u100))
(define-constant ERR_INSUFFICIENT_LIQUIDITY (err u101))
(define-constant ERR_MINING_POOL_MISSING (err u102))
(define-constant ERR_AMOUNT_ZERO_OR_NEGATIVE (err u103))
(define-constant ERR_POOL_INACTIVE (err u104))
(define-constant ERR_NO_PENDING_REWARD (err u105))
(define-constant ERR_INVALID_POOL_CONFIG (err u106))
(define-constant ERR_UNAUTHORIZED_ACCESS (err u107))
(define-constant MAX_BLOCK_DURATION u525600)

;; Mining pool data structure
(define-map mining-pools uint {
    pool-name: (string-ascii 50),
    reward-multiplier: uint,
    total-liquidity-deposited: uint,
    is-active: bool,
    genesis-block: uint,
    expiration-block: uint
})

;; Liquidity provider stakes
(define-map provider-positions { provider: principal, pool-id: uint } {
    liquidity-amount: uint,
    accrued-debt: uint,
    last-harvest-block: uint
})

;; Reward accumulation per pool
(define-map reward-accumulation uint {
    accumulated-rewards-per-unit: uint,
    last-update-block: uint,
    total-distributed-rewards: uint
})

(define-data-var next-mining-pool-id uint u1)

;; Initialize mining pool with security validations
(define-public (initialize-mining-pool (pool-name (string-ascii 50)) (reward-multiplier uint) (duration-blocks uint))
    (let ((pool-id (var-get next-mining-pool-id))
          (genesis-block stacks-block-height)
          (expiration-block (+ stacks-block-height duration-blocks)))
        (asserts! (is-eq tx-sender CONTRACT_ADMIN) ERR_ADMIN_ONLY)
        (asserts! (and (> reward-multiplier u0) (<= reward-multiplier u10000)) ERR_INVALID_POOL_CONFIG)
        (asserts! (and (> duration-blocks u0) (<= duration-blocks MAX_BLOCK_DURATION)) ERR_INVALID_POOL_CONFIG)
        (asserts! (> (len pool-name) u0) ERR_INVALID_POOL_CONFIG)
        
        (map-set mining-pools pool-id {
            pool-name: pool-name,
            reward-multiplier: reward-multiplier,
            total-liquidity-deposited: u0,
            is-active: true,
            genesis-block: genesis-block,
            expiration-block: expiration-block
        })
        
        (map-set reward-accumulation pool-id {
            accumulated-rewards-per-unit: u0,
            last-update-block: genesis-block,
            total-distributed-rewards: u0
        })
        
        (var-set next-mining-pool-id (+ pool-id u1))
        (ok pool-id)
    )
)

;; Deposit liquidity with automatic reward calculation
(define-public (deposit-liquidity (pool-id uint) (liquidity-amount uint))
    (let ((provider tx-sender)
          (pool-data (unwrap! (map-get? mining-pools pool-id) ERR_MINING_POOL_MISSING))
          (existing-position (default-to { liquidity-amount: u0, accrued-debt: u0, last-harvest-block: stacks-block-height } 
                                        (map-get? provider-positions { provider: provider, pool-id: pool-id }))))
        (asserts! (> liquidity-amount u0) ERR_AMOUNT_ZERO_OR_NEGATIVE)
        (asserts! (get is-active pool-data) ERR_POOL_INACTIVE)
        (asserts! (<= stacks-block-height (get expiration-block pool-data)) ERR_POOL_INACTIVE)
        
        ;; Update reward state before deposit
        (try! (update-reward-state pool-id))
        
        ;; Transfer liquidity to contract
        (try! (stx-transfer? liquidity-amount provider (as-contract tx-sender)))
        
        ;; Update provider position
        (let ((updated-amount (+ (get liquidity-amount existing-position) liquidity-amount))
              (reward-data (unwrap-panic (map-get? reward-accumulation pool-id))))
            (map-set provider-positions { provider: provider, pool-id: pool-id } {
                liquidity-amount: updated-amount,
                accrued-debt: (/ (* updated-amount (get accumulated-rewards-per-unit reward-data)) u1000000),
                last-harvest-block: stacks-block-height
            })
            
            ;; Update pool total
            (map-set mining-pools pool-id 
                (merge pool-data { total-liquidity-deposited: (+ (get total-liquidity-deposited pool-data) liquidity-amount) }))
            
            (ok updated-amount)
        )
    )
)

;; Withdraw liquidity with reward settlement
(define-public (withdraw-liquidity (pool-id uint) (withdrawal-amount uint))
    (let ((provider tx-sender))
        (asserts! (> pool-id u0) ERR_INVALID_POOL_CONFIG)
        (asserts! (< pool-id (var-get next-mining-pool-id)) ERR_MINING_POOL_MISSING)
        (asserts! (> withdrawal-amount u0) ERR_AMOUNT_ZERO_OR_NEGATIVE)
        
        (let ((pool-data (unwrap! (map-get? mining-pools pool-id) ERR_MINING_POOL_MISSING))
              (provider-stake (unwrap! (map-get? provider-positions { provider: provider, pool-id: pool-id }) ERR_INSUFFICIENT_LIQUIDITY)))
            (asserts! (>= (get liquidity-amount provider-stake) withdrawal-amount) ERR_INSUFFICIENT_LIQUIDITY)
            
            ;; Update rewards before withdrawal
            (try! (update-reward-state pool-id))
            (try! (harvest-rewards pool-id))
            
            ;; Return liquidity to provider
            (try! (as-contract (stx-transfer? withdrawal-amount tx-sender provider)))
            
            ;; Update position
            (let ((remaining-amount (- (get liquidity-amount provider-stake) withdrawal-amount)))
                (if (is-eq remaining-amount u0)
                    (map-delete provider-positions { provider: provider, pool-id: pool-id })
                    (map-set provider-positions { provider: provider, pool-id: pool-id }
                        (merge provider-stake { liquidity-amount: remaining-amount }))
                )
                
                ;; Update pool total
                (map-set mining-pools pool-id 
                    (merge pool-data { total-liquidity-deposited: (- (get total-liquidity-deposited pool-data) withdrawal-amount) }))
                
                (ok remaining-amount)
            )
        )
    )
)

;; Harvest accumulated rewards
(define-public (harvest-rewards (pool-id uint))
    (let ((provider tx-sender)
          (pool-data (unwrap! (map-get? mining-pools pool-id) ERR_MINING_POOL_MISSING))
          (provider-stake (unwrap! (map-get? provider-positions { provider: provider, pool-id: pool-id }) ERR_INSUFFICIENT_LIQUIDITY)))
        
        ;; Ensure reward calculations are current
        (try! (update-reward-state pool-id))
        
        (let ((reward-data (unwrap-panic (map-get? reward-accumulation pool-id)))
              (pending-reward (calculate-pending-reward provider pool-id)))
            (asserts! (> pending-reward u0) ERR_NO_PENDING_REWARD)
            
            ;; Distribute rewards
            (try! (as-contract (stx-transfer? pending-reward tx-sender provider)))
            
            ;; Reset debt for accurate future calculations
            (map-set provider-positions { provider: provider, pool-id: pool-id }
                (merge provider-stake { 
                    accrued-debt: (/ (* (get liquidity-amount provider-stake) (get accumulated-rewards-per-unit reward-data)) u1000000),
                    last-harvest-block: stacks-block-height
                }))
            
            (ok pending-reward)
        )
    )
)

;; Update reward accumulation state
(define-private (update-reward-state (pool-id uint))
    (let ((pool-data (unwrap! (map-get? mining-pools pool-id) ERR_MINING_POOL_MISSING))
          (reward-data (unwrap! (map-get? reward-accumulation pool-id) ERR_MINING_POOL_MISSING)))
        (if (and (get is-active pool-data) (> (get total-liquidity-deposited pool-data) u0))
            (let ((elapsed-blocks (- stacks-block-height (get last-update-block reward-data)))
                  (block-reward (get reward-multiplier pool-data))
                  (total-block-reward (* elapsed-blocks block-reward))
                  (reward-increment (/ (* total-block-reward u1000000) (get total-liquidity-deposited pool-data))))
                (map-set reward-accumulation pool-id {
                    accumulated-rewards-per-unit: (+ (get accumulated-rewards-per-unit reward-data) reward-increment),
                    last-update-block: stacks-block-height,
                    total-distributed-rewards: (+ (get total-distributed-rewards reward-data) total-block-reward)
                })
                (ok true)
            )
            (ok true)
        )
    )
)

;; Calculate pending rewards with precision
(define-private (calculate-pending-reward (provider principal) (pool-id uint))
    (match (map-get? provider-positions { provider: provider, pool-id: pool-id })
        position (match (map-get? reward-accumulation pool-id)
            reward-data (let ((gross-reward (/ (* (get liquidity-amount position) (get accumulated-rewards-per-unit reward-data)) u1000000)))
                            (if (> gross-reward (get accrued-debt position))
                                (- gross-reward (get accrued-debt position))
                                u0))
            u0)
        u0
    )
)

;; Admin function to deactivate pool
(define-public (deactivate-mining-pool (pool-id uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_ADMIN) ERR_ADMIN_ONLY)
        (asserts! (> pool-id u0) ERR_INVALID_POOL_CONFIG)
        (asserts! (< pool-id (var-get next-mining-pool-id)) ERR_MINING_POOL_MISSING)
        
        (let ((pool-data (unwrap! (map-get? mining-pools pool-id) ERR_MINING_POOL_MISSING)))
            (map-set mining-pools pool-id (merge pool-data { is-active: false }))
            (ok true)
        )
    )
)

;; Read-only functions
(define-read-only (get-mining-pool-details (pool-id uint))
    (map-get? mining-pools pool-id)
)

(define-read-only (get-provider-position (provider principal) (pool-id uint))
    (map-get? provider-positions { provider: provider, pool-id: pool-id })
)

(define-read-only (get-pending-reward (provider principal) (pool-id uint))
    (calculate-pending-reward provider pool-id)
)

(define-read-only (get-reward-accumulation-state (pool-id uint))
    (map-get? reward-accumulation pool-id)
)

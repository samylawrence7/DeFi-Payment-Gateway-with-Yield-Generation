;; DeFi Payment Gateway with Yield Generation
;; A smart contract that enables payments with automatic yield generation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-AUTHORIZED (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-PAYMENT-NOT-FOUND (err u104))
(define-constant ERR-PAYMENT-ALREADY-PROCESSED (err u105))
(define-constant ERR-INVALID-RECIPIENT (err u106))
(define-constant ERR-YIELD-CALCULATION-ERROR (err u107))
(define-constant ERR-WITHDRAWAL-FAILED (err u108))
(define-constant ERR-POOL-NOT-FOUND (err u109))
(define-constant ERR-POOL-INACTIVE (err u110))

;; Data Variables
(define-data-var total-locked-funds uint u0)
(define-data-var yield-rate uint u500) ;; 5% annual yield (500 basis points)
(define-data-var payment-counter uint u0)
(define-data-var protocol-fee uint u100) ;; 1% protocol fee
(define-data-var emergency-shutdown bool false)
(define-data-var time-counter uint u0) ;; Time simulation counter

;; Data Maps
(define-map user-balances principal uint)
(define-map user-yield-earned principal uint)
(define-map user-last-yield-claim principal uint)
(define-map payment-requests 
  uint 
  {
    payer: principal,
    recipient: principal,
    amount: uint,
    description: (string-ascii 256),
    status: (string-ascii 20),
    created-at: uint,
    processed-at: (optional uint)
  }
)
(define-map merchant-settings 
  principal 
  {
    is-active: bool,
    fee-rate: uint,
    auto-withdraw: bool
  }
)
(define-map yield-pools 
  (string-ascii 50) 
  {
    total-deposited: uint,
    yield-rate: uint,
    min-deposit: uint,
    is-active: bool
  }
)
(define-map user-pool-deposits 
  {user: principal, pool: (string-ascii 50)} 
  {
    amount: uint,
    deposit-time: uint,
    last-claim: uint
  }
)

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-authorized-user (user principal))
  (or (is-eq tx-sender user) (is-contract-owner))
)

;; Utility functions
(define-private (increment-time)
  (var-set time-counter (+ (var-get time-counter) u1))
)

(define-private (get-current-time)
  (begin
    (increment-time)
    (var-get time-counter)
  )
)

(define-private (calculate-yield (amount uint) (time-elapsed uint))
  (if (or (is-eq amount u0) (is-eq time-elapsed u0))
    u0
    (let (
      (annual-yield-rate (var-get yield-rate))
      (yearly-time-units u365) ;; Approximation for time units in a year
    )
      (/ (* (* amount annual-yield-rate) time-elapsed) (* yearly-time-units u10000))
    )
  )
)

;; Read-only functions
(define-read-only (get-user-balance (user principal))
  (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-user-yield-earned (user principal))
  (default-to u0 (map-get? user-yield-earned user))
)

(define-read-only (get-payment-details (payment-id uint))
  (map-get? payment-requests payment-id)
)

(define-read-only (get-total-locked-funds)
  (var-get total-locked-funds)
)

(define-read-only (get-yield-rate)
  (var-get yield-rate)
)

(define-read-only (get-protocol-fee)
  (var-get protocol-fee)
)

(define-read-only (get-merchant-settings (merchant principal))
  (map-get? merchant-settings merchant)
)

(define-read-only (get-pool-info (pool-name (string-ascii 50)))
  (map-get? yield-pools pool-name)
)

(define-read-only (get-user-pool-deposit (user principal) (pool-name (string-ascii 50)))
  (map-get? user-pool-deposits {user: user, pool: pool-name})
)

(define-read-only (get-emergency-status)
  (var-get emergency-shutdown)
)

(define-read-only (get-current-time-value)
  (var-get time-counter)
)

;; Private yield update function with proper error handling
(define-private (update-user-yield (user principal))
  (let (
    (current-balance (get-user-balance user))
    (last-claim (default-to (get-current-time) (map-get? user-last-yield-claim user)))
    (current-time (get-current-time))
    (time-elapsed (if (>= current-time last-claim) (- current-time last-claim) u0))
    (current-yield (get-user-yield-earned user))
    (new-yield (calculate-yield current-balance time-elapsed))
  )
    (if (> current-balance u0)
      (begin
        (map-set user-yield-earned user (+ current-yield new-yield))
        (map-set user-last-yield-claim user current-time)
        (ok true)
      )
      (ok false)
    )
  )
)

;; Core Payment Functions
(define-public (deposit-funds (amount uint))
  (let (
    (current-balance (get-user-balance tx-sender))
    (current-time (get-current-time))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user balance
    (map-set user-balances tx-sender (+ current-balance amount))
    
    ;; Update last yield claim time
    (map-set user-last-yield-claim tx-sender current-time)
    
    ;; Update total locked funds
    (var-set total-locked-funds (+ (var-get total-locked-funds) amount))
    
    (print {event: "funds-deposited", user: tx-sender, amount: amount, timestamp: current-time})
    (ok amount)
  )
)

(define-public (create-payment-request (recipient principal) (amount uint) (description (string-ascii 256)))
  (let (
    (payment-id (+ (var-get payment-counter) u1))
    (current-time (get-current-time))
    (user-balance (get-user-balance tx-sender))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (is-eq recipient tx-sender)) ERR-INVALID-RECIPIENT)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Create payment request
    (map-set payment-requests payment-id {
      payer: tx-sender,
      recipient: recipient,
      amount: amount,
      description: description,
      status: "pending",
      created-at: current-time,
      processed-at: none
    })
    
    ;; Update payment counter
    (var-set payment-counter payment-id)
    
    (print {event: "payment-request-created", payment-id: payment-id, payer: tx-sender, recipient: recipient, amount: amount})
    (ok payment-id)
  )
)

(define-public (process-payment (payment-id uint))
  (let (
    (payment (unwrap! (map-get? payment-requests payment-id) ERR-PAYMENT-NOT-FOUND))
    (payer (get payer payment))
    (recipient (get recipient payment))
    (amount (get amount payment))
    (payer-balance (get-user-balance payer))
    (recipient-balance (get-user-balance recipient))
    (protocol-fee-amount (/ (* amount (var-get protocol-fee)) u10000))
    (net-amount (- amount protocol-fee-amount))
    (current-time (get-current-time))
  )
    (asserts! (is-eq (get status payment) "pending") ERR-PAYMENT-ALREADY-PROCESSED)
    (asserts! (is-authorized-user payer) ERR-NOT-AUTHORIZED)
    (asserts! (>= payer-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update yields for both parties first
    (unwrap! (update-user-yield payer) ERR-YIELD-CALCULATION-ERROR)
    (unwrap! (update-user-yield recipient) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Update balances
    (map-set user-balances payer (- payer-balance amount))
    (map-set user-balances recipient (+ recipient-balance net-amount))
    
    ;; Update payment status
    (map-set payment-requests payment-id 
      (merge payment {
        status: "completed",
        processed-at: (some current-time)
      })
    )
    
    (print {event: "payment-processed", payment-id: payment-id, amount: amount, net-amount: net-amount, fee: protocol-fee-amount})
    (ok net-amount)
  )
)

;; Yield Generation Functions
(define-public (claim-yield)
  (let (
    (current-yield (get-user-yield-earned tx-sender))
    (current-balance (get-user-balance tx-sender))
  )
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user yield first
    (unwrap! (update-user-yield tx-sender) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Get updated yield amount
    (let (
      (updated-yield (get-user-yield-earned tx-sender))
    )
      (asserts! (> updated-yield u0) ERR-INVALID-AMOUNT)
      
      ;; Add yield to user balance
      (map-set user-balances tx-sender (+ current-balance updated-yield))
      
      ;; Reset yield earned
      (map-set user-yield-earned tx-sender u0)
      
      (print {event: "yield-claimed", user: tx-sender, amount: updated-yield})
      (ok updated-yield)
    )
  )
)

(define-public (compound-yield)
  (let (
    (current-yield (get-user-yield-earned tx-sender))
  )
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user yield first
    (unwrap! (update-user-yield tx-sender) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Get updated yield amount  
    (let (
      (updated-yield (get-user-yield-earned tx-sender))
    )
      (asserts! (> updated-yield u0) ERR-INVALID-AMOUNT)
      
      ;; Reset yield earned (it's now compounded into balance calculation)
      (map-set user-yield-earned tx-sender u0)
      
      (print {event: "yield-compounded", user: tx-sender, amount: updated-yield})
      (ok updated-yield)
    )
  )
)

;; Yield Pool Functions
(define-public (create-yield-pool (pool-name (string-ascii 50)) (pool-yield-rate uint) (min-deposit uint))
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (asserts! (> pool-yield-rate u0) ERR-INVALID-AMOUNT)
    (asserts! (> min-deposit u0) ERR-INVALID-AMOUNT)
    (asserts! (<= pool-yield-rate u5000) ERR-INVALID-AMOUNT) ;; Max 50% APY
    
    (map-set yield-pools pool-name {
      total-deposited: u0,
      yield-rate: pool-yield-rate,
      min-deposit: min-deposit,
      is-active: true
    })
    
    (print {event: "pool-created", pool: pool-name, yield-rate: pool-yield-rate, min-deposit: min-deposit})
    (ok true)
  )
)

(define-public (deposit-to-pool (pool-name (string-ascii 50)) (amount uint))
  (let (
    (pool (unwrap! (map-get? yield-pools pool-name) ERR-POOL-NOT-FOUND))
    (user-balance (get-user-balance tx-sender))
    (current-time (get-current-time))
    (existing-deposit (get-user-pool-deposit tx-sender pool-name))
  )
    (asserts! (get is-active pool) ERR-POOL-INACTIVE)
    (asserts! (>= amount (get min-deposit pool)) ERR-INVALID-AMOUNT)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user yield before changing balance
    (unwrap! (update-user-yield tx-sender) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Update user balance
    (map-set user-balances tx-sender (- user-balance amount))
    
    ;; Update pool deposit
    (match existing-deposit
      existing-record (map-set user-pool-deposits {user: tx-sender, pool: pool-name} 
        (merge existing-record {
          amount: (+ (get amount existing-record) amount),
          deposit-time: current-time
        }))
      (map-set user-pool-deposits {user: tx-sender, pool: pool-name} {
        amount: amount,
        deposit-time: current-time,
        last-claim: current-time
      })
    )
    
    ;; Update pool total
    (map-set yield-pools pool-name 
      (merge pool {
        total-deposited: (+ (get total-deposited pool) amount)
      }))
    
    (print {event: "pool-deposit", user: tx-sender, pool: pool-name, amount: amount})
    (ok amount)
  )
)

(define-public (withdraw-from-pool (pool-name (string-ascii 50)) (amount uint))
  (let (
    (deposit-record (unwrap! (get-user-pool-deposit tx-sender pool-name) ERR-PAYMENT-NOT-FOUND))
    (deposited-amount (get amount deposit-record))
    (user-balance (get-user-balance tx-sender))
    (pool (unwrap! (map-get? yield-pools pool-name) ERR-POOL-NOT-FOUND))
  )
    (asserts! (>= deposited-amount amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user yield before changing balance
    (unwrap! (update-user-yield tx-sender) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Update user balance
    (map-set user-balances tx-sender (+ user-balance amount))
    
    ;; Update pool deposit
    (if (is-eq deposited-amount amount)
      ;; Remove deposit record if withdrawing all
      (map-delete user-pool-deposits {user: tx-sender, pool: pool-name})
      ;; Update deposit record
      (map-set user-pool-deposits {user: tx-sender, pool: pool-name} 
        (merge deposit-record {
          amount: (- deposited-amount amount)
        }))
    )
    
    ;; Update pool total
    (map-set yield-pools pool-name 
      (merge pool {
        total-deposited: (- (get total-deposited pool) amount)
      }))
    
    (print {event: "pool-withdrawal", user: tx-sender, pool: pool-name, amount: amount})
    (ok amount)
  )
)

(define-public (claim-pool-yield (pool-name (string-ascii 50)))
  (let (
    (deposit-record (unwrap! (get-user-pool-deposit tx-sender pool-name) ERR-PAYMENT-NOT-FOUND))
    (pool (unwrap! (map-get? yield-pools pool-name) ERR-POOL-NOT-FOUND))
    (deposited-amount (get amount deposit-record))
    (last-claim (get last-claim deposit-record))
    (current-time (get-current-time))
    (time-elapsed (- current-time last-claim))
    (pool-yield-rate (get yield-rate pool))
    (yield-amount (calculate-yield deposited-amount time-elapsed))
    (user-balance (get-user-balance tx-sender))
  )
    (asserts! (get is-active pool) ERR-POOL-INACTIVE)
    (asserts! (> yield-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user balance with yield
    (map-set user-balances tx-sender (+ user-balance yield-amount))
    
    ;; Update last claim time
    (map-set user-pool-deposits {user: tx-sender, pool: pool-name}
      (merge deposit-record {last-claim: current-time}))
    
    (print {event: "pool-yield-claimed", user: tx-sender, pool: pool-name, amount: yield-amount})
    (ok yield-amount)
  )
)

;; Merchant Functions
(define-public (register-merchant (fee-rate uint) (auto-withdraw bool))
  (begin
    (asserts! (<= fee-rate u1000) ERR-INVALID-AMOUNT) ;; Max 10% fee
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    (map-set merchant-settings tx-sender {
      is-active: true,
      fee-rate: fee-rate,
      auto-withdraw: auto-withdraw
    })
    
    (print {event: "merchant-registered", merchant: tx-sender, fee-rate: fee-rate})
    (ok true)
  )
)

(define-public (update-merchant-settings (fee-rate uint) (auto-withdraw bool))
  (let (
    (current-settings (unwrap! (map-get? merchant-settings tx-sender) ERR-NOT-AUTHORIZED))
  )
    (asserts! (<= fee-rate u1000) ERR-INVALID-AMOUNT)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    (map-set merchant-settings tx-sender {
      is-active: (get is-active current-settings),
      fee-rate: fee-rate,
      auto-withdraw: auto-withdraw
    })
    
    (print {event: "merchant-settings-updated", merchant: tx-sender, fee-rate: fee-rate})
    (ok true)
  )
)

(define-public (deactivate-merchant)
  (let (
    (current-settings (unwrap! (map-get? merchant-settings tx-sender) ERR-NOT-AUTHORIZED))
  )
    (map-set merchant-settings tx-sender 
      (merge current-settings {is-active: false}))
    
    (print {event: "merchant-deactivated", merchant: tx-sender})
    (ok true)
  )
)

;; Withdrawal Functions
(define-public (withdraw-funds (amount uint))
  (let (
    (user-balance (get-user-balance tx-sender))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (not (var-get emergency-shutdown)) ERR-NOT-AUTHORIZED)
    
    ;; Update user yield before withdrawal
    (unwrap! (update-user-yield tx-sender) ERR-YIELD-CALCULATION-ERROR)
    
    ;; Update user balance
    (map-set user-balances tx-sender (- user-balance amount))
    
    ;; Update total locked funds
    (var-set total-locked-funds (- (var-get total-locked-funds) amount))
    
    (print {event: "funds-withdrawn", user: tx-sender, amount: amount})
    (ok amount)
  )
)

(define-public (emergency-withdraw-all)
  (let (
    (user-balance (get-user-balance tx-sender))
    (user-yield (get-user-yield-earned tx-sender))
    (total-amount (+ user-balance user-yield))
  )
    (asserts! (var-get emergency-shutdown) ERR-NOT-AUTHORIZED)
    (asserts! (> total-amount u0) ERR-INSUFFICIENT-BALANCE)
    
    ;; Reset user balances
    (map-set user-balances tx-sender u0)
    (map-set user-yield-earned tx-sender u0)
    
    ;; Update total locked funds
    (var-set total-locked-funds (- (var-get total-locked-funds) user-balance))
    
    (print {event: "emergency-withdrawal", user: tx-sender, amount: total-amount})
    (ok total-amount)
  )
)

;; Admin Functions
(define-public (set-yield-rate (new-rate uint))
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (asserts! (<= new-rate u5000) ERR-INVALID-AMOUNT) ;; Max 50% yield
    
    (var-set yield-rate new-rate)
    (print {event: "yield-rate-updated", new-rate: new-rate})
    (ok new-rate)
  )
)

(define-public (set-protocol-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (asserts! (<= new-fee u500) ERR-INVALID-AMOUNT) ;; Max 5% protocol fee
    
    (var-set protocol-fee new-fee)
    (print {event: "protocol-fee-updated", new-fee: new-fee})
    (ok new-fee)
  )
)

(define-public (toggle-emergency-shutdown)
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    
    (var-set emergency-shutdown (not (var-get emergency-shutdown)))
    (print {event: "emergency-shutdown-toggled", status: (var-get emergency-shutdown)})
    (ok (var-get emergency-shutdown))
  )
)

(define-public (deactivate-pool (pool-name (string-ascii 50)))
  (let (
    (pool (unwrap! (map-get? yield-pools pool-name) ERR-POOL-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    
    (map-set yield-pools pool-name 
      (merge pool {is-active: false}))
    
    (print {event: "pool-deactivated", pool: pool-name})
    (ok true)
  )
)

(define-public (reactivate-pool (pool-name (string-ascii 50)))
  (let (
    (pool (unwrap! (map-get? yield-pools pool-name) ERR-POOL-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    
    (map-set yield-pools pool-name 
      (merge pool {is-active: true}))
    
    (print {event: "pool-reactivated", pool: pool-name})
    (ok true)
  )
)

;; Initialize default pools
(define-public (initialize-default-pools)
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    
    ;; Create stable yield pool
    (unwrap! (create-yield-pool "stable-yield" u300 u1000) ERR-YIELD-CALCULATION-ERROR) ;; 3% APY, min 1000 units
    
    ;; Create high yield pool
    (unwrap! (create-yield-pool "high-yield" u800 u5000) ERR-YIELD-CALCULATION-ERROR) ;; 8% APY, min 5000 units
    
    ;; Create premium pool
    (unwrap! (create-yield-pool "premium-yield" u1200 u10000) ERR-YIELD-CALCULATION-ERROR) ;; 12% APY, min 10000 units
    
    (print {event: "default-pools-initialized"})
    (ok true)
  )
)
;; Payment Escrow Smart Contract
;; Manages secure payment deposits and releases for telemedicine consultations
;; Provides escrow protection for both patients and healthcare providers

;; ==== CONSTANTS ====

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-payment-exists (err u105))
(define-constant err-insufficient-funds (err u106))
(define-constant err-payment-released (err u107))
(define-constant err-dispute-active (err u108))
(define-constant err-invalid-consultation (err u109))

;; Payment status constants
(define-constant status-pending "PENDING")
(define-constant status-escrowed "ESCROWED")
(define-constant status-released "RELEASED")
(define-constant status-refunded "REFUNDED")
(define-constant status-disputed "DISPUTED")
(define-constant status-cancelled "CANCELLED")

;; Platform settings
(define-constant platform-fee-rate u5) ;; 5% platform fee
(define-constant dispute-fee-rate u2) ;; 2% additional dispute fee
(define-constant auto-release-window u86400) ;; 24 hours in seconds
(define-constant max-consultation-amount u10000000) ;; 10 STX max
(define-constant min-consultation-amount u100000) ;; 0.1 STX min

;; ==== DATA VARIABLES ====

(define-data-var next-payment-id uint u1)
(define-data-var next-consultation-id uint u1)
(define-data-var total-payments uint u0)
(define-data-var total-escrowed-amount uint u0)
(define-data-var contract-paused bool false)
(define-data-var platform-wallet principal contract-owner)
(define-data-var dispute-resolver principal contract-owner)

;; ==== DATA MAPS ====

;; Escrow payment records
(define-map escrow-payments
  { payment-id: uint }
  {
    consultation-id: uint,
    payer: principal,
    payee: principal,
    amount: uint,
    platform-fee: uint,
    dispute-fee: uint,
    status: (string-ascii 20),
    created-at: uint,
    released-at: (optional uint),
    refund-eligible: bool,
    dispute-reason: (optional (string-ascii 200)),
    auto-release-at: uint
  }
)

;; Consultation to payment mapping
(define-map consultation-payments
  { consultation-id: uint }
  { payment-id: uint }
)

;; User balance tracking for refunds
(define-map user-balances
  { user: principal }
  { balance: uint }
)

;; Payment history for statistics
(define-map payment-stats
  { user: principal }
  {
    total-paid: uint,
    total-received: uint,
    payment-count: uint,
    dispute-count: uint,
    last-payment: uint
  }
)

;; Dispute tracking
(define-map dispute-records
  { payment-id: uint }
  {
    initiated-by: principal,
    initiated-at: uint,
    reason: (string-ascii 200),
    resolved: bool,
    resolution: (optional (string-ascii 200)),
    resolved-at: (optional uint),
    favor-patient: (optional bool)
  }
)

;; Platform revenue tracking
(define-map platform-revenue
  { month-year: uint }
  {
    fee-revenue: uint,
    dispute-revenue: uint,
    total-transactions: uint
  }
)

;; ==== PUBLIC FUNCTIONS ====

;; Create escrow payment for consultation
(define-public (create-escrow
    (consultation-id uint)
    (payee principal)
    (amount uint)
  )
  (let (
    (payment-id (var-get next-payment-id))
    (current-time burn-block-height)
    (platform-fee (/ (* amount platform-fee-rate) u100))
    (total-amount (+ amount platform-fee))
  )
    ;; Input validation
    (asserts! (not (var-get contract-paused)) (err u110))
    (asserts! (>= amount min-consultation-amount) err-invalid-amount)
    (asserts! (<= amount max-consultation-amount) err-invalid-amount)
    (asserts! (is-none (map-get? consultation-payments { consultation-id: consultation-id })) err-payment-exists)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Create escrow record
    (map-set escrow-payments
      { payment-id: payment-id }
      {
        consultation-id: consultation-id,
        payer: tx-sender,
        payee: payee,
        amount: amount,
        platform-fee: platform-fee,
        dispute-fee: u0,
        status: status-escrowed,
        created-at: current-time,
        released-at: none,
        refund-eligible: true,
        dispute-reason: none,
        auto-release-at: (+ current-time auto-release-window)
      }
    )
    
    ;; Map consultation to payment
    (map-set consultation-payments
      { consultation-id: consultation-id }
      { payment-id: payment-id }
    )
    
    ;; Update statistics
    (update-payment-stats tx-sender amount true)
    (update-payment-stats payee amount false)
    
    ;; Update global counters
    (var-set next-payment-id (+ payment-id u1))
    (var-set total-payments (+ (var-get total-payments) u1))
    (var-set total-escrowed-amount (+ (var-get total-escrowed-amount) total-amount))
    
    (ok payment-id)
  )
)

;; Release payment to healthcare provider
(define-public (release-payment
    (consultation-id uint)
    (patient-rating uint)
  )
  (let (
    (payment-mapping (unwrap! (map-get? consultation-payments { consultation-id: consultation-id }) err-not-found))
    (payment-id (get payment-id payment-mapping))
    (payment (unwrap! (map-get? escrow-payments { payment-id: payment-id }) err-not-found))
  )
    ;; Authorization check
    (asserts! (or 
      (is-eq tx-sender (get payer payment))
      (is-eq tx-sender (get payee payment))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status payment) status-escrowed) err-invalid-status)
    (asserts! (<= patient-rating u5) err-invalid-amount)
    
    ;; Transfer funds
    (try! (as-contract (stx-transfer? (get amount payment) tx-sender (get payee payment))))
    (try! (as-contract (stx-transfer? (get platform-fee payment) tx-sender (var-get platform-wallet))))
    
    ;; Update payment status
    (map-set escrow-payments
      { payment-id: payment-id }
      (merge payment {
        status: status-released,
        released-at: (some burn-block-height),
        refund-eligible: false
      })
    )
    
    ;; Update global counters
    (var-set total-escrowed-amount (- (var-get total-escrowed-amount) 
      (+ (get amount payment) (get platform-fee payment))))
    
    (ok true)
  )
)

;; Request refund for cancelled consultation
(define-public (request-refund
    (consultation-id uint)
    (reason (string-ascii 200))
  )
  (let (
    (payment-mapping (unwrap! (map-get? consultation-payments { consultation-id: consultation-id }) err-not-found))
    (payment-id (get payment-id payment-mapping))
    (payment (unwrap! (map-get? escrow-payments { payment-id: payment-id }) err-not-found))
  )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get payer payment)) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status payment) status-escrowed) err-invalid-status)
    (asserts! (get refund-eligible payment) err-payment-released)
    
    ;; Process refund
    (try! (as-contract (stx-transfer? (+ (get amount payment) (get platform-fee payment)) 
      tx-sender (get payer payment))))
    
    ;; Update payment status
    (map-set escrow-payments
      { payment-id: payment-id }
      (merge payment {
        status: status-refunded,
        released-at: (some burn-block-height),
        dispute-reason: (some reason)
      })
    )
    
    ;; Update global counters
    (var-set total-escrowed-amount (- (var-get total-escrowed-amount) 
      (+ (get amount payment) (get platform-fee payment))))
    
    (ok true)
  )
)

;; Initiate payment dispute
(define-public (initiate-dispute
    (consultation-id uint)
    (reason (string-ascii 200))
  )
  (let (
    (payment-mapping (unwrap! (map-get? consultation-payments { consultation-id: consultation-id }) err-not-found))
    (payment-id (get payment-id payment-mapping))
    (payment (unwrap! (map-get? escrow-payments { payment-id: payment-id }) err-not-found))
    (dispute-fee (/ (* (get amount payment) dispute-fee-rate) u100))
  )
    ;; Authorization check
    (asserts! (or 
      (is-eq tx-sender (get payer payment))
      (is-eq tx-sender (get payee payment))
    ) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status payment) status-escrowed) err-invalid-status)
    
    ;; Charge dispute fee
    (try! (stx-transfer? dispute-fee tx-sender (as-contract tx-sender)))
    
    ;; Update payment status
    (map-set escrow-payments
      { payment-id: payment-id }
      (merge payment {
        status: status-disputed,
        dispute-fee: dispute-fee,
        dispute-reason: (some reason)
      })
    )
    
    ;; Create dispute record
    (map-set dispute-records
      { payment-id: payment-id }
      {
        initiated-by: tx-sender,
        initiated-at: burn-block-height,
        reason: reason,
        resolved: false,
        resolution: none,
        resolved-at: none,
        favor-patient: none
      }
    )
    
    (ok true)
  )
)

;; Resolve dispute (dispute resolver only)
(define-public (resolve-dispute
    (consultation-id uint)
    (favor-patient bool)
    (resolution (string-ascii 200))
  )
  (let (
    (payment-mapping (unwrap! (map-get? consultation-payments { consultation-id: consultation-id }) err-not-found))
    (payment-id (get payment-id payment-mapping))
    (payment (unwrap! (map-get? escrow-payments { payment-id: payment-id }) err-not-found))
    (dispute (unwrap! (map-get? dispute-records { payment-id: payment-id }) err-not-found))
  )
    ;; Authorization check
    (asserts! (is-eq tx-sender (var-get dispute-resolver)) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status payment) status-disputed) err-invalid-status)
    
    ;; Process resolution
    (if favor-patient
      ;; Refund to patient
      (try! (as-contract (stx-transfer? (get amount payment) tx-sender (get payer payment))))
      ;; Pay to provider
      (try! (as-contract (stx-transfer? (get amount payment) tx-sender (get payee payment))))
    )
    
    ;; Platform keeps fees
    (try! (as-contract (stx-transfer? 
      (+ (get platform-fee payment) (get dispute-fee payment)) 
      tx-sender (var-get platform-wallet))))
    
    ;; Update payment status
    (map-set escrow-payments
      { payment-id: payment-id }
      (merge payment {
        status: (if favor-patient status-refunded status-released),
        released-at: (some burn-block-height)
      })
    )
    
    ;; Update dispute record
    (map-set dispute-records
      { payment-id: payment-id }
      (merge dispute {
        resolved: true,
        resolution: (some resolution),
        resolved-at: (some burn-block-height),
        favor-patient: (some favor-patient)
      })
    )
    
    ;; Update global counters
    (var-set total-escrowed-amount (- (var-get total-escrowed-amount) 
      (+ (get amount payment) (get platform-fee payment) (get dispute-fee payment))))
    
    (ok true)
  )
)

;; Auto-release payment after timeout (anyone can call)
(define-public (auto-release-payment (consultation-id uint))
  (let (
    (payment-mapping (unwrap! (map-get? consultation-payments { consultation-id: consultation-id }) err-not-found))
    (payment-id (get payment-id payment-mapping))
    (payment (unwrap! (map-get? escrow-payments { payment-id: payment-id }) err-not-found))
  )
    ;; Status and time validation
    (asserts! (is-eq (get status payment) status-escrowed) err-invalid-status)
    (asserts! (>= burn-block-height (get auto-release-at payment)) err-unauthorized)
    
    ;; Auto-release to provider
    (try! (as-contract (stx-transfer? (get amount payment) tx-sender (get payee payment))))
    (try! (as-contract (stx-transfer? (get platform-fee payment) tx-sender (var-get platform-wallet))))
    
    ;; Update payment status
    (map-set escrow-payments
      { payment-id: payment-id }
      (merge payment {
        status: status-released,
        released-at: (some burn-block-height),
        refund-eligible: false
      })
    )
    
    ;; Update global counters
    (var-set total-escrowed-amount (- (var-get total-escrowed-amount) 
      (+ (get amount payment) (get platform-fee payment))))
    
    (ok true)
  )
)

;; Emergency pause contract (owner only)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Resume contract operations (owner only)
(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Set dispute resolver (owner only)
(define-public (set-dispute-resolver (resolver principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set dispute-resolver resolver)
    (ok true)
  )
)

;; ==== READ-ONLY FUNCTIONS ====

;; Get payment details
(define-read-only (get-payment (payment-id uint))
  (map-get? escrow-payments { payment-id: payment-id })
)

;; Get payment by consultation ID
(define-read-only (get-payment-by-consultation (consultation-id uint))
  (match (map-get? consultation-payments { consultation-id: consultation-id })
    mapping (map-get? escrow-payments { payment-id: (get payment-id mapping) })
    none
  )
)

;; Get dispute details
(define-read-only (get-dispute (payment-id uint))
  (map-get? dispute-records { payment-id: payment-id })
)

;; Get user payment statistics
(define-read-only (get-user-stats (user principal))
  (map-get? payment-stats { user: user })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-payments: (var-get total-payments),
    total-escrowed: (var-get total-escrowed-amount),
    is-paused: (var-get contract-paused),
    next-payment-id: (var-get next-payment-id),
    platform-wallet: (var-get platform-wallet),
    dispute-resolver: (var-get dispute-resolver)
  }
)

;; Check if payment is eligible for auto-release
(define-read-only (can-auto-release (consultation-id uint))
  (match (map-get? consultation-payments { consultation-id: consultation-id })
    mapping 
      (match (map-get? escrow-payments { payment-id: (get payment-id mapping) })
        payment
          (and
            (is-eq (get status payment) status-escrowed)
            (>= burn-block-height (get auto-release-at payment))
          )
        false
      )
    false
  )
)

;; ==== PRIVATE FUNCTIONS ====

;; Update payment statistics for a user
(define-private (update-payment-stats (user principal) (amount uint) (is-payment bool))
  (let (
    (current-stats (default-to 
      { total-paid: u0, total-received: u0, payment-count: u0, dispute-count: u0, last-payment: u0 }
      (map-get? payment-stats { user: user })
    ))
  )
    (map-set payment-stats
      { user: user }
      (if is-payment
        {
          total-paid: (+ (get total-paid current-stats) amount),
          total-received: (get total-received current-stats),
          payment-count: (+ (get payment-count current-stats) u1),
          dispute-count: (get dispute-count current-stats),
          last-payment: burn-block-height
        }
        {
          total-paid: (get total-paid current-stats),
          total-received: (+ (get total-received current-stats) amount),
          payment-count: (get payment-count current-stats),
          dispute-count: (get dispute-count current-stats),
          last-payment: (get last-payment current-stats)
        }
      )
    )
  )
)


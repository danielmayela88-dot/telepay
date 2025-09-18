;; Consultation Manager Smart Contract
;; Manages consultation scheduling, doctor verification, and completion tracking
;; Integrates with payment escrow for secure telemedicine transactions

;; ==== CONSTANTS ====

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-status (err u204))
(define-constant err-consultation-exists (err u205))
(define-constant err-invalid-time (err u206))
(define-constant err-doctor-unavailable (err u207))
(define-constant err-invalid-doctor (err u208))
(define-constant err-consultation-expired (err u209))
(define-constant err-already-completed (err u210))

;; Consultation status constants
(define-constant status-scheduled "SCHEDULED")
(define-constant status-confirmed "CONFIRMED")
(define-constant status-in-progress "IN_PROGRESS")
(define-constant status-completed "COMPLETED")
(define-constant status-cancelled "CANCELLED")
(define-constant status-no-show "NO_SHOW")

;; Doctor verification levels
(define-constant verification-pending "PENDING")
(define-constant verification-verified "VERIFIED")
(define-constant verification-suspended "SUSPENDED")
(define-constant verification-rejected "REJECTED")

;; Time and duration constants
(define-constant min-consultation-duration u15) ;; 15 minutes minimum
(define-constant max-consultation-duration u180) ;; 3 hours maximum
(define-constant booking-advance-time u3600) ;; 1 hour advance booking
(define-constant consultation-window u1800) ;; 30-minute grace period
(define-constant max-daily-consultations u10) ;; per doctor

;; ==== DATA VARIABLES ====

(define-data-var next-consultation-id uint u1)
(define-data-var next-doctor-id uint u1)
(define-data-var total-consultations uint u0)
(define-data-var total-doctors uint u0)
(define-data-var contract-paused bool false)
(define-data-var verification-officer principal contract-owner)
(define-data-var platform-commission uint u5) ;; 5% commission

;; ==== DATA MAPS ====

;; Main consultation records
(define-map consultations
  { consultation-id: uint }
  {
    patient: principal,
    doctor: principal,
    amount: uint,
    scheduled-time: uint,
    duration-minutes: uint,
    status: (string-ascii 20),
    specialty: (string-ascii 50),
    description: (string-ascii 300),
    created-at: uint,
    confirmed-at: (optional uint),
    started-at: (optional uint),
    completed-at: (optional uint),
    patient-rating: (optional uint),
    doctor-notes: (optional (string-ascii 500)),
    platform-fee: uint,
    payment-released: bool
  }
)

;; Doctor profiles and credentials
(define-map doctors
  { doctor: principal }
  {
    doctor-id: uint,
    name: (string-ascii 100),
    specialty: (string-ascii 50),
    license-number: (string-ascii 50),
    verification-status: (string-ascii 20),
    registration-date: uint,
    consultation-count: uint,
    total-earnings: uint,
    average-rating: uint,
    is-available: bool,
    hourly-rate: uint,
    max-daily-consultations: uint
  }
)

;; Doctor availability schedule
(define-map doctor-availability
  { doctor: principal, date: uint }
  {
    available-slots: (list 24 uint), ;; hourly slots (0-23)
    booked-slots: (list 24 uint),
    consultation-count: uint
  }
)

;; Patient consultation history
(define-map patient-history
  { patient: principal }
  {
    total-consultations: uint,
    total-spent: uint,
    cancelled-count: uint,
    no-show-count: uint,
    last-consultation: uint,
    preferred-doctors: (list 5 principal)
  }
)

;; Consultation ratings and reviews
(define-map consultation-reviews
  { consultation-id: uint }
  {
    patient-rating: uint,
    doctor-rating: uint,
    patient-review: (optional (string-ascii 300)),
    doctor-review: (optional (string-ascii 300)),
    review-date: uint
  }
)

;; Doctor specialties and categories
(define-map specialties
  { specialty: (string-ascii 50) }
  {
    active-doctors: uint,
    total-consultations: uint,
    average-rate: uint,
    description: (string-ascii 200)
  }
)

;; Daily consultation statistics
(define-map daily-stats
  { date: uint }
  {
    total-consultations: uint,
    completed-consultations: uint,
    cancelled-consultations: uint,
    total-revenue: uint,
    unique-patients: uint,
    active-doctors: uint
  }
)

;; Emergency consultation tracking
(define-map emergency-consultations
  { consultation-id: uint }
  {
    severity: (string-ascii 20),
    triage-notes: (string-ascii 300),
    referred-to: (optional principal),
    follow-up-required: bool
  }
)

;; ==== PUBLIC FUNCTIONS ====

;; Register a new doctor
(define-public (register-doctor
    (name (string-ascii 100))
    (specialty (string-ascii 50))
    (license-number (string-ascii 50))
    (hourly-rate uint)
  )
  (let (
    (doctor-id (var-get next-doctor-id))
  )
    ;; Input validation
    (asserts! (not (var-get contract-paused)) (err u211))
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len specialty) u0) err-invalid-input)
    (asserts! (> (len license-number) u0) err-invalid-input)
    (asserts! (> hourly-rate u0) err-invalid-input)
    (asserts! (is-none (map-get? doctors { doctor: tx-sender })) err-consultation-exists)
    
    ;; Register doctor
    (map-set doctors
      { doctor: tx-sender }
      {
        doctor-id: doctor-id,
        name: name,
        specialty: specialty,
        license-number: license-number,
        verification-status: verification-pending,
        registration-date: burn-block-height,
        consultation-count: u0,
        total-earnings: u0,
        average-rating: u0,
        is-available: true,
        hourly-rate: hourly-rate,
        max-daily-consultations: max-daily-consultations
      }
    )
    
    ;; Update specialty statistics
    (update-specialty-stats specialty)
    
    ;; Update global counters
    (var-set next-doctor-id (+ doctor-id u1))
    (var-set total-doctors (+ (var-get total-doctors) u1))
    
    (ok doctor-id)
  )
)

;; Schedule a consultation
(define-public (schedule-consultation
    (doctor principal)
    (amount uint)
    (scheduled-time uint)
    (duration-minutes uint)
    (specialty (string-ascii 50))
    (description (string-ascii 300))
  )
  (let (
    (consultation-id (var-get next-consultation-id))
    (doctor-info (unwrap! (map-get? doctors { doctor: doctor }) err-invalid-doctor))
    (platform-fee (/ (* amount (var-get platform-commission)) u100))
  )
    ;; Input validation
    (asserts! (not (var-get contract-paused)) (err u211))
    (asserts! (> amount u0) err-invalid-input)
    (asserts! (>= duration-minutes min-consultation-duration) err-invalid-input)
    (asserts! (<= duration-minutes max-consultation-duration) err-invalid-input)
    (asserts! (> scheduled-time (+ burn-block-height booking-advance-time)) err-invalid-time)
    (asserts! (is-eq (get verification-status doctor-info) verification-verified) err-invalid-doctor)
    (asserts! (get is-available doctor-info) err-doctor-unavailable)
    
    ;; Check doctor availability
    (asserts! (check-doctor-availability doctor scheduled-time duration-minutes) err-doctor-unavailable)
    
    ;; Create consultation record
    (map-set consultations
      { consultation-id: consultation-id }
      {
        patient: tx-sender,
        doctor: doctor,
        amount: amount,
        scheduled-time: scheduled-time,
        duration-minutes: duration-minutes,
        status: status-scheduled,
        specialty: specialty,
        description: description,
        created-at: burn-block-height,
        confirmed-at: none,
        started-at: none,
        completed-at: none,
        patient-rating: none,
        doctor-notes: none,
        platform-fee: platform-fee,
        payment-released: false
      }
    )
    
    ;; Update doctor availability
    (update-doctor-availability doctor scheduled-time duration-minutes)
    
    ;; Update patient history
    (update-patient-history tx-sender amount)
    
    ;; Update global counters
    (var-set next-consultation-id (+ consultation-id u1))
    (var-set total-consultations (+ (var-get total-consultations) u1))
    
    (ok consultation-id)
  )
)

;; Confirm consultation (doctor only)
(define-public (confirm-consultation (consultation-id uint))
  (let (
    (consultation (unwrap! (map-get? consultations { consultation-id: consultation-id }) err-not-found))
  )
    ;; Authorization check
    (asserts! (is-eq tx-sender (get doctor consultation)) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status consultation) status-scheduled) err-invalid-status)
    
    ;; Update consultation status
    (map-set consultations
      { consultation-id: consultation-id }
      (merge consultation {
        status: status-confirmed,
        confirmed-at: (some burn-block-height)
      })
    )
    
    (ok true)
  )
)

;; Start consultation session
(define-public (start-consultation (consultation-id uint))
  (let (
    (consultation (unwrap! (map-get? consultations { consultation-id: consultation-id }) err-not-found))
    (current-time burn-block-height)
  )
    ;; Authorization check
    (asserts! (or 
      (is-eq tx-sender (get patient consultation))
      (is-eq tx-sender (get doctor consultation))
    ) err-unauthorized)
    
    ;; Status and timing validation
    (asserts! (is-eq (get status consultation) status-confirmed) err-invalid-status)
    (asserts! (>= current-time (- (get scheduled-time consultation) consultation-window)) err-invalid-time)
    (asserts! (<= current-time (+ (get scheduled-time consultation) consultation-window)) err-invalid-time)
    
    ;; Update consultation status
    (map-set consultations
      { consultation-id: consultation-id }
      (merge consultation {
        status: status-in-progress,
        started-at: (some current-time)
      })
    )
    
    (ok true)
  )
)

;; Complete consultation with rating
(define-public (complete-consultation
    (consultation-id uint)
    (rating uint)
    (review (optional (string-ascii 300)))
    (doctor-notes (optional (string-ascii 500)))
  )
  (let (
    (consultation (unwrap! (map-get? consultations { consultation-id: consultation-id }) err-not-found))
    (is-doctor (is-eq tx-sender (get doctor consultation)))
    (is-patient (is-eq tx-sender (get patient consultation)))
  )
    ;; Authorization check
    (asserts! (or is-doctor is-patient) err-unauthorized)
    
    ;; Status validation
    (asserts! (is-eq (get status consultation) status-in-progress) err-invalid-status)
    (asserts! (<= rating u5) err-invalid-input)
    
    ;; Update consultation status
    (map-set consultations
      { consultation-id: consultation-id }
      (merge consultation {
        status: status-completed,
        completed-at: (some burn-block-height),
        patient-rating: (some rating),
        doctor-notes: doctor-notes
      })
    )
    
    ;; Create review record if provided
    (if (is-some review)
      (map-set consultation-reviews
        { consultation-id: consultation-id }
        {
          patient-rating: rating,
          doctor-rating: u0, ;; Will be updated when doctor rates
          patient-review: review,
          doctor-review: none,
          review-date: burn-block-height
        }
      )
      true
    )
    
    ;; Update doctor statistics
    (if is-patient
      (update-doctor-stats (get doctor consultation) (get amount consultation) rating)
      true
    )
    
    ;; Update daily statistics
    (update-daily-stats burn-block-height (get amount consultation) true)
    
    (ok true)
  )
)

;; Cancel consultation
(define-public (cancel-consultation
    (consultation-id uint)
    (reason (string-ascii 200))
  )
  (let (
    (consultation (unwrap! (map-get? consultations { consultation-id: consultation-id }) err-not-found))
  )
    ;; Authorization check
    (asserts! (or 
      (is-eq tx-sender (get patient consultation))
      (is-eq tx-sender (get doctor consultation))
      (is-eq tx-sender contract-owner)
    ) err-unauthorized)
    
    ;; Status validation
    (asserts! (or
      (is-eq (get status consultation) status-scheduled)
      (is-eq (get status consultation) status-confirmed)
    ) err-invalid-status)
    
    ;; Update consultation status
    (map-set consultations
      { consultation-id: consultation-id }
      (merge consultation {
        status: status-cancelled,
        completed-at: (some burn-block-height),
        doctor-notes: (some reason)
      })
    )
    
    ;; Update daily statistics
    (update-daily-stats burn-block-height (get amount consultation) false)
    
    ;; Update patient history for cancellations
    (if (is-eq tx-sender (get patient consultation))
      (update-patient-cancellation (get patient consultation))
      true
    )
    
    (ok true)
  )
)

;; Verify doctor (verification officer only)
(define-public (verify-doctor
    (doctor principal)
    (verification-status (string-ascii 20))
  )
  (let (
    (doctor-info (unwrap! (map-get? doctors { doctor: doctor }) err-not-found))
  )
    ;; Authorization check
    (asserts! (is-eq tx-sender (var-get verification-officer)) err-unauthorized)
    
    ;; Update doctor verification status
    (map-set doctors
      { doctor: doctor }
      (merge doctor-info {
        verification-status: verification-status,
        is-available: (is-eq verification-status verification-verified)
      })
    )
    
    (ok true)
  )
)

;; Set doctor availability (doctor only)
(define-public (set-availability (is-available bool))
  (let (
    (doctor-info (unwrap! (map-get? doctors { doctor: tx-sender }) err-not-found))
  )
    ;; Update doctor availability
    (map-set doctors
      { doctor: tx-sender }
      (merge doctor-info {
        is-available: is-available
      })
    )
    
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

;; Set verification officer (owner only)
(define-public (set-verification-officer (officer principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set verification-officer officer)
    (ok true)
  )
)

;; ==== READ-ONLY FUNCTIONS ====

;; Get consultation details
(define-read-only (get-consultation (consultation-id uint))
  (map-get? consultations { consultation-id: consultation-id })
)

;; Get doctor profile
(define-read-only (get-doctor (doctor principal))
  (map-get? doctors { doctor: doctor })
)

;; Get patient history
(define-read-only (get-patient-history (patient principal))
  (map-get? patient-history { patient: patient })
)

;; Get consultation review
(define-read-only (get-consultation-review (consultation-id uint))
  (map-get? consultation-reviews { consultation-id: consultation-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-consultations: (var-get total-consultations),
    total-doctors: (var-get total-doctors),
    is-paused: (var-get contract-paused),
    next-consultation-id: (var-get next-consultation-id),
    verification-officer: (var-get verification-officer),
    platform-commission: (var-get platform-commission)
  }
)

;; Check if doctor is available at specific time
(define-read-only (is-doctor-available (doctor principal) (scheduled-time uint) (duration uint))
  (check-doctor-availability doctor scheduled-time duration)
)

;; Get daily statistics
(define-read-only (get-daily-stats (date uint))
  (map-get? daily-stats { date: date })
)

;; Get specialty information
(define-read-only (get-specialty-info (specialty (string-ascii 50)))
  (map-get? specialties { specialty: specialty })
)

;; ==== PRIVATE FUNCTIONS ====

;; Check doctor availability for scheduling
(define-private (check-doctor-availability (doctor principal) (scheduled-time uint) (duration uint))
  (let (
    (date (/ scheduled-time u86400)) ;; Convert to days
    (availability (default-to
      { available-slots: (list), booked-slots: (list), consultation-count: u0 }
      (map-get? doctor-availability { doctor: doctor, date: date })
    ))
  )
    ;; Simplified availability check - in real implementation would check time slots
    (< (get consultation-count availability) max-daily-consultations)
  )
)

;; Update doctor availability after booking
(define-private (update-doctor-availability (doctor principal) (scheduled-time uint) (duration uint))
  (let (
    (date (/ scheduled-time u86400))
    (availability (default-to
      { available-slots: (list), booked-slots: (list), consultation-count: u0 }
      (map-get? doctor-availability { doctor: doctor, date: date })
    ))
  )
    (map-set doctor-availability
      { doctor: doctor, date: date }
      (merge availability {
        consultation-count: (+ (get consultation-count availability) u1)
      })
    )
  )
)

;; Update patient consultation history
(define-private (update-patient-history (patient principal) (amount uint))
  (let (
    (history (default-to
      { total-consultations: u0, total-spent: u0, cancelled-count: u0, no-show-count: u0, last-consultation: u0, preferred-doctors: (list) }
      (map-get? patient-history { patient: patient })
    ))
  )
    (map-set patient-history
      { patient: patient }
      {
        total-consultations: (+ (get total-consultations history) u1),
        total-spent: (+ (get total-spent history) amount),
        cancelled-count: (get cancelled-count history),
        no-show-count: (get no-show-count history),
        last-consultation: burn-block-height,
        preferred-doctors: (get preferred-doctors history)
      }
    )
  )
)

;; Update patient cancellation count
(define-private (update-patient-cancellation (patient principal))
  (let (
    (history (default-to
      { total-consultations: u0, total-spent: u0, cancelled-count: u0, no-show-count: u0, last-consultation: u0, preferred-doctors: (list) }
      (map-get? patient-history { patient: patient })
    ))
  )
    (map-set patient-history
      { patient: patient }
      (merge history {
        cancelled-count: (+ (get cancelled-count history) u1)
      })
    )
  )
)

;; Update doctor statistics after consultation
(define-private (update-doctor-stats (doctor principal) (amount uint) (rating uint))
  (let (
    (doctor-info (unwrap-panic (map-get? doctors { doctor: doctor })))
    (current-count (get consultation-count doctor-info))
    (current-earnings (get total-earnings doctor-info))
    (current-rating (get average-rating doctor-info))
    (new-count (+ current-count u1))
    (new-earnings (+ current-earnings amount))
    (new-rating (/ (+ (* current-rating current-count) rating) new-count))
  )
    (map-set doctors
      { doctor: doctor }
      (merge doctor-info {
        consultation-count: new-count,
        total-earnings: new-earnings,
        average-rating: new-rating
      })
    )
  )
)

;; Update specialty statistics
(define-private (update-specialty-stats (specialty (string-ascii 50)))
  (let (
    (current-stats (default-to
      { active-doctors: u0, total-consultations: u0, average-rate: u0, description: "" }
      (map-get? specialties { specialty: specialty })
    ))
  )
    (map-set specialties
      { specialty: specialty }
      (merge current-stats {
        active-doctors: (+ (get active-doctors current-stats) u1)
      })
    )
  )
)

;; Update daily statistics
(define-private (update-daily-stats (date uint) (amount uint) (completed bool))
  (let (
    (day (/ date u86400))
    (current-stats (default-to
      { total-consultations: u0, completed-consultations: u0, cancelled-consultations: u0, total-revenue: u0, unique-patients: u0, active-doctors: u0 }
      (map-get? daily-stats { date: day })
    ))
  )
    (map-set daily-stats
      { date: day }
      {
        total-consultations: (+ (get total-consultations current-stats) u1),
        completed-consultations: (+ (get completed-consultations current-stats) (if completed u1 u0)),
        cancelled-consultations: (+ (get cancelled-consultations current-stats) (if completed u0 u1)),
        total-revenue: (+ (get total-revenue current-stats) (if completed amount u0)),
        unique-patients: (get unique-patients current-stats), ;; Would need more complex logic
        active-doctors: (get active-doctors current-stats) ;; Would need more complex logic
      }
    )
  )
)


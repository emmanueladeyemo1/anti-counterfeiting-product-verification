;; Anti-Counterfeiting Product Authentication Contract
;; This contract handles product verification, authentication history, and fraud detection

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-INPUT (err u203))
(define-constant ERR-VERIFICATION-FAILED (err u204))
(define-constant ERR-FRAUD-DETECTED (err u205))
(define-constant ERR-RATE-LIMITED (err u206))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant VERIFICATION-FEE u100000) ;; 0.1 STX in microstacks
(define-constant MAX-VERIFICATIONS-PER-BLOCK u50)
(define-constant FRAUD-THRESHOLD u10) ;; Number of failed verifications before flagging
(define-constant REWARD-AMOUNT u50000) ;; Reward for reporting valid fraud

;; Data variables
(define-data-var verification-counter uint u0)
(define-data-var authentication-counter uint u0)
(define-data-var fraud-reports-counter uint u0)
(define-data-var contract-enabled bool true)

;; Data maps
(define-map authentications
  { auth-id: uint }
  {
    product-id: uint,
    verifier: principal,
    timestamp: uint,
    location: (string-ascii 100),
    verified: bool,
    confidence-score: uint,
    verification-method: (string-ascii 50)
  }
)

(define-map verification-history
  { product-id: uint, verifier: principal }
  {
    total-verifications: uint,
    successful-verifications: uint,
    failed-verifications: uint,
    last-verification: uint,
    blocked: bool
  }
)

(define-map fraud-reports
  { report-id: uint }
  {
    product-id: uint,
    reporter: principal,
    reported-at: uint,
    description: (string-ascii 500),
    verified: bool,
    investigation-status: (string-ascii 50),
    reward-claimed: bool
  }
)

(define-map counterfeit-alerts
  { product-id: uint }
  {
    alert-level: uint, ;; 1-5 scale
    total-reports: uint,
    first-reported: uint,
    last-updated: uint,
    confirmed: bool
  }
)

(define-map verifier-reputation
  { verifier: principal }
  {
    total-verifications: uint,
    accuracy-score: uint,
    reputation-points: uint,
    trusted-verifier: bool,
    joined-at: uint
  }
)

(define-map daily-verification-limits
  { verifier: principal, block-day: uint }
  { verification-count: uint }
)

(define-map authentication-sessions
  { session-id: (string-ascii 64) }
  {
    product-id: uint,
    initiator: principal,
    created-at: uint,
    expires-at: uint,
    completed: bool,
    result: bool
  }
)

;; Public functions

;; Authenticate a product by ID
(define-public (authenticate-product 
  (product-id uint)
  (location (string-ascii 100))
  (verification-method (string-ascii 50))
)
  (let
    (
      (new-auth-id (+ (var-get authentication-counter) u1))
      (verifier tx-sender)
      (block-day (/ block-height u144)) ;; Approximate blocks per day
      (current-limit (default-to { verification-count: u0 } 
        (map-get? daily-verification-limits { verifier: verifier, block-day: block-day })))
    )
    (asserts! (var-get contract-enabled) ERR-UNAUTHORIZED)
    (asserts! (> (len location) u0) ERR-INVALID-INPUT)
    (asserts! (< (get verification-count current-limit) MAX-VERIFICATIONS-PER-BLOCK) ERR-RATE-LIMITED)
    
    ;; Check if verifier is not blocked for this product
    (match (map-get? verification-history { product-id: product-id, verifier: verifier })
      history (asserts! (not (get blocked history)) ERR-UNAUTHORIZED)
      true
    )
    
    ;; Try to charge verification fee
    (try! (stx-transfer? VERIFICATION-FEE verifier (as-contract tx-sender)))
    
    ;; Create authentication record
    (map-set authentications
      { auth-id: new-auth-id }
      {
        product-id: product-id,
        verifier: verifier,
        timestamp: block-height,
        location: location,
        verified: true, ;; This would integrate with external verification in practice
        confidence-score: u95, ;; Placeholder score
        verification-method: verification-method
      }
    )
    
    ;; Update verification history
    (let
      (
        (current-history (default-to 
          { total-verifications: u0, successful-verifications: u0, failed-verifications: u0, 
            last-verification: u0, blocked: false }
          (map-get? verification-history { product-id: product-id, verifier: verifier })))
      )
      (map-set verification-history
        { product-id: product-id, verifier: verifier }
        (merge current-history {
          total-verifications: (+ (get total-verifications current-history) u1),
          successful-verifications: (+ (get successful-verifications current-history) u1),
          last-verification: block-height
        })
      )
    )
    
    ;; Update daily limits
    (map-set daily-verification-limits
      { verifier: verifier, block-day: block-day }
      { verification-count: (+ (get verification-count current-limit) u1) }
    )
    
    ;; Update verifier reputation
    (update-verifier-reputation verifier true)
    
    ;; Update counters
    (var-set authentication-counter new-auth-id)
    
    (ok new-auth-id)
  )
)

;; Record a failed verification
(define-public (record-failed-verification 
  (product-id uint)
  (location (string-ascii 100))
  (reason (string-ascii 200))
)
  (let
    (
      (new-auth-id (+ (var-get authentication-counter) u1))
      (verifier tx-sender)
    )
    (asserts! (var-get contract-enabled) ERR-UNAUTHORIZED)
    (asserts! (> (len reason) u0) ERR-INVALID-INPUT)
    
    ;; Create failed authentication record
    (map-set authentications
      { auth-id: new-auth-id }
      {
        product-id: product-id,
        verifier: verifier,
        timestamp: block-height,
        location: location,
        verified: false,
        confidence-score: u10, ;; Low confidence for failed verification
        verification-method: "manual-inspection"
      }
    )
    
    ;; Update verification history
    (let
      (
        (current-history (default-to 
          { total-verifications: u0, successful-verifications: u0, failed-verifications: u0, 
            last-verification: u0, blocked: false }
          (map-get? verification-history { product-id: product-id, verifier: verifier })))
        (new-failed-count (+ (get failed-verifications current-history) u1))
      )
      (map-set verification-history
        { product-id: product-id, verifier: verifier }
        (merge current-history {
          total-verifications: (+ (get total-verifications current-history) u1),
          failed-verifications: new-failed-count,
          last-verification: block-height,
          blocked: (>= new-failed-count FRAUD-THRESHOLD)
        })
      )
    )
    
    ;; Update verifier reputation
    (update-verifier-reputation verifier false)
    
    ;; Update counters
    (var-set authentication-counter new-auth-id)
    
    (ok new-auth-id)
  )
)

;; Report counterfeit product
(define-public (report-counterfeit 
  (product-id uint)
  (description (string-ascii 500))
)
  (let
    (
      (new-report-id (+ (var-get fraud-reports-counter) u1))
      (reporter tx-sender)
    )
    (asserts! (var-get contract-enabled) ERR-UNAUTHORIZED)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    
    ;; Create fraud report
    (map-set fraud-reports
      { report-id: new-report-id }
      {
        product-id: product-id,
        reporter: reporter,
        reported-at: block-height,
        description: description,
        verified: false,
        investigation-status: "pending",
        reward-claimed: false
      }
    )
    
    ;; Update counterfeit alert
    (let
      (
        (current-alert (default-to 
          { alert-level: u1, total-reports: u0, first-reported: block-height, 
            last-updated: block-height, confirmed: false }
          (map-get? counterfeit-alerts { product-id: product-id })))
      )
      (map-set counterfeit-alerts
        { product-id: product-id }
        (merge current-alert {
          total-reports: (+ (get total-reports current-alert) u1),
          alert-level: (if (> (+ (get alert-level current-alert) u1) u5) u5 (+ (get alert-level current-alert) u1)),
          last-updated: block-height
        })
      )
    )
    
    ;; Update counter
    (var-set fraud-reports-counter new-report-id)
    
    (ok new-report-id)
  )
)

;; Verify fraud report (only authorized verifiers)
(define-public (verify-fraud-report (report-id uint) (verified bool))
  (let
    (
      (report (unwrap! (map-get? fraud-reports { report-id: report-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED) ;; In practice, this would check authorized verifiers
    
    (map-set fraud-reports
      { report-id: report-id }
      (merge report {
        verified: verified,
        investigation-status: (if verified "confirmed" "dismissed")
      })
    )
    
    ;; If verified, update counterfeit alert
    (if verified
      (map-set counterfeit-alerts
        { product-id: (get product-id report) }
        (merge 
          (default-to 
            { alert-level: u1, total-reports: u0, first-reported: block-height, 
              last-updated: block-height, confirmed: false }
            (map-get? counterfeit-alerts { product-id: (get product-id report) }))
          { confirmed: true, alert-level: u5 }
        )
      )
      true
    )
    
    (ok verified)
  )
)

;; Claim reward for verified fraud report
(define-public (claim-fraud-reward (report-id uint))
  (let
    (
      (report (unwrap! (map-get? fraud-reports { report-id: report-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get reporter report) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (get verified report) ERR-VERIFICATION-FAILED)
    (asserts! (not (get reward-claimed report)) ERR-ALREADY-EXISTS)
    
    ;; Transfer reward
    (try! (as-contract (stx-transfer? REWARD-AMOUNT tx-sender (get reporter report))))
    
    ;; Mark reward as claimed
    (map-set fraud-reports
      { report-id: report-id }
      (merge report { reward-claimed: true })
    )
    
    (ok REWARD-AMOUNT)
  )
)

;; Create authentication session
(define-public (create-auth-session 
  (session-id (string-ascii 64))
  (product-id uint)
  (duration uint)
)
  (let
    (
      (expires-at (+ block-height duration))
    )
    (asserts! (var-get contract-enabled) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? authentication-sessions { session-id: session-id })) ERR-ALREADY-EXISTS)
    (asserts! (> duration u0) ERR-INVALID-INPUT)
    
    (map-set authentication-sessions
      { session-id: session-id }
      {
        product-id: product-id,
        initiator: tx-sender,
        created-at: block-height,
        expires-at: expires-at,
        completed: false,
        result: false
      }
    )
    
    (ok expires-at)
  )
)

;; Complete authentication session
(define-public (complete-auth-session (session-id (string-ascii 64)) (result bool))
  (let
    (
      (session (unwrap! (map-get? authentication-sessions { session-id: session-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get initiator session) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (< block-height (get expires-at session)) ERR-VERIFICATION-FAILED)
    (asserts! (not (get completed session)) ERR-ALREADY-EXISTS)
    
    (map-set authentication-sessions
      { session-id: session-id }
      (merge session {
        completed: true,
        result: result
      })
    )
    
    (ok result)
  )
)

;; Private function to update verifier reputation
(define-private (update-verifier-reputation (verifier principal) (successful bool))
  (let
    (
      (current-rep (default-to 
        { total-verifications: u0, accuracy-score: u100, reputation-points: u0, 
          trusted-verifier: false, joined-at: block-height }
        (map-get? verifier-reputation { verifier: verifier })))
      (new-total (+ (get total-verifications current-rep) u1))
      (accuracy-adjustment (if successful u1 (- u0 u1)))
      (new-accuracy (if (< (+ (get accuracy-score current-rep) accuracy-adjustment) u0) 
                      u0 
                      (if (> (+ (get accuracy-score current-rep) accuracy-adjustment) u100) 
                        u100 
                        (+ (get accuracy-score current-rep) accuracy-adjustment))))
      (points-adjustment (if successful u10 (- u0 u5)))
      (new-points (if (< (+ (get reputation-points current-rep) points-adjustment) u0)
                    u0
                    (+ (get reputation-points current-rep) points-adjustment)))
    )
    (map-set verifier-reputation
      { verifier: verifier }
      (merge current-rep {
        total-verifications: new-total,
        accuracy-score: new-accuracy,
        reputation-points: new-points,
        trusted-verifier: (and (>= new-accuracy u90) (>= new-total u10))
      })
    )
  )
)

;; Toggle contract enabled state (only owner)
(define-public (toggle-contract-state)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-enabled (not (var-get contract-enabled)))
    (ok (var-get contract-enabled))
  )
)

;; Withdraw collected fees (only owner)
(define-public (withdraw-contract-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER))
  )
)

;; Read-only functions

;; Get authentication record
(define-read-only (get-authentication (auth-id uint))
  (map-get? authentications { auth-id: auth-id })
)

;; Get verification history for product and verifier
(define-read-only (get-verification-history (product-id uint) (verifier principal))
  (map-get? verification-history { product-id: product-id, verifier: verifier })
)

;; Get fraud report
(define-read-only (get-fraud-report (report-id uint))
  (map-get? fraud-reports { report-id: report-id })
)

;; Get counterfeit alert
(define-read-only (get-counterfeit-alert (product-id uint))
  (map-get? counterfeit-alerts { product-id: product-id })
)

;; Get verifier reputation
(define-read-only (get-verifier-reputation (verifier principal))
  (map-get? verifier-reputation { verifier: verifier })
)

;; Get authentication session
(define-read-only (get-auth-session (session-id (string-ascii 64)))
  (map-get? authentication-sessions { session-id: session-id })
)

;; Check if product is flagged as counterfeit
(define-read-only (is-product-flagged (product-id uint))
  (match (map-get? counterfeit-alerts { product-id: product-id })
    alert (or (get confirmed alert) (>= (get alert-level alert) u4))
    false
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-authentications: (var-get authentication-counter),
    total-verifications: (var-get verification-counter),
    total-fraud-reports: (var-get fraud-reports-counter),
    contract-enabled: (var-get contract-enabled)
  }
)

;; Check verifier daily limit
(define-read-only (get-daily-verification-count (verifier principal))
  (let
    (
      (block-day (/ block-height u144))
      (limit-data (map-get? daily-verification-limits { verifier: verifier, block-day: block-day }))
    )
    (match limit-data
      some-data (get verification-count some-data)
      u0
    )
  )
)

;; Comprehensive product authenticity check
(define-read-only (check-product-authenticity (product-id uint))
  (let
    (
      (alert (map-get? counterfeit-alerts { product-id: product-id }))
      (is-flagged (match alert 
        some-alert (or (get confirmed some-alert) (>= (get alert-level some-alert) u4))
        false))
    )
    {
      product-id: product-id,
      is-flagged: is-flagged,
      alert-info: alert,
      safety-score: (if is-flagged u0 u100),
      recommendation: (if is-flagged "AVOID - Reported as counterfeit" "Safe to proceed")
    }
  )
)

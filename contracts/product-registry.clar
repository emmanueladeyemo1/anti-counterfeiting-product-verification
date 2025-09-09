;; Anti-Counterfeiting Product Registry Contract
;; This contract manages product registration, manufacturer verification, and ownership tracking

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-TRANSFER-FAILED (err u104))
(define-constant ERR-INSUFFICIENT-BALANCE (err u105))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant REGISTRATION-FEE u1000000) ;; 1 STX in microstacks

;; Data variables
(define-data-var product-counter uint u0)
(define-data-var contract-paused bool false)

;; Data maps
(define-map products
  { product-id: uint }
  {
    manufacturer: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    serial-number: (string-ascii 100),
    manufacturing-date: uint,
    created-at: uint,
    updated-at: uint,
    active: bool
  }
)

(define-map product-ownership
  { product-id: uint }
  { owner: principal, transferred-at: uint }
)

(define-map manufacturer-registry
  { manufacturer: principal }
  {
    name: (string-ascii 100),
    verified: bool,
    registration-date: uint,
    total-products: uint
  }
)

(define-map product-by-serial
  { serial-number: (string-ascii 100) }
  { product-id: uint }
)

(define-map authorized-verifiers
  { verifier: principal }
  { authorized: bool, added-at: uint }
)

;; Public functions

;; Register a new manufacturer
(define-public (register-manufacturer (name (string-ascii 100)))
  (let
    (
      (manufacturer tx-sender)
      (existing (map-get? manufacturer-registry { manufacturer: manufacturer }))
    )
    (asserts! (is-none existing) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (map-set manufacturer-registry
      { manufacturer: manufacturer }
      {
        name: name,
        verified: false,
        registration-date: block-height,
        total-products: u0
      }
    )
    (ok manufacturer)
  )
)

;; Verify a manufacturer (only contract owner)
(define-public (verify-manufacturer (manufacturer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-some (map-get? manufacturer-registry { manufacturer: manufacturer })) ERR-NOT-FOUND)
    (map-set manufacturer-registry
      { manufacturer: manufacturer }
      (merge 
        (unwrap-panic (map-get? manufacturer-registry { manufacturer: manufacturer }))
        { verified: true }
      )
    )
    (ok true)
  )
)

;; Register a new product
(define-public (register-product 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (serial-number (string-ascii 100))
)
  (let
    (
      (new-id (+ (var-get product-counter) u1))
      (manufacturer tx-sender)
      (manufacturer-info (unwrap! (map-get? manufacturer-registry { manufacturer: manufacturer }) ERR-UNAUTHORIZED))
    )
    (asserts! (get verified manufacturer-info) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? product-by-serial { serial-number: serial-number })) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len serial-number) u0) ERR-INVALID-INPUT)
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    
    ;; Try to transfer fee to contract
    (try! (stx-transfer? REGISTRATION-FEE tx-sender (as-contract tx-sender)))
    
    ;; Register the product
    (map-set products
      { product-id: new-id }
      {
        manufacturer: manufacturer,
        name: name,
        description: description,
        category: category,
        serial-number: serial-number,
        manufacturing-date: block-height,
        created-at: block-height,
        updated-at: block-height,
        active: true
      }
    )
    
    ;; Set initial ownership
    (map-set product-ownership
      { product-id: new-id }
      { owner: manufacturer, transferred-at: block-height }
    )
    
    ;; Map serial number to product ID
    (map-set product-by-serial
      { serial-number: serial-number }
      { product-id: new-id }
    )
    
    ;; Update counters
    (var-set product-counter new-id)
    (map-set manufacturer-registry
      { manufacturer: manufacturer }
      (merge manufacturer-info { total-products: (+ (get total-products manufacturer-info) u1) })
    )
    
    (ok new-id)
  )
)

;; Update product information (only by manufacturer)
(define-public (update-product 
  (product-id uint)
  (name (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 50))
)
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get manufacturer product) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (get active product) ERR-NOT-FOUND)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    
    (map-set products
      { product-id: product-id }
      (merge product {
        name: name,
        description: description,
        category: category,
        updated-at: block-height
      })
    )
    (ok true)
  )
)

;; Transfer product ownership
(define-public (transfer-ownership (product-id uint) (new-owner principal))
  (let
    (
      (current-owner-info (unwrap! (map-get? product-ownership { product-id: product-id }) ERR-NOT-FOUND))
      (product (unwrap! (map-get? products { product-id: product-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner current-owner-info) tx-sender) ERR-UNAUTHORIZED)
    (asserts! (get active product) ERR-NOT-FOUND)
    
    (map-set product-ownership
      { product-id: product-id }
      { owner: new-owner, transferred-at: block-height }
    )
    (ok true)
  )
)

;; Deactivate a product (only by manufacturer)
(define-public (deactivate-product (product-id uint))
  (let
    (
      (product (unwrap! (map-get? products { product-id: product-id }) ERR-NOT-FOUND))
    )
    (asserts! (is-eq (get manufacturer product) tx-sender) ERR-UNAUTHORIZED)
    
    (map-set products
      { product-id: product-id }
      (merge product { active: false, updated-at: block-height })
    )
    (ok true)
  )
)

;; Add authorized verifier (only contract owner)
(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set authorized-verifiers
      { verifier: verifier }
      { authorized: true, added-at: block-height }
    )
    (ok true)
  )
)

;; Remove authorized verifier (only contract owner)
(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-delete authorized-verifiers { verifier: verifier })
    (ok true)
  )
)

;; Pause contract (only contract owner)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Unpause contract (only contract owner)
(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Withdraw contract balance (only contract owner)
(define-public (withdraw-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER))
  )
)

;; Read-only functions

;; Get product information by ID
(define-read-only (get-product-info (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get product ownership information
(define-read-only (get-product-ownership (product-id uint))
  (map-get? product-ownership { product-id: product-id })
)

;; Get manufacturer information
(define-read-only (get-manufacturer-info (manufacturer principal))
  (map-get? manufacturer-registry { manufacturer: manufacturer })
)

;; Get product ID by serial number
(define-read-only (get-product-by-serial (serial-number (string-ascii 100)))
  (map-get? product-by-serial { serial-number: serial-number })
)

;; Check if manufacturer is verified
(define-read-only (is-manufacturer-verified (manufacturer principal))
  (match (map-get? manufacturer-registry { manufacturer: manufacturer })
    manufacturer-info (get verified manufacturer-info)
    false
  )
)

;; Check if verifier is authorized
(define-read-only (is-verifier-authorized (verifier principal))
  (match (map-get? authorized-verifiers { verifier: verifier })
    verifier-info (get authorized verifier-info)
    false
  )
)

;; Get current product counter
(define-read-only (get-product-counter)
  (var-get product-counter)
)

;; Check if contract is paused
(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; Verify product authenticity (comprehensive check)
(define-read-only (verify-product-authenticity (product-id uint))
  (match (map-get? products { product-id: product-id })
    product
    (let
      (
        (manufacturer-info (unwrap! (map-get? manufacturer-registry { manufacturer: (get manufacturer product) }) (err "manufacturer-not-found")))
      )
      (ok {
        authentic: (and (get active product) (get verified manufacturer-info)),
        product: product,
        manufacturer: manufacturer-info
      })
    )
    (err "product-not-found")
  )
)

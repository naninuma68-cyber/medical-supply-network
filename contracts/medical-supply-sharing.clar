;; Medical Supply Sharing Network Smart Contract
;; Enables hospitals to share unused medical supplies through verified transactions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-facility-exists (err u102))
(define-constant err-facility-not-found (err u103))
(define-constant err-not-verified (err u104))
(define-constant err-supply-not-found (err u105))
(define-constant err-insufficient-quantity (err u106))
(define-constant err-supply-expired (err u107))
(define-constant err-invalid-price (err u108))
(define-constant err-transaction-not-found (err u109))
(define-constant err-transaction-completed (err u110))
(define-constant err-transaction-cancelled (err u111))
(define-constant err-insufficient-funds (err u112))
(define-constant err-invalid-status (err u113))
(define-constant err-supply-unavailable (err u114))
(define-constant err-already-verified (err u115))
(define-constant err-invalid-quantity (err u116))
(define-constant err-self-transaction (err u117))

;; Data Variables
(define-data-var facility-id-nonce uint u0)
(define-data-var supply-id-nonce uint u0)
(define-data-var transaction-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u2)
(define-data-var total-facilities uint u0)
(define-data-var total-supplies-listed uint u0)
(define-data-var total-transactions uint u0)
(define-data-var total-volume-traded uint u0)

;; Data Maps
(define-map facilities
  { facility-id: uint }
  {
    facility-address: principal,
    facility-name: (string-ascii 100),
    license-number: (string-ascii 50),
    verified: bool,
    reputation-score: uint,
    total-listed: uint,
    total-requested: uint,
    successful-transactions: uint,
    failed-transactions: uint,
    registration-block: uint,
    active: bool
  }
)

(define-map facility-by-address
  { facility-address: principal }
  { facility-id: uint }
)

(define-map medical-supplies
  { supply-id: uint }
  {
    provider-id: uint,
    supply-name: (string-ascii 100),
    category: (string-ascii 50),
    item-code: (string-ascii 30),
    quantity-available: uint,
    original-quantity: uint,
    unit-price: uint,
    expiration-block: uint,
    condition: (string-ascii 20),
    storage-requirements: (string-ascii 100),
    certification: (string-ascii 50),
    listed-block: uint,
    available: bool,
    donated: bool
  }
)

(define-map supply-transactions
  { transaction-id: uint }
  {
    supply-id: uint,
    provider-id: uint,
    requester-id: uint,
    quantity: uint,
    total-price: uint,
    platform-fee: uint,
    status: (string-ascii 20),
    initiated-block: uint,
    completed-block: uint,
    verification-hash: (string-ascii 64),
    notes: (string-ascii 200)
  }
)

(define-map facility-supply-listings
  { facility-id: uint, index: uint }
  { supply-id: uint }
)

(define-map facility-listing-count
  { facility-id: uint }
  { count: uint }
)

(define-map facility-transaction-history
  { facility-id: uint, index: uint }
  { transaction-id: uint }
)

(define-map facility-transaction-count
  { facility-id: uint }
  { count: uint }
)

(define-map escrow-balances
  { transaction-id: uint }
  { amount: uint, locked: bool }
)

;; Private Functions
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (is-facility-verified (facility-id uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility (get verified facility)
    false
  )
)

(define-private (get-facility-id-by-address (facility-address principal))
  (match (map-get? facility-by-address { facility-address: facility-address })
    entry (some (get facility-id entry))
    none
  )
)

(define-private (increment-facility-reputation (facility-id uint) (points uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility
    (map-set facilities
      { facility-id: facility-id }
      (merge facility { reputation-score: (+ (get reputation-score facility) points) })
    )
    false
  )
)

(define-private (decrement-facility-reputation (facility-id uint) (points uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility
    (let ((current-score (get reputation-score facility)))
      (map-set facilities
        { facility-id: facility-id }
        (merge facility { 
          reputation-score: (if (>= current-score points) 
            (- current-score points) 
            u0
          ) 
        })
      )
    )
    false
  )
)

;; Public Functions

;; Facility Registration
(define-public (register-facility (facility-name (string-ascii 100)) (license-number (string-ascii 50)))
  (let
    (
      (facility-id (+ (var-get facility-id-nonce) u1))
      (existing-facility (get-facility-id-by-address tx-sender))
    )
    (asserts! (is-none existing-facility) err-facility-exists)
    (map-set facilities
      { facility-id: facility-id }
      {
        facility-address: tx-sender,
        facility-name: facility-name,
        license-number: license-number,
        verified: false,
        reputation-score: u100,
        total-listed: u0,
        total-requested: u0,
        successful-transactions: u0,
        failed-transactions: u0,
        registration-block: burn-block-height,
        active: true
      }
    )
    (map-set facility-by-address
      { facility-address: tx-sender }
      { facility-id: facility-id }
    )
    (var-set facility-id-nonce facility-id)
    (var-set total-facilities (+ (var-get total-facilities) u1))
    (ok facility-id)
  )
)

;; Verify Facility (Owner Only)
(define-public (verify-facility (facility-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? facilities { facility-id: facility-id })
      facility
      (begin
        (asserts! (not (get verified facility)) err-already-verified)
        (map-set facilities
          { facility-id: facility-id }
          (merge facility { verified: true })
        )
        (ok true)
      )
      err-facility-not-found
    )
  )
)

;; List Medical Supply
(define-public (list-supply 
  (supply-name (string-ascii 100))
  (category (string-ascii 50))
  (item-code (string-ascii 30))
  (quantity uint)
  (unit-price uint)
  (expiration-block uint)
  (condition (string-ascii 20))
  (storage-requirements (string-ascii 100))
  (certification (string-ascii 50))
  (is-donation bool)
)
  (let
    (
      (facility-id-result (get-facility-id-by-address tx-sender))
      (supply-id (+ (var-get supply-id-nonce) u1))
    )
    (asserts! (is-some facility-id-result) err-facility-not-found)
    (let ((facility-id (unwrap-panic facility-id-result)))
      (asserts! (is-facility-verified facility-id) err-not-verified)
      (asserts! (> quantity u0) err-invalid-quantity)
      (asserts! (> expiration-block burn-block-height) err-supply-expired)
      (asserts! (or is-donation (> unit-price u0)) err-invalid-price)
      (map-set medical-supplies
        { supply-id: supply-id }
        {
          provider-id: facility-id,
          supply-name: supply-name,
          category: category,
          item-code: item-code,
          quantity-available: quantity,
          original-quantity: quantity,
          unit-price: (if is-donation u0 unit-price),
          expiration-block: expiration-block,
          condition: condition,
          storage-requirements: storage-requirements,
          certification: certification,
          listed-block: burn-block-height,
          available: true,
          donated: is-donation
        }
      )
      (let
        (
          (listing-count (default-to { count: u0 } (map-get? facility-listing-count { facility-id: facility-id })))
          (new-count (+ (get count listing-count) u1))
        )
        (map-set facility-supply-listings
          { facility-id: facility-id, index: new-count }
          { supply-id: supply-id }
        )
        (map-set facility-listing-count
          { facility-id: facility-id }
          { count: new-count }
        )
      )
      (match (map-get? facilities { facility-id: facility-id })
        facility
        (map-set facilities
          { facility-id: facility-id }
          (merge facility { total-listed: (+ (get total-listed facility) u1) })
        )
        false
      )
      (var-set supply-id-nonce supply-id)
      (var-set total-supplies-listed (+ (var-get total-supplies-listed) u1))
      (ok supply-id)
    )
  )
)

;; Request Supply
(define-public (request-supply (supply-id uint) (quantity-requested uint))
  (let
    (
      (requester-facility-id-result (get-facility-id-by-address tx-sender))
      (transaction-id (+ (var-get transaction-id-nonce) u1))
    )
    (asserts! (is-some requester-facility-id-result) err-facility-not-found)
    (let ((requester-facility-id (unwrap-panic requester-facility-id-result)))
      (asserts! (is-facility-verified requester-facility-id) err-not-verified)
      (match (map-get? medical-supplies { supply-id: supply-id })
        supply
        (begin
          (asserts! (not (is-eq (get provider-id supply) requester-facility-id)) err-self-transaction)
          (asserts! (get available supply) err-supply-unavailable)
          (asserts! (<= burn-block-height (get expiration-block supply)) err-supply-expired)
          (asserts! (>= (get quantity-available supply) quantity-requested) err-insufficient-quantity)
          (asserts! (> quantity-requested u0) err-invalid-quantity)
          (let
            (
              (total-price (* (get unit-price supply) quantity-requested))
              (platform-fee (calculate-platform-fee total-price))
              (total-amount (+ total-price platform-fee))
            )
            (if (> total-amount u0)
              (asserts! (>= stx-liquid-supply total-amount) err-insufficient-funds)
              true
            )
            (map-set supply-transactions
              { transaction-id: transaction-id }
              {
                supply-id: supply-id,
                provider-id: (get provider-id supply),
                requester-id: requester-facility-id,
                quantity: quantity-requested,
                total-price: total-price,
                platform-fee: platform-fee,
                status: "pending",
                initiated-block: burn-block-height,
                completed-block: u0,
                verification-hash: "",
                notes: ""
              }
            )
            (if (> total-amount u0)
              (map-set escrow-balances
                { transaction-id: transaction-id }
                { amount: total-amount, locked: true }
              )
              true
            )
            (map-set medical-supplies
              { supply-id: supply-id }
              (merge supply { 
                quantity-available: (- (get quantity-available supply) quantity-requested),
                available: (> (- (get quantity-available supply) quantity-requested) u0)
              })
            )
            (let
              (
                (transaction-count (default-to { count: u0 } (map-get? facility-transaction-count { facility-id: requester-facility-id })))
                (new-count (+ (get count transaction-count) u1))
              )
              (map-set facility-transaction-history
                { facility-id: requester-facility-id, index: new-count }
                { transaction-id: transaction-id }
              )
              (map-set facility-transaction-count
                { facility-id: requester-facility-id }
                { count: new-count }
              )
            )
            (match (map-get? facilities { facility-id: requester-facility-id })
              facility
              (map-set facilities
                { facility-id: requester-facility-id }
                (merge facility { total-requested: (+ (get total-requested facility) u1) })
              )
              false
            )
            (var-set transaction-id-nonce transaction-id)
            (var-set total-transactions (+ (var-get total-transactions) u1))
            (ok transaction-id)
          )
        )
        err-supply-not-found
      )
    )
  )
)

;; Complete Transaction
(define-public (complete-transaction (transaction-id uint) (verification-hash (string-ascii 64)) (notes (string-ascii 200)))
  (match (map-get? supply-transactions { transaction-id: transaction-id })
    transaction
    (begin
      (asserts! (is-eq (get status transaction) "pending") err-invalid-status)
      (let
        (
          (requester-facility-id-result (get-facility-id-by-address tx-sender))
        )
        (asserts! (is-some requester-facility-id-result) err-not-authorized)
        (let ((requester-facility-id (unwrap-panic requester-facility-id-result)))
          (asserts! (is-eq requester-facility-id (get requester-id transaction)) err-not-authorized)
          (map-set supply-transactions
            { transaction-id: transaction-id }
            (merge transaction {
              status: "completed",
              completed-block: burn-block-height,
              verification-hash: verification-hash,
              notes: notes
            })
          )
          (match (map-get? escrow-balances { transaction-id: transaction-id })
            escrow
            (map-set escrow-balances
              { transaction-id: transaction-id }
              { amount: (get amount escrow), locked: false }
            )
            true
          )
          (increment-facility-reputation (get provider-id transaction) u10)
          (increment-facility-reputation (get requester-id transaction) u10)
          (match (map-get? facilities { facility-id: (get provider-id transaction) })
            provider-facility
            (map-set facilities
              { facility-id: (get provider-id transaction) }
              (merge provider-facility { 
                successful-transactions: (+ (get successful-transactions provider-facility) u1) 
              })
            )
            false
          )
          (match (map-get? facilities { facility-id: (get requester-id transaction) })
            requester-facility
            (map-set facilities
              { facility-id: (get requester-id transaction) }
              (merge requester-facility { 
                successful-transactions: (+ (get successful-transactions requester-facility) u1) 
              })
            )
            false
          )
          (var-set total-volume-traded (+ (var-get total-volume-traded) (get total-price transaction)))
          (ok true)
        )
      )
    )
    err-transaction-not-found
  )
)

;; Cancel Transaction
(define-public (cancel-transaction (transaction-id uint) (reason (string-ascii 200)))
  (match (map-get? supply-transactions { transaction-id: transaction-id })
    transaction
    (begin
      (asserts! (is-eq (get status transaction) "pending") err-invalid-status)
      (let
        (
          (caller-facility-id-result (get-facility-id-by-address tx-sender))
        )
        (asserts! (is-some caller-facility-id-result) err-not-authorized)
        (let ((caller-facility-id (unwrap-panic caller-facility-id-result)))
          (asserts! 
            (or 
              (is-eq caller-facility-id (get provider-id transaction))
              (is-eq caller-facility-id (get requester-id transaction))
            ) 
            err-not-authorized
          )
          (map-set supply-transactions
            { transaction-id: transaction-id }
            (merge transaction {
              status: "cancelled",
              notes: reason
            })
          )
          (match (map-get? medical-supplies { supply-id: (get supply-id transaction) })
            supply
            (map-set medical-supplies
              { supply-id: (get supply-id transaction) }
              (merge supply { 
                quantity-available: (+ (get quantity-available supply) (get quantity transaction)),
                available: true
              })
            )
            false
          )
          (match (map-get? escrow-balances { transaction-id: transaction-id })
            escrow
            (map-set escrow-balances
              { transaction-id: transaction-id }
              { amount: (get amount escrow), locked: false }
            )
            true
          )
          (decrement-facility-reputation (get requester-id transaction) u5)
          (match (map-get? facilities { facility-id: (get requester-id transaction) })
            requester-facility
            (map-set facilities
              { facility-id: (get requester-id transaction) }
              (merge requester-facility { 
                failed-transactions: (+ (get failed-transactions requester-facility) u1) 
              })
            )
            false
          )
          (ok true)
        )
      )
    )
    err-transaction-not-found
  )
)

;; Update Supply Availability
(define-public (update-supply-availability (supply-id uint) (new-quantity uint))
  (match (map-get? medical-supplies { supply-id: supply-id })
    supply
    (let
      (
        (caller-facility-id-result (get-facility-id-by-address tx-sender))
      )
      (asserts! (is-some caller-facility-id-result) err-not-authorized)
      (let ((caller-facility-id (unwrap-panic caller-facility-id-result)))
        (asserts! (is-eq caller-facility-id (get provider-id supply)) err-not-authorized)
        (map-set medical-supplies
          { supply-id: supply-id }
          (merge supply { 
            quantity-available: new-quantity,
            available: (> new-quantity u0)
          })
        )
        (ok true)
      )
    )
    err-supply-not-found
  )
)

;; Deactivate Facility (Owner Only)
(define-public (deactivate-facility (facility-id uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? facilities { facility-id: facility-id })
      facility
      (begin
        (map-set facilities
          { facility-id: facility-id }
          (merge facility { active: false })
        )
        (ok true)
      )
      err-facility-not-found
    )
  )
)

;; Update Platform Fee (Owner Only)
(define-public (update-platform-fee (new-fee-percentage uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee-percentage u10) err-invalid-price)
    (var-set platform-fee-percentage new-fee-percentage)
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-facility-info (facility-id uint))
  (map-get? facilities { facility-id: facility-id })
)

(define-read-only (get-facility-by-address (facility-address principal))
  (match (get-facility-id-by-address facility-address)
    facility-id (map-get? facilities { facility-id: facility-id })
    none
  )
)

(define-read-only (get-supply-details (supply-id uint))
  (map-get? medical-supplies { supply-id: supply-id })
)

(define-read-only (get-transaction-details (transaction-id uint))
  (map-get? supply-transactions { transaction-id: transaction-id })
)

(define-read-only (get-platform-stats)
  {
    total-facilities: (var-get total-facilities),
    total-supplies-listed: (var-get total-supplies-listed),
    total-transactions: (var-get total-transactions),
    total-volume-traded: (var-get total-volume-traded),
    platform-fee-percentage: (var-get platform-fee-percentage)
  }
)

(define-read-only (get-facility-listings (facility-id uint) (index uint))
  (map-get? facility-supply-listings { facility-id: facility-id, index: index })
)

(define-read-only (get-facility-listing-count (facility-id uint))
  (default-to { count: u0 } (map-get? facility-listing-count { facility-id: facility-id }))
)

(define-read-only (get-facility-transactions (facility-id uint) (index uint))
  (map-get? facility-transaction-history { facility-id: facility-id, index: index })
)

(define-read-only (get-facility-transaction-count (facility-id uint))
  (default-to { count: u0 } (map-get? facility-transaction-count { facility-id: facility-id }))
)

(define-read-only (get-escrow-balance (transaction-id uint))
  (map-get? escrow-balances { transaction-id: transaction-id })
)

(define-read-only (is-supply-available (supply-id uint))
  (match (map-get? medical-supplies { supply-id: supply-id })
    supply
    (and 
      (get available supply)
      (<= burn-block-height (get expiration-block supply))
      (> (get quantity-available supply) u0)
    )
    false
  )
)

;; title: medical-supply-sharing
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


;; title: canopy-credit-market
;; version: 1.0.0
;; summary: Environmental credit issuance and trading platform
;; description: Issue credits for canopy expansion and heat island mitigation

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u500))
(define-constant err-not-found (err u501))
(define-constant err-insufficient-balance (err u502))
(define-constant err-invalid-amount (err u503))
(define-constant err-order-expired (err u504))
(define-constant err-self-trade (err u505))

;; Credit conversion rates (per square meter of canopy)
(define-constant credits-per-sqm u10)
(define-constant heat-mitigation-bonus u5)

;; data vars
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-traded uint u0)
(define-data-var order-id-nonce uint u0)
(define-data-var total-carbon-sequestered uint u0)

;; data maps
(define-map credit-balances
  { holder: principal }
  { balance: uint }
)

(define-map credit-issuance-records
  { record-id: uint }
  {
    recipient: principal,
    amount: uint,
    canopy-area: uint,
    tree-ids: (list 10 uint),
    issuance-reason: (string-ascii 100),
    issued-at: uint,
    verifier: principal,
    carbon-sequestration: uint
  }
)

(define-map issuance-count
  { recipient: principal }
  { count: uint, total-amount: uint }
)

(define-map trade-orders
  { order-id: uint }
  {
    seller: principal,
    amount: uint,
    price-per-credit: uint,
    expiration: uint,
    active: bool,
    filled: bool
  }
)

(define-map trade-history
  { trade-id: uint }
  {
    order-id: uint,
    seller: principal,
    buyer: principal,
    amount: uint,
    price-per-credit: uint,
    total-price: uint,
    traded-at: uint
  }
)

(define-map heat-island-zones
  { zone-id: uint }
  {
    latitude: int,
    longitude: int,
    bonus-multiplier: uint,
    active: bool
  }
)

(define-map sustainability-programs
  { program-id: uint, participant: principal }
  {
    target-credits: uint,
    acquired-credits: uint,
    start-date: uint,
    end-date: uint,
    active: bool
  }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (calculate-carbon-sequestration (canopy-area uint))
  (* canopy-area u5)
)

;; public functions
(define-public (issue-credits
    (recipient principal)
    (canopy-area uint)
    (tree-ids (list 10 uint))
    (issuance-reason (string-ascii 100))
    (is-heat-mitigation bool)
  )
  (let
    (
      (base-credits (* canopy-area credits-per-sqm))
      (bonus (if is-heat-mitigation (* canopy-area heat-mitigation-bonus) u0))
      (total-credits (+ base-credits bonus))
      (current-balance (default-to { balance: u0 } (map-get? credit-balances { holder: recipient })))
      (current-issuance (default-to { count: u0, total-amount: u0 } (map-get? issuance-count { recipient: recipient })))
      (record-id (+ (var-get total-credits-issued) u1))
      (carbon-seq (calculate-carbon-sequestration canopy-area))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (> canopy-area u0) err-invalid-amount)
    
    (map-set credit-issuance-records
      { record-id: record-id }
      {
        recipient: recipient,
        amount: total-credits,
        canopy-area: canopy-area,
        tree-ids: tree-ids,
        issuance-reason: issuance-reason,
        issued-at: stacks-block-height,
        verifier: tx-sender,
        carbon-sequestration: carbon-seq
      }
    )
    
    (map-set credit-balances
      { holder: recipient }
      { balance: (+ (get balance current-balance) total-credits) }
    )
    
    (map-set issuance-count
      { recipient: recipient }
      {
        count: (+ (get count current-issuance) u1),
        total-amount: (+ (get total-amount current-issuance) total-credits)
      }
    )
    
    (var-set total-credits-issued (+ (var-get total-credits-issued) total-credits))
    (var-set total-carbon-sequestered (+ (var-get total-carbon-sequestered) carbon-seq))
    
    (ok total-credits)
  )
)

(define-public (create-sell-order (amount uint) (price-per-credit uint) (expiration uint))
  (let
    (
      (new-order-id (+ (var-get order-id-nonce) u1))
      (seller-balance (default-to { balance: u0 } (map-get? credit-balances { holder: tx-sender })))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (> price-per-credit u0) err-invalid-amount)
    (asserts! (>= (get balance seller-balance) amount) err-insufficient-balance)
    (asserts! (> expiration stacks-block-height) err-order-expired)
    
    (map-set trade-orders
      { order-id: new-order-id }
      {
        seller: tx-sender,
        amount: amount,
        price-per-credit: price-per-credit,
        expiration: expiration,
        active: true,
        filled: false
      }
    )
    
    (map-set credit-balances
      { holder: tx-sender }
      { balance: (- (get balance seller-balance) amount) }
    )
    
    (var-set order-id-nonce new-order-id)
    (ok new-order-id)
  )
)

(define-public (buy-credits (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? trade-orders { order-id: order-id }) err-not-found))
      (seller (get seller order-data))
      (amount (get amount order-data))
      (price-per-credit (get price-per-credit order-data))
      (total-price (* amount price-per-credit))
      (buyer-balance (default-to { balance: u0 } (map-get? credit-balances { holder: tx-sender })))
      (trade-id (+ (var-get total-credits-traded) u1))
    )
    (asserts! (not (is-eq tx-sender seller)) err-self-trade)
    (asserts! (get active order-data) err-not-found)
    (asserts! (not (get filled order-data)) err-not-found)
    (asserts! (<= stacks-block-height (get expiration order-data)) err-order-expired)
    
    (map-set trade-orders
      { order-id: order-id }
      (merge order-data { active: false, filled: true })
    )
    
    (map-set credit-balances
      { holder: tx-sender }
      { balance: (+ (get balance buyer-balance) amount) }
    )
    
    (map-set trade-history
      { trade-id: trade-id }
      {
        order-id: order-id,
        seller: seller,
        buyer: tx-sender,
        amount: amount,
        price-per-credit: price-per-credit,
        total-price: total-price,
        traded-at: stacks-block-height
      }
    )
    
    (var-set total-credits-traded (+ (var-get total-credits-traded) amount))
    (ok trade-id)
  )
)

(define-public (cancel-order (order-id uint))
  (let
    (
      (order-data (unwrap! (map-get? trade-orders { order-id: order-id }) err-not-found))
      (seller (get seller order-data))
      (amount (get amount order-data))
      (seller-balance (default-to { balance: u0 } (map-get? credit-balances { holder: seller })))
    )
    (asserts! (is-eq tx-sender seller) err-owner-only)
    (asserts! (get active order-data) err-not-found)
    (asserts! (not (get filled order-data)) err-not-found)
    
    (map-set trade-orders
      { order-id: order-id }
      (merge order-data { active: false })
    )
    
    (map-set credit-balances
      { holder: seller }
      { balance: (+ (get balance seller-balance) amount) }
    )
    (ok true)
  )
)

(define-public (transfer-credits (recipient principal) (amount uint))
  (let
    (
      (sender-balance (default-to { balance: u0 } (map-get? credit-balances { holder: tx-sender })))
      (recipient-balance (default-to { balance: u0 } (map-get? credit-balances { holder: recipient })))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (get balance sender-balance) amount) err-insufficient-balance)
    
    (map-set credit-balances
      { holder: tx-sender }
      { balance: (- (get balance sender-balance) amount) }
    )
    
    (map-set credit-balances
      { holder: recipient }
      { balance: (+ (get balance recipient-balance) amount) }
    )
    (ok true)
  )
)

;; read only functions
(define-read-only (get-balance (holder principal))
  (ok (default-to { balance: u0 } (map-get? credit-balances { holder: holder })))
)

(define-read-only (get-issuance-record (record-id uint))
  (ok (map-get? credit-issuance-records { record-id: record-id }))
)

(define-read-only (get-issuance-count (recipient principal))
  (ok (default-to { count: u0, total-amount: u0 } (map-get? issuance-count { recipient: recipient })))
)

(define-read-only (get-order (order-id uint))
  (ok (map-get? trade-orders { order-id: order-id }))
)

(define-read-only (get-trade (trade-id uint))
  (ok (map-get? trade-history { trade-id: trade-id }))
)

(define-read-only (get-total-credits-issued)
  (ok (var-get total-credits-issued))
)

(define-read-only (get-total-credits-traded)
  (ok (var-get total-credits-traded))
)

(define-read-only (get-total-carbon-sequestered)
  (ok (var-get total-carbon-sequestered))
)


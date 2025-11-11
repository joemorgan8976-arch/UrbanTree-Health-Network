;; title: steward-bounties
;; version: 1.0.0
;; summary: Citizen engagement and reward system
;; description: Rewards for verified observations and care tasks with GPS proof

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u600))
(define-constant err-not-found (err u601))
(define-constant err-already-claimed (err u602))
(define-constant err-insufficient-funds (err u603))
(define-constant err-invalid-coordinates (err u604))
(define-constant err-not-verified (err u605))

;; Bounty types
(define-constant bounty-type-observation "observation")
(define-constant bounty-type-care "care-task")
(define-constant bounty-type-photo "photo-documentation")
(define-constant bounty-type-report "issue-report")

;; Reward amounts (in micro-STX)
(define-constant reward-observation u100000)
(define-constant reward-care-task u500000)
(define-constant reward-photo u50000)
(define-constant reward-report u200000)

;; data vars
(define-data-var bounty-id-nonce uint u0)
(define-data-var total-bounties-posted uint u0)
(define-data-var total-bounties-claimed uint u0)
(define-data-var total-rewards-paid uint u0)

;; data maps
(define-map bounties
  { bounty-id: uint }
  {
    tree-id: uint,
    bounty-type: (string-ascii 30),
    description: (string-ascii 500),
    reward-amount: uint,
    posted-by: principal,
    posted-at: uint,
    claimed-by: (optional principal),
    claimed-at: (optional uint),
    verified: bool,
    verifier: (optional principal),
    verification-notes: (string-ascii 500),
    gps-latitude: int,
    gps-longitude: int,
    photo-hash: (string-ascii 64),
    completed: bool
  }
)

(define-map steward-reputation
  { steward: principal }
  {
    bounties-completed: uint,
    total-rewards-earned: uint,
    reputation-score: uint,
    verified-contributions: uint,
    quality-rating: uint
  }
)

(define-map tree-bounty-history
  { tree-id: uint, history-index: uint }
  { bounty-id: uint }
)

(define-map tree-bounty-count
  { tree-id: uint }
  { count: uint, active-count: uint }
)

(define-map gps-verifications
  { bounty-id: uint }
  {
    verification-time: uint,
    accuracy-meters: uint,
    device-id: (string-ascii 100),
    verified-by: principal
  }
)

(define-map community-science-data
  { data-id: uint }
  {
    contributor: principal,
    tree-id: uint,
    observation-type: (string-ascii 50),
    data-value: (string-ascii 200),
    timestamp: uint,
    verified: bool
  }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (calculate-reputation-boost (bounty-type (string-ascii 30)))
  (if (is-eq bounty-type bounty-type-care)
    u10
    (if (is-eq bounty-type bounty-type-report)
      u7
      (if (is-eq bounty-type bounty-type-observation)
        u5
        u3
      )
    )
  )
)

(define-private (validate-gps-coordinates (latitude int) (longitude int))
  (and
    (and (>= latitude -90000000) (<= latitude 90000000))
    (and (>= longitude -180000000) (<= longitude 180000000))
  )
)

;; public functions
(define-public (post-bounty
    (tree-id uint)
    (bounty-type (string-ascii 30))
    (description (string-ascii 500))
    (reward-amount uint)
  )
  (let
    (
      (new-bounty-id (+ (var-get bounty-id-nonce) u1))
      (current-tree-bounties (default-to { count: u0, active-count: u0 } (map-get? tree-bounty-count { tree-id: tree-id })))
      (new-history-index (+ (get count current-tree-bounties) u1))
    )
    (asserts! (> reward-amount u0) err-insufficient-funds)
    
    (map-set bounties
      { bounty-id: new-bounty-id }
      {
        tree-id: tree-id,
        bounty-type: bounty-type,
        description: description,
        reward-amount: reward-amount,
        posted-by: tx-sender,
        posted-at: stacks-block-height,
        claimed-by: none,
        claimed-at: none,
        verified: false,
        verifier: none,
        verification-notes: "",
        gps-latitude: 0,
        gps-longitude: 0,
        photo-hash: "",
        completed: false
      }
    )
    
    (map-set tree-bounty-history
      { tree-id: tree-id, history-index: new-history-index }
      { bounty-id: new-bounty-id }
    )
    
    (map-set tree-bounty-count
      { tree-id: tree-id }
      {
        count: new-history-index,
        active-count: (+ (get active-count current-tree-bounties) u1)
      }
    )
    
    (var-set bounty-id-nonce new-bounty-id)
    (var-set total-bounties-posted (+ (var-get total-bounties-posted) u1))
    
    (ok new-bounty-id)
  )
)

(define-public (claim-bounty
    (bounty-id uint)
    (gps-latitude int)
    (gps-longitude int)
    (photo-hash (string-ascii 64))
  )
  (let
    (
      (bounty-data (unwrap! (map-get? bounties { bounty-id: bounty-id }) err-not-found))
      (steward-data (default-to
        { bounties-completed: u0, total-rewards-earned: u0, reputation-score: u0, verified-contributions: u0, quality-rating: u100 }
        (map-get? steward-reputation { steward: tx-sender })
      ))
    )
    (asserts! (not (get completed bounty-data)) err-already-claimed)
    (asserts! (validate-gps-coordinates gps-latitude gps-longitude) err-invalid-coordinates)
    
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty-data {
        claimed-by: (some tx-sender),
        claimed-at: (some stacks-block-height),
        gps-latitude: gps-latitude,
        gps-longitude: gps-longitude,
        photo-hash: photo-hash
      })
    )
    
    (map-set steward-reputation
      { steward: tx-sender }
      (merge steward-data {
        bounties-completed: (+ (get bounties-completed steward-data) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (verify-bounty-completion
    (bounty-id uint)
    (approved bool)
    (verification-notes (string-ascii 500))
  )
  (let
    (
      (bounty-data (unwrap! (map-get? bounties { bounty-id: bounty-id }) err-not-found))
      (claimer (unwrap! (get claimed-by bounty-data) err-not-found))
      (tree-id (get tree-id bounty-data))
      (reward-amount (get reward-amount bounty-data))
      (current-tree-bounties (unwrap! (map-get? tree-bounty-count { tree-id: tree-id }) err-not-found))
      (steward-data (unwrap! (map-get? steward-reputation { steward: claimer }) err-not-found))
      (reputation-boost (calculate-reputation-boost (get bounty-type bounty-data)))
    )
    (asserts! (or (is-contract-owner) (is-eq tx-sender (get posted-by bounty-data))) err-owner-only)
    (asserts! (not (get verified bounty-data)) err-already-claimed)
    
    (map-set bounties
      { bounty-id: bounty-id }
      (merge bounty-data {
        verified: true,
        verifier: (some tx-sender),
        verification-notes: verification-notes,
        completed: approved
      })
    )
    
    (if approved
      (begin
        (map-set steward-reputation
          { steward: claimer }
          (merge steward-data {
            total-rewards-earned: (+ (get total-rewards-earned steward-data) reward-amount),
            reputation-score: (+ (get reputation-score steward-data) reputation-boost),
            verified-contributions: (+ (get verified-contributions steward-data) u1)
          })
        )
        
        (map-set tree-bounty-count
          { tree-id: tree-id }
          (merge current-tree-bounties {
            active-count: (- (get active-count current-tree-bounties) u1)
          })
        )
        
        (var-set total-bounties-claimed (+ (var-get total-bounties-claimed) u1))
        (var-set total-rewards-paid (+ (var-get total-rewards-paid) reward-amount))
      )
      true
    )
    
    (ok approved)
  )
)

(define-public (submit-gps-verification
    (bounty-id uint)
    (accuracy-meters uint)
    (device-id (string-ascii 100))
  )
  (let
    (
      (bounty-data (unwrap! (map-get? bounties { bounty-id: bounty-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (unwrap! (get claimed-by bounty-data) err-not-found)) err-owner-only)
    
    (map-set gps-verifications
      { bounty-id: bounty-id }
      {
        verification-time: stacks-block-height,
        accuracy-meters: accuracy-meters,
        device-id: device-id,
        verified-by: tx-sender
      }
    )
    (ok true)
  )
)

(define-public (record-community-science
    (tree-id uint)
    (observation-type (string-ascii 50))
    (data-value (string-ascii 200))
  )
  (let
    (
      (data-id (+ (var-get total-bounties-posted) u1))
      (steward-data (default-to
        { bounties-completed: u0, total-rewards-earned: u0, reputation-score: u0, verified-contributions: u0, quality-rating: u100 }
        (map-get? steward-reputation { steward: tx-sender })
      ))
    )
    (map-set community-science-data
      { data-id: data-id }
      {
        contributor: tx-sender,
        tree-id: tree-id,
        observation-type: observation-type,
        data-value: data-value,
        timestamp: stacks-block-height,
        verified: false
      }
    )
    
    (map-set steward-reputation
      { steward: tx-sender }
      (merge steward-data {
        reputation-score: (+ (get reputation-score steward-data) u2)
      })
    )
    (ok data-id)
  )
)

;; read only functions
(define-read-only (get-bounty (bounty-id uint))
  (ok (map-get? bounties { bounty-id: bounty-id }))
)

(define-read-only (get-steward-reputation (steward principal))
  (ok (map-get? steward-reputation { steward: steward }))
)

(define-read-only (get-tree-bounty-count (tree-id uint))
  (ok (default-to { count: u0, active-count: u0 } (map-get? tree-bounty-count { tree-id: tree-id })))
)

(define-read-only (get-tree-bounty-history (tree-id uint) (history-index uint))
  (ok (map-get? tree-bounty-history { tree-id: tree-id, history-index: history-index }))
)

(define-read-only (get-gps-verification (bounty-id uint))
  (ok (map-get? gps-verifications { bounty-id: bounty-id }))
)

(define-read-only (get-community-science-data (data-id uint))
  (ok (map-get? community-science-data { data-id: data-id }))
)

(define-read-only (get-total-bounties-posted)
  (ok (var-get total-bounties-posted))
)

(define-read-only (get-total-bounties-claimed)
  (ok (var-get total-bounties-claimed))
)

(define-read-only (get-total-rewards-paid)
  (ok (var-get total-rewards-paid))
)


;; title: health-oracle
;; version: 1.0.0
;; summary: Tree health assessment from multiple data sources
;; description: Assess tree health from satellite, drone imagery, and citizen photos

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-score (err u203))
(define-constant err-already-assessed (err u204))
(define-constant err-not-verified (err u205))

;; Health score thresholds (0-100)
(define-constant healthy-threshold u70)
(define-constant at-risk-threshold u40)
(define-constant critical-threshold u20)

;; data vars
(define-data-var assessment-id-nonce uint u0)
(define-data-var total-assessments uint u0)
(define-data-var verified-assessors-count uint u0)

;; data maps
(define-map health-assessments
  { assessment-id: uint }
  {
    tree-id: uint,
    assessor: principal,
    assessment-type: (string-ascii 30),
    health-score: uint,
    disease-detected: bool,
    disease-type: (string-ascii 100),
    stress-indicators: (list 5 (string-ascii 50)),
    timestamp: uint,
    verified: bool,
    image-hash: (string-ascii 64),
    notes: (string-ascii 500)
  }
)

(define-map tree-health-history
  { tree-id: uint, history-index: uint }
  { assessment-id: uint }
)

(define-map tree-assessment-count
  { tree-id: uint }
  { count: uint }
)

(define-map latest-tree-assessment
  { tree-id: uint }
  { assessment-id: uint, health-score: uint, timestamp: uint }
)

(define-map verified-assessors
  { assessor: principal }
  {
    verified: bool,
    assessment-count: uint,
    accuracy-score: uint,
    specialization: (string-ascii 50)
  }
)

(define-map disease-tracking
  { disease-type: (string-ascii 100) }
  { occurrence-count: uint, first-detected: uint, last-detected: uint }
)

(define-map seasonal-health-trends
  { season: (string-ascii 10), year: uint }
  { average-health-score: uint, assessment-count: uint }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-verified-assessor (assessor principal))
  (match (map-get? verified-assessors { assessor: assessor })
    assessor-data (get verified assessor-data)
    false
  )
)

(define-private (get-health-status (score uint))
  (if (>= score healthy-threshold)
    "healthy"
    (if (>= score at-risk-threshold)
      "at-risk"
      (if (>= score critical-threshold)
        "critical"
        "severe"
      )
    )
  )
)

(define-private (update-disease-tracking (disease-type (string-ascii 100)))
  (let
    (
      (current-data (default-to 
        { occurrence-count: u0, first-detected: stacks-block-height, last-detected: stacks-block-height }
        (map-get? disease-tracking { disease-type: disease-type })
      ))
    )
    (map-set disease-tracking
      { disease-type: disease-type }
      {
        occurrence-count: (+ (get occurrence-count current-data) u1),
        first-detected: (get first-detected current-data),
        last-detected: stacks-block-height
      }
    )
  )
)

;; public functions
(define-public (submit-health-assessment
    (tree-id uint)
    (assessment-type (string-ascii 30))
    (health-score uint)
    (disease-detected bool)
    (disease-type (string-ascii 100))
    (stress-indicators (list 5 (string-ascii 50)))
    (image-hash (string-ascii 64))
    (notes (string-ascii 500))
  )
  (let
    (
      (new-assessment-id (+ (var-get assessment-id-nonce) u1))
      (current-tree-count (default-to { count: u0 } (map-get? tree-assessment-count { tree-id: tree-id })))
      (new-history-index (+ (get count current-tree-count) u1))
      (is-verified (is-verified-assessor tx-sender))
    )
    (asserts! (<= health-score u100) err-invalid-score)
    (asserts! (> (len assessment-type) u0) err-invalid-score)
    
    (map-set health-assessments
      { assessment-id: new-assessment-id }
      {
        tree-id: tree-id,
        assessor: tx-sender,
        assessment-type: assessment-type,
        health-score: health-score,
        disease-detected: disease-detected,
        disease-type: disease-type,
        stress-indicators: stress-indicators,
        timestamp: stacks-block-height,
        verified: is-verified,
        image-hash: image-hash,
        notes: notes
      }
    )
    
    (map-set tree-health-history
      { tree-id: tree-id, history-index: new-history-index }
      { assessment-id: new-assessment-id }
    )
    
    (map-set tree-assessment-count
      { tree-id: tree-id }
      { count: new-history-index }
    )
    
    (map-set latest-tree-assessment
      { tree-id: tree-id }
      { assessment-id: new-assessment-id, health-score: health-score, timestamp: stacks-block-height }
    )
    
    (if disease-detected
      (update-disease-tracking disease-type)
      true
    )
    
    (if is-verified
      (let
        (
          (assessor-data (unwrap-panic (map-get? verified-assessors { assessor: tx-sender })))
        )
        (map-set verified-assessors
          { assessor: tx-sender }
          (merge assessor-data { assessment-count: (+ (get assessment-count assessor-data) u1) })
        )
      )
      true
    )
    
    (var-set assessment-id-nonce new-assessment-id)
    (var-set total-assessments (+ (var-get total-assessments) u1))
    
    (ok new-assessment-id)
  )
)

(define-public (verify-assessor 
    (assessor principal) 
    (specialization (string-ascii 50))
  )
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set verified-assessors
      { assessor: assessor }
      {
        verified: true,
        assessment-count: u0,
        accuracy-score: u100,
        specialization: specialization
      }
    )
    
    (var-set verified-assessors-count (+ (var-get verified-assessors-count) u1))
    (ok true)
  )
)

(define-public (revoke-assessor-verification (assessor principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-verified-assessor assessor) err-not-verified)
    
    (let
      (
        (assessor-data (unwrap! (map-get? verified-assessors { assessor: assessor }) err-not-found))
      )
      (map-set verified-assessors
        { assessor: assessor }
        (merge assessor-data { verified: false })
      )
    )
    
    (var-set verified-assessors-count (- (var-get verified-assessors-count) u1))
    (ok true)
  )
)

(define-public (update-assessor-accuracy (assessor principal) (new-accuracy uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= new-accuracy u100) err-invalid-score)
    (asserts! (is-verified-assessor assessor) err-not-verified)
    
    (let
      (
        (assessor-data (unwrap! (map-get? verified-assessors { assessor: assessor }) err-not-found))
      )
      (map-set verified-assessors
        { assessor: assessor }
        (merge assessor-data { accuracy-score: new-accuracy })
      )
    )
    (ok true)
  )
)

(define-public (record-seasonal-trend (season (string-ascii 10)) (year uint) (average-score uint) (count uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= average-score u100) err-invalid-score)
    
    (map-set seasonal-health-trends
      { season: season, year: year }
      { average-health-score: average-score, assessment-count: count }
    )
    (ok true)
  )
)

;; read only functions
(define-read-only (get-health-assessment (assessment-id uint))
  (ok (map-get? health-assessments { assessment-id: assessment-id }))
)

(define-read-only (get-latest-tree-assessment (tree-id uint))
  (ok (map-get? latest-tree-assessment { tree-id: tree-id }))
)

(define-read-only (get-tree-assessment-history (tree-id uint) (history-index uint))
  (ok (map-get? tree-health-history { tree-id: tree-id, history-index: history-index }))
)

(define-read-only (get-tree-assessment-count (tree-id uint))
  (ok (default-to { count: u0 } (map-get? tree-assessment-count { tree-id: tree-id })))
)

(define-read-only (get-verified-assessor (assessor principal))
  (ok (map-get? verified-assessors { assessor: assessor }))
)

(define-read-only (is-assessor-verified (assessor principal))
  (ok (is-verified-assessor assessor))
)

(define-read-only (get-disease-tracking (disease-type (string-ascii 100)))
  (ok (map-get? disease-tracking { disease-type: disease-type }))
)

(define-read-only (get-seasonal-trend (season (string-ascii 10)) (year uint))
  (ok (map-get? seasonal-health-trends { season: season, year: year }))
)

(define-read-only (get-total-assessments)
  (ok (var-get total-assessments))
)

(define-read-only (get-verified-assessors-count)
  (ok (var-get verified-assessors-count))
)

(define-read-only (get-health-status-from-score (score uint))
  (ok (get-health-status score))
)


;; title: risk-alerts
;; version: 1.0.0
;; summary: Tree safety hazard detection and notification system
;; description: Detect fall risk near power lines, sidewalks, and roads; notify authorities

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-invalid-priority (err u303))
(define-constant err-already-resolved (err u304))

;; Priority levels
(define-constant priority-critical u1)
(define-constant priority-high u2)
(define-constant priority-medium u3)
(define-constant priority-low u4)

;; Risk types
(define-constant risk-type-powerline "powerline")
(define-constant risk-type-sidewalk "sidewalk")
(define-constant risk-type-road "road")
(define-constant risk-type-building "building")
(define-constant risk-type-storm "storm-damage")

;; data vars
(define-data-var alert-id-nonce uint u0)
(define-data-var total-alerts uint u0)
(define-data-var active-alerts uint u0)
(define-data-var critical-alerts uint u0)

;; data maps
(define-map risk-alerts
  { alert-id: uint }
  {
    tree-id: uint,
    risk-type: (string-ascii 30),
    severity-score: uint,
    priority: uint,
    latitude: int,
    longitude: int,
    description: (string-ascii 500),
    detected-by: principal,
    detection-method: (string-ascii 50),
    detection-date: uint,
    resolved: bool,
    resolved-by: (optional principal),
    resolution-date: (optional uint),
    resolution-notes: (string-ascii 500),
    notification-sent: bool
  }
)

(define-map tree-risk-history
  { tree-id: uint, history-index: uint }
  { alert-id: uint }
)

(define-map tree-risk-count
  { tree-id: uint }
  { count: uint, active-count: uint }
)

(define-map authority-notifications
  { alert-id: uint, authority: principal }
  { notified-date: uint, acknowledged: bool, response-notes: (string-ascii 500) }
)

(define-map authorized-authorities
  { authority: principal }
  {
    authorized: bool,
    jurisdiction: (string-ascii 50),
    contact-info: (string-ascii 100),
    alerts-handled: uint
  }
)

(define-map risk-pattern-analysis
  { risk-type: (string-ascii 30), location-grid: int }
  { occurrence-count: uint, average-severity: uint }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-authority (authority principal))
  (match (map-get? authorized-authorities { authority: authority })
    authority-data (get authorized authority-data)
    false
  )
)

(define-private (calculate-priority (severity-score uint))
  (if (>= severity-score u80)
    priority-critical
    (if (>= severity-score u60)
      priority-high
      (if (>= severity-score u40)
        priority-medium
        priority-low
      )
    )
  )
)

(define-private (get-location-grid (latitude int) (longitude int))
  (+ (* latitude 10000) longitude)
)

(define-private (update-risk-patterns (risk-type (string-ascii 30)) (latitude int) (longitude int) (severity uint))
  (let
    (
      (grid (get-location-grid latitude longitude))
      (current-data (default-to 
        { occurrence-count: u0, average-severity: u0 }
        (map-get? risk-pattern-analysis { risk-type: risk-type, location-grid: grid })
      ))
      (new-count (+ (get occurrence-count current-data) u1))
      (new-avg (/ (+ (* (get average-severity current-data) (get occurrence-count current-data)) severity) new-count))
    )
    (map-set risk-pattern-analysis
      { risk-type: risk-type, location-grid: grid }
      { occurrence-count: new-count, average-severity: new-avg }
    )
  )
)

;; public functions
(define-public (report-risk-alert
    (tree-id uint)
    (risk-type (string-ascii 30))
    (severity-score uint)
    (latitude int)
    (longitude int)
    (description (string-ascii 500))
    (detection-method (string-ascii 50))
  )
  (let
    (
      (new-alert-id (+ (var-get alert-id-nonce) u1))
      (priority (calculate-priority severity-score))
      (current-tree-risk (default-to { count: u0, active-count: u0 } (map-get? tree-risk-count { tree-id: tree-id })))
      (new-history-index (+ (get count current-tree-risk) u1))
    )
    (asserts! (<= severity-score u100) err-invalid-priority)
    (asserts! (> (len risk-type) u0) err-invalid-priority)
    
    (map-set risk-alerts
      { alert-id: new-alert-id }
      {
        tree-id: tree-id,
        risk-type: risk-type,
        severity-score: severity-score,
        priority: priority,
        latitude: latitude,
        longitude: longitude,
        description: description,
        detected-by: tx-sender,
        detection-method: detection-method,
        detection-date: stacks-block-height,
        resolved: false,
        resolved-by: none,
        resolution-date: none,
        resolution-notes: "",
        notification-sent: false
      }
    )
    
    (map-set tree-risk-history
      { tree-id: tree-id, history-index: new-history-index }
      { alert-id: new-alert-id }
    )
    
    (map-set tree-risk-count
      { tree-id: tree-id }
      {
        count: new-history-index,
        active-count: (+ (get active-count current-tree-risk) u1)
      }
    )
    
    (update-risk-patterns risk-type latitude longitude severity-score)
    
    (var-set alert-id-nonce new-alert-id)
    (var-set total-alerts (+ (var-get total-alerts) u1))
    (var-set active-alerts (+ (var-get active-alerts) u1))
    
    (if (is-eq priority priority-critical)
      (var-set critical-alerts (+ (var-get critical-alerts) u1))
      true
    )
    
    (ok new-alert-id)
  )
)

(define-public (resolve-alert (alert-id uint) (resolution-notes (string-ascii 500)))
  (let
    (
      (alert-data (unwrap! (map-get? risk-alerts { alert-id: alert-id }) err-not-found))
      (tree-id (get tree-id alert-data))
      (current-tree-risk (unwrap! (map-get? tree-risk-count { tree-id: tree-id }) err-not-found))
    )
    (asserts! (or (is-contract-owner) (is-authorized-authority tx-sender)) err-unauthorized)
    (asserts! (not (get resolved alert-data)) err-already-resolved)
    
    (map-set risk-alerts
      { alert-id: alert-id }
      (merge alert-data {
        resolved: true,
        resolved-by: (some tx-sender),
        resolution-date: (some stacks-block-height),
        resolution-notes: resolution-notes
      })
    )
    
    (map-set tree-risk-count
      { tree-id: tree-id }
      (merge current-tree-risk {
        active-count: (- (get active-count current-tree-risk) u1)
      })
    )
    
    (var-set active-alerts (- (var-get active-alerts) u1))
    
    (if (is-eq (get priority alert-data) priority-critical)
      (var-set critical-alerts (- (var-get critical-alerts) u1))
      true
    )
    
    (if (is-authorized-authority tx-sender)
      (let
        (
          (authority-data (unwrap-panic (map-get? authorized-authorities { authority: tx-sender })))
        )
        (map-set authorized-authorities
          { authority: tx-sender }
          (merge authority-data { alerts-handled: (+ (get alerts-handled authority-data) u1) })
        )
      )
      true
    )
    
    (ok true)
  )
)

(define-public (notify-authority (alert-id uint) (authority principal))
  (let
    (
      (alert-data (unwrap! (map-get? risk-alerts { alert-id: alert-id }) err-not-found))
    )
    (asserts! (or (is-contract-owner) (is-eq tx-sender (get detected-by alert-data))) err-unauthorized)
    (asserts! (is-authorized-authority authority) err-unauthorized)
    (asserts! (not (get resolved alert-data)) err-already-resolved)
    
    (map-set authority-notifications
      { alert-id: alert-id, authority: authority }
      { notified-date: stacks-block-height, acknowledged: false, response-notes: "" }
    )
    
    (map-set risk-alerts
      { alert-id: alert-id }
      (merge alert-data { notification-sent: true })
    )
    
    (ok true)
  )
)

(define-public (acknowledge-notification (alert-id uint) (response-notes (string-ascii 500)))
  (let
    (
      (notification-data (unwrap! (map-get? authority-notifications { alert-id: alert-id, authority: tx-sender }) err-not-found))
    )
    (asserts! (is-authorized-authority tx-sender) err-unauthorized)
    
    (map-set authority-notifications
      { alert-id: alert-id, authority: tx-sender }
      (merge notification-data { acknowledged: true, response-notes: response-notes })
    )
    (ok true)
  )
)

(define-public (authorize-authority 
    (authority principal) 
    (jurisdiction (string-ascii 50))
    (contact-info (string-ascii 100))
  )
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set authorized-authorities
      { authority: authority }
      {
        authorized: true,
        jurisdiction: jurisdiction,
        contact-info: contact-info,
        alerts-handled: u0
      }
    )
    (ok true)
  )
)

(define-public (revoke-authority (authority principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (let
      (
        (authority-data (unwrap! (map-get? authorized-authorities { authority: authority }) err-not-found))
      )
      (map-set authorized-authorities
        { authority: authority }
        (merge authority-data { authorized: false })
      )
    )
    (ok true)
  )
)

;; read only functions
(define-read-only (get-alert (alert-id uint))
  (ok (map-get? risk-alerts { alert-id: alert-id }))
)

(define-read-only (get-tree-risk-count (tree-id uint))
  (ok (default-to { count: u0, active-count: u0 } (map-get? tree-risk-count { tree-id: tree-id })))
)

(define-read-only (get-tree-risk-history (tree-id uint) (history-index uint))
  (ok (map-get? tree-risk-history { tree-id: tree-id, history-index: history-index }))
)

(define-read-only (get-authority-notification (alert-id uint) (authority principal))
  (ok (map-get? authority-notifications { alert-id: alert-id, authority: authority }))
)

(define-read-only (get-authorized-authority (authority principal))
  (ok (map-get? authorized-authorities { authority: authority }))
)

(define-read-only (is-authority-authorized (authority principal))
  (ok (is-authorized-authority authority))
)

(define-read-only (get-risk-pattern (risk-type (string-ascii 30)) (latitude int) (longitude int))
  (let
    (
      (grid (get-location-grid latitude longitude))
    )
    (ok (map-get? risk-pattern-analysis { risk-type: risk-type, location-grid: grid }))
  )
)

(define-read-only (get-total-alerts)
  (ok (var-get total-alerts))
)

(define-read-only (get-active-alerts)
  (ok (var-get active-alerts))
)

(define-read-only (get-critical-alerts)
  (ok (var-get critical-alerts))
)


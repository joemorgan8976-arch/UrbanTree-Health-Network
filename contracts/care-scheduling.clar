;; title: care-scheduling
;; version: 1.0.0
;; summary: Intelligent tree maintenance dispatch system
;; description: Auto-dispatch pruning, watering, and treatment crews based on thresholds

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-unauthorized (err u402))
(define-constant err-already-completed (err u403))
(define-constant err-invalid-status (err u404))
(define-constant err-not-assigned (err u405))

;; Task types
(define-constant task-type-pruning "pruning")
(define-constant task-type-watering "watering")
(define-constant task-type-treatment "treatment")
(define-constant task-type-inspection "inspection")
(define-constant task-type-removal "removal")

;; Task status
(define-constant status-pending u1)
(define-constant status-assigned u2)
(define-constant status-in-progress u3)
(define-constant status-completed u4)
(define-constant status-cancelled u5)

;; data vars
(define-data-var task-id-nonce uint u0)
(define-data-var total-tasks uint u0)
(define-data-var active-tasks uint u0)
(define-data-var completed-tasks uint u0)

;; data maps
(define-map care-tasks
  { task-id: uint }
  {
    tree-id: uint,
    task-type: (string-ascii 30),
    priority: uint,
    status: uint,
    description: (string-ascii 500),
    created-at: uint,
    scheduled-date: uint,
    assigned-crew: (optional principal),
    assigned-at: (optional uint),
    completed-at: (optional uint),
    completion-notes: (string-ascii 500),
    estimated-duration: uint,
    actual-duration: uint,
    cost: uint
  }
)

(define-map tree-task-history
  { tree-id: uint, history-index: uint }
  { task-id: uint }
)

(define-map tree-task-count
  { tree-id: uint }
  { count: uint, pending-count: uint }
)

(define-map crew-assignments
  { crew: principal }
  {
    verified: bool,
    specialization: (string-ascii 50),
    tasks-completed: uint,
    tasks-active: uint,
    performance-score: uint
  }
)

(define-map task-thresholds
  { task-type: (string-ascii 30) }
  {
    health-score-threshold: uint,
    frequency-days: uint,
    auto-schedule: bool
  }
)

(define-map seasonal-schedule
  { season: (string-ascii 10), task-type: (string-ascii 30) }
  { recommended-frequency: uint, tasks-scheduled: uint }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-verified-crew (crew principal))
  (match (map-get? crew-assignments { crew: crew })
    crew-data (get verified crew-data)
    false
  )
)

(define-private (is-task-assigned-to-caller (task-id uint))
  (match (map-get? care-tasks { task-id: task-id })
    task-data
      (match (get assigned-crew task-data)
        assigned-crew (is-eq assigned-crew tx-sender)
        false
      )
    false
  )
)

;; public functions
(define-public (create-care-task
    (tree-id uint)
    (task-type (string-ascii 30))
    (priority uint)
    (description (string-ascii 500))
    (scheduled-date uint)
    (estimated-duration uint)
    (cost uint)
  )
  (let
    (
      (new-task-id (+ (var-get task-id-nonce) u1))
      (current-tree-tasks (default-to { count: u0, pending-count: u0 } (map-get? tree-task-count { tree-id: tree-id })))
      (new-history-index (+ (get count current-tree-tasks) u1))
    )
    (asserts! (or (is-contract-owner) (is-verified-crew tx-sender)) err-unauthorized)
    (asserts! (<= priority u5) err-invalid-status)
    
    (map-set care-tasks
      { task-id: new-task-id }
      {
        tree-id: tree-id,
        task-type: task-type,
        priority: priority,
        status: status-pending,
        description: description,
        created-at: stacks-block-height,
        scheduled-date: scheduled-date,
        assigned-crew: none,
        assigned-at: none,
        completed-at: none,
        completion-notes: "",
        estimated-duration: estimated-duration,
        actual-duration: u0,
        cost: cost
      }
    )
    
    (map-set tree-task-history
      { tree-id: tree-id, history-index: new-history-index }
      { task-id: new-task-id }
    )
    
    (map-set tree-task-count
      { tree-id: tree-id }
      {
        count: new-history-index,
        pending-count: (+ (get pending-count current-tree-tasks) u1)
      }
    )
    
    (var-set task-id-nonce new-task-id)
    (var-set total-tasks (+ (var-get total-tasks) u1))
    (var-set active-tasks (+ (var-get active-tasks) u1))
    
    (ok new-task-id)
  )
)

(define-public (assign-task (task-id uint) (crew principal))
  (let
    (
      (task-data (unwrap! (map-get? care-tasks { task-id: task-id }) err-not-found))
      (crew-data (unwrap! (map-get? crew-assignments { crew: crew }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (get verified crew-data) err-unauthorized)
    (asserts! (is-eq (get status task-data) status-pending) err-invalid-status)
    
    (map-set care-tasks
      { task-id: task-id }
      (merge task-data {
        status: status-assigned,
        assigned-crew: (some crew),
        assigned-at: (some stacks-block-height)
      })
    )
    
    (map-set crew-assignments
      { crew: crew }
      (merge crew-data {
        tasks-active: (+ (get tasks-active crew-data) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (start-task (task-id uint))
  (let
    (
      (task-data (unwrap! (map-get? care-tasks { task-id: task-id }) err-not-found))
    )
    (asserts! (is-task-assigned-to-caller task-id) err-unauthorized)
    (asserts! (is-eq (get status task-data) status-assigned) err-invalid-status)
    
    (map-set care-tasks
      { task-id: task-id }
      (merge task-data { status: status-in-progress })
    )
    (ok true)
  )
)

(define-public (complete-task (task-id uint) (completion-notes (string-ascii 500)) (actual-duration uint))
  (let
    (
      (task-data (unwrap! (map-get? care-tasks { task-id: task-id }) err-not-found))
      (tree-id (get tree-id task-data))
      (current-tree-tasks (unwrap! (map-get? tree-task-count { tree-id: tree-id }) err-not-found))
      (assigned-crew (unwrap! (get assigned-crew task-data) err-not-assigned))
      (crew-data (unwrap! (map-get? crew-assignments { crew: assigned-crew }) err-not-found))
    )
    (asserts! (or (is-contract-owner) (is-task-assigned-to-caller task-id)) err-unauthorized)
    (asserts! (is-eq (get status task-data) status-in-progress) err-invalid-status)
    
    (map-set care-tasks
      { task-id: task-id }
      (merge task-data {
        status: status-completed,
        completed-at: (some stacks-block-height),
        completion-notes: completion-notes,
        actual-duration: actual-duration
      })
    )
    
    (map-set tree-task-count
      { tree-id: tree-id }
      (merge current-tree-tasks {
        pending-count: (- (get pending-count current-tree-tasks) u1)
      })
    )
    
    (map-set crew-assignments
      { crew: assigned-crew }
      (merge crew-data {
        tasks-completed: (+ (get tasks-completed crew-data) u1),
        tasks-active: (- (get tasks-active crew-data) u1)
      })
    )
    
    (var-set active-tasks (- (var-get active-tasks) u1))
    (var-set completed-tasks (+ (var-get completed-tasks) u1))
    
    (ok true)
  )
)

(define-public (register-crew (crew principal) (specialization (string-ascii 50)))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set crew-assignments
      { crew: crew }
      {
        verified: true,
        specialization: specialization,
        tasks-completed: u0,
        tasks-active: u0,
        performance-score: u100
      }
    )
    (ok true)
  )
)

(define-public (update-crew-performance (crew principal) (new-score uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= new-score u100) err-invalid-status)
    
    (let
      (
        (crew-data (unwrap! (map-get? crew-assignments { crew: crew }) err-not-found))
      )
      (map-set crew-assignments
        { crew: crew }
        (merge crew-data { performance-score: new-score })
      )
    )
    (ok true)
  )
)

(define-public (set-task-threshold
    (task-type (string-ascii 30))
    (health-score-threshold uint)
    (frequency-days uint)
    (auto-schedule bool)
  )
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set task-thresholds
      { task-type: task-type }
      {
        health-score-threshold: health-score-threshold,
        frequency-days: frequency-days,
        auto-schedule: auto-schedule
      }
    )
    (ok true)
  )
)

;; read only functions
(define-read-only (get-task (task-id uint))
  (ok (map-get? care-tasks { task-id: task-id }))
)

(define-read-only (get-tree-task-count (tree-id uint))
  (ok (default-to { count: u0, pending-count: u0 } (map-get? tree-task-count { tree-id: tree-id })))
)

(define-read-only (get-tree-task-history (tree-id uint) (history-index uint))
  (ok (map-get? tree-task-history { tree-id: tree-id, history-index: history-index }))
)

(define-read-only (get-crew-info (crew principal))
  (ok (map-get? crew-assignments { crew: crew }))
)

(define-read-only (is-crew-verified (crew principal))
  (ok (is-verified-crew crew))
)

(define-read-only (get-task-threshold (task-type (string-ascii 30)))
  (ok (map-get? task-thresholds { task-type: task-type }))
)

(define-read-only (get-total-tasks)
  (ok (var-get total-tasks))
)

(define-read-only (get-active-tasks)
  (ok (var-get active-tasks))
)

(define-read-only (get-completed-tasks)
  (ok (var-get completed-tasks))
)


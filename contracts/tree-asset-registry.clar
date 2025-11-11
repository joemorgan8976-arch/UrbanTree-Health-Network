;; title: tree-asset-registry
;; version: 1.0.0
;; summary: Digital inventory system for urban tree assets
;; description: Register trees with species, location, canopy size, and maintenance history

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-data (err u104))

;; data vars
(define-data-var tree-id-nonce uint u0)
(define-data-var total-trees uint u0)
(define-data-var total-canopy-coverage uint u0)

;; data maps
(define-map trees
  { tree-id: uint }
  {
    species: (string-ascii 100),
    common-name: (string-ascii 100),
    latitude: int,
    longitude: int,
    canopy-diameter: uint,
    height: uint,
    planting-date: uint,
    last-inspection: uint,
    health-status: (string-ascii 20),
    jurisdiction: (string-ascii 50),
    owner: principal,
    active: bool
  }
)

(define-map tree-maintenance-records
  { tree-id: uint, record-id: uint }
  {
    maintenance-type: (string-ascii 50),
    performed-by: principal,
    date: uint,
    notes: (string-ascii 500),
    cost: uint
  }
)

(define-map maintenance-count
  { tree-id: uint }
  { count: uint }
)

(define-map tree-owners
  { owner: principal }
  { tree-count: uint }
)

(define-map location-grid
  { lat-grid: int, lon-grid: int }
  { tree-count: uint }
)

;; private functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-tree-owner (tree-id uint) (caller principal))
  (match (map-get? trees { tree-id: tree-id })
    tree-data (is-eq (get owner tree-data) caller)
    false
  )
)

(define-private (get-grid-coordinate (coordinate int))
  (/ coordinate 1000)
)

(define-private (increment-location-count (latitude int) (longitude int))
  (let
    (
      (lat-grid (get-grid-coordinate latitude))
      (lon-grid (get-grid-coordinate longitude))
      (current-count (default-to { tree-count: u0 } (map-get? location-grid { lat-grid: lat-grid, lon-grid: lon-grid })))
    )
    (map-set location-grid
      { lat-grid: lat-grid, lon-grid: lon-grid }
      { tree-count: (+ (get tree-count current-count) u1) }
    )
  )
)

;; public functions
(define-public (register-tree 
    (species (string-ascii 100))
    (common-name (string-ascii 100))
    (latitude int)
    (longitude int)
    (canopy-diameter uint)
    (height uint)
    (planting-date uint)
    (jurisdiction (string-ascii 50))
  )
  (let
    (
      (new-tree-id (+ (var-get tree-id-nonce) u1))
      (current-owner-data (default-to { tree-count: u0 } (map-get? tree-owners { owner: tx-sender })))
    )
    (asserts! (> canopy-diameter u0) err-invalid-data)
    (asserts! (> height u0) err-invalid-data)
    (asserts! (> (len species) u0) err-invalid-data)
    
    (map-set trees
      { tree-id: new-tree-id }
      {
        species: species,
        common-name: common-name,
        latitude: latitude,
        longitude: longitude,
        canopy-diameter: canopy-diameter,
        height: height,
        planting-date: planting-date,
        last-inspection: stacks-block-height,
        health-status: "healthy",
        jurisdiction: jurisdiction,
        owner: tx-sender,
        active: true
      }
    )
    
    (map-set maintenance-count { tree-id: new-tree-id } { count: u0 })
    (map-set tree-owners { owner: tx-sender } { tree-count: (+ (get tree-count current-owner-data) u1) })
    (increment-location-count latitude longitude)
    
    (var-set tree-id-nonce new-tree-id)
    (var-set total-trees (+ (var-get total-trees) u1))
    (var-set total-canopy-coverage (+ (var-get total-canopy-coverage) canopy-diameter))
    
    (ok new-tree-id)
  )
)

(define-public (update-tree-health (tree-id uint) (health-status (string-ascii 20)))
  (let
    (
      (tree-data (unwrap! (map-get? trees { tree-id: tree-id }) err-not-found))
    )
    (asserts! (or (is-contract-owner) (is-tree-owner tree-id tx-sender)) err-unauthorized)
    (asserts! (get active tree-data) err-not-found)
    
    (map-set trees
      { tree-id: tree-id }
      (merge tree-data { health-status: health-status, last-inspection: stacks-block-height })
    )
    (ok true)
  )
)

(define-public (update-canopy-size (tree-id uint) (new-diameter uint))
  (let
    (
      (tree-data (unwrap! (map-get? trees { tree-id: tree-id }) err-not-found))
      (old-diameter (get canopy-diameter tree-data))
    )
    (asserts! (or (is-contract-owner) (is-tree-owner tree-id tx-sender)) err-unauthorized)
    (asserts! (get active tree-data) err-not-found)
    (asserts! (> new-diameter u0) err-invalid-data)
    
    (map-set trees
      { tree-id: tree-id }
      (merge tree-data { canopy-diameter: new-diameter, last-inspection: stacks-block-height })
    )
    
    (if (> new-diameter old-diameter)
      (var-set total-canopy-coverage (+ (var-get total-canopy-coverage) (- new-diameter old-diameter)))
      (var-set total-canopy-coverage (- (var-get total-canopy-coverage) (- old-diameter new-diameter)))
    )
    (ok true)
  )
)

(define-public (add-maintenance-record
    (tree-id uint)
    (maintenance-type (string-ascii 50))
    (notes (string-ascii 500))
    (cost uint)
  )
  (let
    (
      (tree-data (unwrap! (map-get? trees { tree-id: tree-id }) err-not-found))
      (current-count (default-to { count: u0 } (map-get? maintenance-count { tree-id: tree-id })))
      (new-record-id (+ (get count current-count) u1))
    )
    (asserts! (get active tree-data) err-not-found)
    
    (map-set tree-maintenance-records
      { tree-id: tree-id, record-id: new-record-id }
      {
        maintenance-type: maintenance-type,
        performed-by: tx-sender,
        date: stacks-block-height,
        notes: notes,
        cost: cost
      }
    )
    
    (map-set maintenance-count { tree-id: tree-id } { count: new-record-id })
    (ok new-record-id)
  )
)

(define-public (deactivate-tree (tree-id uint))
  (let
    (
      (tree-data (unwrap! (map-get? trees { tree-id: tree-id }) err-not-found))
    )
    (asserts! (or (is-contract-owner) (is-tree-owner tree-id tx-sender)) err-unauthorized)
    (asserts! (get active tree-data) err-not-found)
    
    (map-set trees
      { tree-id: tree-id }
      (merge tree-data { active: false })
    )
    
    (var-set total-trees (- (var-get total-trees) u1))
    (var-set total-canopy-coverage (- (var-get total-canopy-coverage) (get canopy-diameter tree-data)))
    (ok true)
  )
)

(define-public (transfer-tree-ownership (tree-id uint) (new-owner principal))
  (let
    (
      (tree-data (unwrap! (map-get? trees { tree-id: tree-id }) err-not-found))
      (old-owner (get owner tree-data))
      (old-owner-data (default-to { tree-count: u0 } (map-get? tree-owners { owner: old-owner })))
      (new-owner-data (default-to { tree-count: u0 } (map-get? tree-owners { owner: new-owner })))
    )
    (asserts! (is-tree-owner tree-id tx-sender) err-unauthorized)
    (asserts! (get active tree-data) err-not-found)
    
    (map-set trees
      { tree-id: tree-id }
      (merge tree-data { owner: new-owner })
    )
    
    (map-set tree-owners { owner: old-owner } { tree-count: (- (get tree-count old-owner-data) u1) })
    (map-set tree-owners { owner: new-owner } { tree-count: (+ (get tree-count new-owner-data) u1) })
    (ok true)
  )
)

;; read only functions
(define-read-only (get-tree (tree-id uint))
  (ok (map-get? trees { tree-id: tree-id }))
)

(define-read-only (get-maintenance-record (tree-id uint) (record-id uint))
  (ok (map-get? tree-maintenance-records { tree-id: tree-id, record-id: record-id }))
)

(define-read-only (get-maintenance-count (tree-id uint))
  (ok (default-to { count: u0 } (map-get? maintenance-count { tree-id: tree-id })))
)

(define-read-only (get-owner-tree-count (owner principal))
  (ok (default-to { tree-count: u0 } (map-get? tree-owners { owner: owner })))
)

(define-read-only (get-location-tree-count (latitude int) (longitude int))
  (let
    (
      (lat-grid (get-grid-coordinate latitude))
      (lon-grid (get-grid-coordinate longitude))
    )
    (ok (default-to { tree-count: u0 } (map-get? location-grid { lat-grid: lat-grid, lon-grid: lon-grid })))
  )
)

(define-read-only (get-total-trees)
  (ok (var-get total-trees))
)

(define-read-only (get-total-canopy-coverage)
  (ok (var-get total-canopy-coverage))
)

(define-read-only (get-next-tree-id)
  (ok (+ (var-get tree-id-nonce) u1))
)


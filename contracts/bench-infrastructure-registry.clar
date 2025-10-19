;; Bench Infrastructure Registry Contract
;; Manages the complete registry of public benches with location tracking,
;; condition monitoring, and accessibility feature documentation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-UNAUTHORIZED (err u104))

;; Data Variables
(define-data-var bench-counter uint u0)
(define-data-var total-benches uint u0)
(define-data-var registry-version uint u1)

;; Data Maps
(define-map benches
  { bench-id: uint }
  {
    location: { latitude: int, longitude: int },
    address: (string-ascii 200),
    installation-date: uint,
    bench-type: (string-ascii 50),
    material: (string-ascii 30),
    condition: (string-ascii 20),
    accessibility-features: (list 5 (string-ascii 50)),
    last-inspection: uint,
    maintenance-history: (list 10 uint),
    qr-code: (string-ascii 100),
    sponsor-info: (optional (string-ascii 100)),
    is-active: bool
  }
)

(define-map bench-locations
  { latitude: int, longitude: int }
  { bench-ids: (list 10 uint) }
)

(define-map bench-conditions
  { condition: (string-ascii 20) }
  { bench-count: uint }
)

(define-map authorized-inspectors
  { inspector: principal }
  { authorized: bool, registration-date: uint }
)

(define-map bench-sponsors
  { bench-id: uint }
  { sponsor: principal, sponsorship-date: uint, dedication-text: (string-ascii 100) }
)

;; Helper Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-authorized-inspector)
  (default-to false
    (get authorized (map-get? authorized-inspectors { inspector: tx-sender }))
  )
)

(define-private (validate-coordinates (lat int) (lng int))
  (and
    (and (>= lat -90000000) (<= lat 90000000))
    (and (>= lng -180000000) (<= lng 180000000))
  )
)

(define-private (increment-bench-counter)
  (let ((current-counter (var-get bench-counter)))
    (var-set bench-counter (+ current-counter u1))
    current-counter
  )
)

(define-private (update-condition-count (condition (string-ascii 20)) (increment bool))
  (let ((current-count (default-to u0 (get bench-count (map-get? bench-conditions { condition: condition })))))
    (map-set bench-conditions
      { condition: condition }
      { bench-count: (if increment (+ current-count u1) (- current-count u1)) }
    )
  )
)

;; Public Functions

;; Register a new bench in the system
(define-public (register-bench
  (latitude int)
  (longitude int)
  (address (string-ascii 200))
  (bench-type (string-ascii 50))
  (material (string-ascii 30))
  (accessibility-features (list 5 (string-ascii 50)))
  (sponsor-info (optional (string-ascii 100)))
)
  (let (
    (bench-id (increment-bench-counter))
    (installation-date stacks-block-height)
    (qr-code (concat "QR-BENCH-" (int-to-ascii bench-id)))
  )
    (asserts! (or (is-contract-owner) (is-authorized-inspector)) ERR-UNAUTHORIZED)
    (asserts! (validate-coordinates latitude longitude) ERR-INVALID-INPUT)
    (asserts! (> (len address) u0) ERR-INVALID-INPUT)
    (asserts! (> (len bench-type) u0) ERR-INVALID-INPUT)
    
    ;; Create bench record
    (map-set benches
      { bench-id: bench-id }
      {
        location: { latitude: latitude, longitude: longitude },
        address: address,
        installation-date: installation-date,
        bench-type: bench-type,
        material: material,
        condition: "excellent",
        accessibility-features: accessibility-features,
        last-inspection: installation-date,
        maintenance-history: (list),
        qr-code: qr-code,
        sponsor-info: sponsor-info,
        is-active: true
      }
    )
    
    ;; Update location mapping
    (let ((existing-location (map-get? bench-locations { latitude: latitude, longitude: longitude })))
      (match existing-location
        location-data
        (map-set bench-locations
          { latitude: latitude, longitude: longitude }
          { bench-ids: (unwrap! (as-max-len? (append (get bench-ids location-data) bench-id) u10) ERR-INVALID-INPUT) }
        )
        (map-set bench-locations
          { latitude: latitude, longitude: longitude }
          { bench-ids: (list bench-id) }
        )
      )
    )
    
    ;; Update condition count
    (update-condition-count "excellent" true)
    
    ;; Update total benches counter
    (var-set total-benches (+ (var-get total-benches) u1))
    
    (ok bench-id)
  )
)

;; Update bench condition after inspection
(define-public (update-bench-condition
  (bench-id uint)
  (new-condition (string-ascii 20))
  (maintenance-record-id uint)
)
  (let ((bench-data (unwrap! (map-get? benches { bench-id: bench-id }) ERR-NOT-FOUND)))
    (asserts! (or (is-contract-owner) (is-authorized-inspector)) ERR-UNAUTHORIZED)
    (asserts! (get is-active bench-data) ERR-NOT-FOUND)
    
    ;; Update condition counts
    (update-condition-count (get condition bench-data) false)
    (update-condition-count new-condition true)
    
    ;; Update bench record
    (map-set benches
      { bench-id: bench-id }
      (merge bench-data {
        condition: new-condition,
        last-inspection: stacks-block-height,
        maintenance-history: (unwrap! (as-max-len?
          (append (get maintenance-history bench-data) maintenance-record-id)
          u10
        ) ERR-INVALID-INPUT)
      })
    )
    
    (ok true)
  )
)

;; Add sponsorship information to a bench
(define-public (sponsor-bench
  (bench-id uint)
  (dedication-text (string-ascii 100))
)
  (let ((bench-data (unwrap! (map-get? benches { bench-id: bench-id }) ERR-NOT-FOUND)))
    (asserts! (get is-active bench-data) ERR-NOT-FOUND)
    (asserts! (is-none (map-get? bench-sponsors { bench-id: bench-id })) ERR-ALREADY-EXISTS)
    
    ;; Record sponsorship
    (map-set bench-sponsors
      { bench-id: bench-id }
      {
        sponsor: tx-sender,
        sponsorship-date: stacks-block-height,
        dedication-text: dedication-text
      }
    )
    
    ;; Update bench with sponsor info
    (map-set benches
      { bench-id: bench-id }
      (merge bench-data {
        sponsor-info: (some dedication-text)
      })
    )
    
    (ok true)
  )
)

;; Authorize inspector
(define-public (authorize-inspector (inspector principal))
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (map-set authorized-inspectors
      { inspector: inspector }
      { authorized: true, registration-date: stacks-block-height }
    )
    (ok true)
  )
)

;; Revoke inspector authorization
(define-public (revoke-inspector (inspector principal))
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (map-delete authorized-inspectors { inspector: inspector })
    (ok true)
  )
)

;; Deactivate a bench (soft delete)
(define-public (deactivate-bench (bench-id uint))
  (let ((bench-data (unwrap! (map-get? benches { bench-id: bench-id }) ERR-NOT-FOUND)))
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (asserts! (get is-active bench-data) ERR-NOT-FOUND)
    
    ;; Update bench status
    (map-set benches
      { bench-id: bench-id }
      (merge bench-data { is-active: false })
    )
    
    ;; Update condition count
    (update-condition-count (get condition bench-data) false)
    
    ;; Update total benches counter
    (var-set total-benches (- (var-get total-benches) u1))
    
    (ok true)
  )
)

;; Read-only functions

;; Get bench details by ID
(define-read-only (get-bench (bench-id uint))
  (map-get? benches { bench-id: bench-id })
)

;; Get benches at specific location
(define-read-only (get-benches-at-location (latitude int) (longitude int))
  (map-get? bench-locations { latitude: latitude, longitude: longitude })
)

;; Get condition statistics
(define-read-only (get-condition-stats (condition (string-ascii 20)))
  (map-get? bench-conditions { condition: condition })
)

;; Get sponsorship information
(define-read-only (get-bench-sponsor (bench-id uint))
  (map-get? bench-sponsors { bench-id: bench-id })
)

;; Check if inspector is authorized
(define-read-only (is-inspector-authorized (inspector principal))
  (default-to false
    (get authorized (map-get? authorized-inspectors { inspector: inspector }))
  )
)

;; Get total bench count
(define-read-only (get-total-benches)
  (var-get total-benches)
)

;; Get current bench counter
(define-read-only (get-bench-counter)
  (var-get bench-counter)
)

;; Get registry version
(define-read-only (get-registry-version)
  (var-get registry-version)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; title: bench-infrastructure-registry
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


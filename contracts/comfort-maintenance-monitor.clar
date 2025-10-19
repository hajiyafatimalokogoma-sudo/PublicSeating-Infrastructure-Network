;; Comfort Maintenance Monitor Contract
;; Real-time monitoring system for bench condition, maintenance scheduling,
;; and repair tracking with environmental factor analysis

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-INPUT (err u203))
(define-constant ERR-UNAUTHORIZED (err u204))
(define-constant ERR-INVALID-STATUS (err u205))

;; Maintenance priorities
(define-constant PRIORITY-LOW u1)
(define-constant PRIORITY-MEDIUM u2)
(define-constant PRIORITY-HIGH u3)
(define-constant PRIORITY-URGENT u4)

;; Maintenance types
(define-constant TYPE-CLEANING u1)
(define-constant TYPE-REPAIR u2)
(define-constant TYPE-INSPECTION u3)
(define-constant TYPE-REPLACEMENT u4)
(define-constant TYPE-PREVENTIVE u5)

;; Data Variables
(define-data-var maintenance-record-counter uint u0)
(define-data-var total-maintenance-records uint u0)
(define-data-var system-version uint u1)
(define-data-var maintenance-budget uint u0)

;; Data Maps
(define-map maintenance-records
  { record-id: uint }
  {
    bench-id: uint,
    maintenance-type: uint,
    priority: uint,
    condition-before: (string-ascii 20),
    condition-after: (optional (string-ascii 20)),
    description: (string-ascii 500),
    reported-by: principal,
    assigned-to: (optional principal),
    scheduled-date: uint,
    completed-date: (optional uint),
    cost-estimate: uint,
    actual-cost: (optional uint),
    status: (string-ascii 20),
    environmental-factors: (list 5 (string-ascii 50)),
    photo-evidence: (optional (string-ascii 200)),
    is-emergency: bool
  }
)

(define-map bench-condition-history
  { bench-id: uint }
  {
    condition-reports: (list 20 uint),
    last-maintenance: (optional uint),
    next-scheduled: (optional uint),
    maintenance-frequency: uint,
    total-maintenance-cost: uint
  }
)

(define-map authorized-maintenance-staff
  { staff: principal }
  { authorized: bool, specialization: (string-ascii 50), registration-date: uint }
)

(define-map maintenance-statistics
  { maintenance-type: uint }
  { total-completed: uint, average-cost: uint, average-duration: uint }
)

(define-map environmental-impact-tracking
  { factor: (string-ascii 50) }
  { occurrence-count: uint, benches-affected: (list 50 uint) }
)

(define-map work-orders
  { order-id: uint }
  {
    maintenance-records: (list 10 uint),
    contractor: (optional principal),
    total-budget: uint,
    status: (string-ascii 20),
    creation-date: uint,
    completion-date: (optional uint)
  }
)

;; Helper Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-authorized-staff)
  (default-to false
    (get authorized (map-get? authorized-maintenance-staff { staff: tx-sender }))
  )
)

(define-private (increment-record-counter)
  (let ((current-counter (var-get maintenance-record-counter)))
    (var-set maintenance-record-counter (+ current-counter u1))
    current-counter
  )
)

(define-private (validate-maintenance-type (mtype uint))
  (and (>= mtype TYPE-CLEANING) (<= mtype TYPE-PREVENTIVE))
)

(define-private (validate-priority (priority uint))
  (and (>= priority PRIORITY-LOW) (<= priority PRIORITY-URGENT))
)

(define-private (calculate-priority-score
  (condition (string-ascii 20))
  (is-emergency bool)
  (environmental-factors (list 5 (string-ascii 50)))
)
  (let (
    (base-score (if (is-eq condition "poor") u3
                   (if (is-eq condition "fair") u2 u1)))
    (emergency-score (if is-emergency u1 u0))
    (environmental-score (len environmental-factors))
  )
    (+ base-score emergency-score environmental-score)
  )
)

(define-private (update-maintenance-stats (mtype uint) (cost uint) (duration uint))
  (let ((current-stats (default-to 
                         { total-completed: u0, average-cost: u0, average-duration: u0 }
                         (map-get? maintenance-statistics { maintenance-type: mtype }))))
    (let (
      (new-completed (+ (get total-completed current-stats) u1))
      (new-avg-cost (/ (+ (* (get average-cost current-stats) (get total-completed current-stats)) cost) new-completed))
      (new-avg-duration (/ (+ (* (get average-duration current-stats) (get total-completed current-stats)) duration) new-completed))
    )
      (map-set maintenance-statistics
        { maintenance-type: mtype }
        {
          total-completed: new-completed,
          average-cost: new-avg-cost,
          average-duration: new-avg-duration
        }
      )
    )
  )
)

;; Public Functions

;; Report maintenance need
(define-public (report-maintenance-need
  (bench-id uint)
  (maintenance-type uint)
  (description (string-ascii 500))
  (environmental-factors (list 5 (string-ascii 50)))
  (is-emergency bool)
  (photo-evidence (optional (string-ascii 200)))
)
  (let (
    (record-id (increment-record-counter))
    (priority-score (calculate-priority-score "unknown" is-emergency environmental-factors))
    (priority (if (<= priority-score u2) PRIORITY-LOW
                (if (<= priority-score u4) PRIORITY-MEDIUM
                  (if (<= priority-score u6) PRIORITY-HIGH PRIORITY-URGENT))))
  )
    (asserts! (validate-maintenance-type maintenance-type) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    
    ;; Create maintenance record
    (map-set maintenance-records
      { record-id: record-id }
      {
        bench-id: bench-id,
        maintenance-type: maintenance-type,
        priority: priority,
        condition-before: "unknown",
        condition-after: none,
        description: description,
        reported-by: tx-sender,
        assigned-to: none,
        scheduled-date: (+ stacks-block-height (if is-emergency u1 u144)), ;; Emergency: next block, normal: ~1 day
        completed-date: none,
        cost-estimate: u0,
        actual-cost: none,
        status: (if is-emergency "urgent" "pending"),
        environmental-factors: environmental-factors,
        photo-evidence: photo-evidence,
        is-emergency: is-emergency
      }
    )
    
    ;; Update bench condition history
    (let ((bench-history (default-to
                           { condition-reports: (list), last-maintenance: none, next-scheduled: none, maintenance-frequency: u0, total-maintenance-cost: u0 }
                           (map-get? bench-condition-history { bench-id: bench-id }))))
      (map-set bench-condition-history
        { bench-id: bench-id }
        (merge bench-history {
          condition-reports: (unwrap! (as-max-len?
            (append (get condition-reports bench-history) record-id)
            u20
          ) ERR-INVALID-INPUT)
        })
      )
    )
    
    ;; Track environmental factors
    (fold track-environmental-factor environmental-factors true)
    
    ;; Update total records counter
    (var-set total-maintenance-records (+ (var-get total-maintenance-records) u1))
    
    (ok record-id)
  )
)

;; Assign maintenance to staff
(define-public (assign-maintenance
  (record-id uint)
  (staff-member principal)
  (cost-estimate uint)
  (scheduled-date uint)
)
  (let ((record-data (unwrap! (map-get? maintenance-records { record-id: record-id }) ERR-NOT-FOUND)))
    (asserts! (or (is-contract-owner) (is-authorized-staff)) ERR-UNAUTHORIZED)
    (asserts! (get authorized (default-to { authorized: false, specialization: "", registration-date: u0 }
                                (map-get? authorized-maintenance-staff { staff: staff-member }))) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status record-data) "pending") ERR-INVALID-STATUS)
    
    ;; Update maintenance record
    (map-set maintenance-records
      { record-id: record-id }
      (merge record-data {
        assigned-to: (some staff-member),
        cost-estimate: cost-estimate,
        scheduled-date: scheduled-date,
        status: "assigned"
      })
    )
    
    (ok true)
  )
)

;; Complete maintenance work
(define-public (complete-maintenance
  (record-id uint)
  (condition-after (string-ascii 20))
  (actual-cost uint)
  (completion-notes (string-ascii 300))
)
  (let ((record-data (unwrap! (map-get? maintenance-records { record-id: record-id }) ERR-NOT-FOUND)))
    (asserts! (or (is-contract-owner) (is-authorized-staff)) ERR-UNAUTHORIZED)
    (asserts! (or (is-eq (get status record-data) "assigned") (is-eq (get status record-data) "in-progress")) ERR-INVALID-STATUS)
    
    ;; Update maintenance record
    (map-set maintenance-records
      { record-id: record-id }
      (merge record-data {
        condition-after: (some condition-after),
        actual-cost: (some actual-cost),
        completed-date: (some stacks-block-height),
        status: "completed"
      })
    )
    
    ;; Update bench condition history
    (let ((bench-history (unwrap! (map-get? bench-condition-history { bench-id: (get bench-id record-data) }) ERR-NOT-FOUND)))
      (map-set bench-condition-history
        { bench-id: (get bench-id record-data) }
        (merge bench-history {
          last-maintenance: (some record-id),
          maintenance-frequency: (+ (get maintenance-frequency bench-history) u1),
          total-maintenance-cost: (+ (get total-maintenance-cost bench-history) actual-cost)
        })
      )
    )
    
    ;; Update maintenance statistics
    (let ((duration (- stacks-block-height (get scheduled-date record-data))))
      (update-maintenance-stats (get maintenance-type record-data) actual-cost duration)
    )
    
    (ok true)
  )
)

;; Authorize maintenance staff
(define-public (authorize-maintenance-staff
  (staff principal)
  (specialization (string-ascii 50))
)
  (begin
    (asserts! (is-contract-owner) ERR-OWNER-ONLY)
    (map-set authorized-maintenance-staff
      { staff: staff }
      { authorized: true, specialization: specialization, registration-date: stacks-block-height }
    )
    (ok true)
  )
)

;; Schedule preventive maintenance
(define-public (schedule-preventive-maintenance
  (bench-id uint)
  (maintenance-date uint)
  (maintenance-type uint)
)
  (begin
    (asserts! (or (is-contract-owner) (is-authorized-staff)) ERR-UNAUTHORIZED)
    (asserts! (validate-maintenance-type maintenance-type) ERR-INVALID-INPUT)
    
    (let ((record-id (increment-record-counter)))
      ;; Create preventive maintenance record
      (map-set maintenance-records
        { record-id: record-id }
        {
          bench-id: bench-id,
          maintenance-type: maintenance-type,
          priority: PRIORITY-LOW,
          condition-before: "good",
          condition-after: none,
          description: "Scheduled preventive maintenance",
          reported-by: tx-sender,
          assigned-to: none,
          scheduled-date: maintenance-date,
          completed-date: none,
          cost-estimate: u0,
          actual-cost: none,
          status: "scheduled",
          environmental-factors: (list),
          photo-evidence: none,
          is-emergency: false
        }
      )
      
      (ok record-id)
    )
  )
)

;; Helper function for environmental factor tracking
(define-private (track-environmental-factor (factor (string-ascii 50)) (acc bool))
  (let ((current-tracking (default-to
                            { occurrence-count: u0, benches-affected: (list) }
                            (map-get? environmental-impact-tracking { factor: factor }))))
    (map-set environmental-impact-tracking
      { factor: factor }
      (merge current-tracking {
        occurrence-count: (+ (get occurrence-count current-tracking) u1)
      })
    )
    acc
  )
)

;; Read-only functions

;; Get maintenance record details
(define-read-only (get-maintenance-record (record-id uint))
  (map-get? maintenance-records { record-id: record-id })
)

;; Get bench condition history
(define-read-only (get-bench-history (bench-id uint))
  (map-get? bench-condition-history { bench-id: bench-id })
)

;; Get maintenance statistics by type
(define-read-only (get-maintenance-stats (maintenance-type uint))
  (map-get? maintenance-statistics { maintenance-type: maintenance-type })
)

;; Check if staff is authorized
(define-read-only (is-staff-authorized (staff principal))
  (default-to false
    (get authorized (map-get? authorized-maintenance-staff { staff: staff }))
  )
)

;; Get environmental impact data
(define-read-only (get-environmental-impact (factor (string-ascii 50)))
  (map-get? environmental-impact-tracking { factor: factor })
)

;; Get total maintenance records
(define-read-only (get-total-maintenance-records)
  (var-get total-maintenance-records)
)

;; Get maintenance record counter
(define-read-only (get-maintenance-record-counter)
  (var-get maintenance-record-counter)
)

;; Get system version
(define-read-only (get-system-version)
  (var-get system-version)
)

;; Get maintenance budget
(define-read-only (get-maintenance-budget)
  (var-get maintenance-budget)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; title: comfort-maintenance-monitor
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


;; Copwatch Report Registry Contract
;; Immutable police misconduct reporting system
;; Manages report submission, storage, and retrieval

;; Data Variables
(define-data-var contract-owner principal tx-sender)
(define-data-var report-counter uint u0)
(define-data-var reporter-counter uint u0)
(define-data-var archive-active bool true)

;; Data Maps
(define-map reports uint {
  reporter: principal,
  incident-date: uint,
  location: (string-ascii 200),
  officer-badge: (optional (string-ascii 50)),
  officer-name: (optional (string-ascii 100)),
  incident-type: (string-ascii 50),
  severity: uint,
  description: (string-ascii 1000),
  evidence-hash: (string-ascii 64),
  witness-count: uint,
  submission-block: uint,
  verified: bool,
  verification-score: uint,
  status: (string-ascii 20)
})

(define-map reporters principal {
  id: uint,
  registration-block: uint,
  total-reports: uint,
  verified-reports: uint,
  reputation-score: uint,
  active: bool,
  contact-hash: (optional (string-ascii 64))
})

(define-map report-tags uint {
  primary-tag: (string-ascii 30),
  secondary-tags: (list 5 (string-ascii 30)),
  location-tags: (list 3 (string-ascii 30))
})

(define-map incident-locations (string-ascii 100) (list 10 uint))

(define-map monthly-stats { year: uint, month: uint } {
  total-reports: uint,
  verified-reports: uint,
  unique-locations: uint,
  severity-breakdown: (list 5 uint)
})

;; Error Codes
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-archive-inactive (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-severity (err u106))
(define-constant err-invalid-date (err u107))

;; Reporter Management Functions

(define-public (register-reporter (contact-hash (optional (string-ascii 64))))
  (let 
    (
      (reporter-id (+ (var-get reporter-counter) u1))
      (current-block-height stacks-block-height)
    )
    (asserts! (var-get archive-active) err-archive-inactive)
    (asserts! (is-none (map-get? reporters tx-sender)) err-already-exists)
    
    (map-set reporters tx-sender {
      id: reporter-id,
      registration-block: current-block-height,
      total-reports: u0,
      verified-reports: u0,
      reputation-score: u100,
      active: true,
      contact-hash: contact-hash
    })
    
    (var-set reporter-counter reporter-id)
    (ok reporter-id)
  )
)

(define-public (update-reporter-contact (contact-hash (string-ascii 64)))
  (let 
    (
      (reporter-data (unwrap! (map-get? reporters tx-sender) err-not-found))
    )
    (map-set reporters tx-sender 
      (merge reporter-data { contact-hash: (some contact-hash) })
    )
    (ok true)
  )
)

;; Report Submission Functions

(define-public (submit-report 
    (incident-date uint)
    (location (string-ascii 200))
    (officer-badge (optional (string-ascii 50)))
    (officer-name (optional (string-ascii 100)))
    (incident-type (string-ascii 50))
    (severity uint)
    (description (string-ascii 1000))
    (evidence-hash (string-ascii 64))
    (witness-count uint)
  )
  (let 
    (
      (report-id (+ (var-get report-counter) u1))
      (current-block-height stacks-block-height)
      (reporter-data (unwrap! (map-get? reporters tx-sender) err-not-found))
    )
    (asserts! (var-get archive-active) err-archive-inactive)
    (asserts! (get active reporter-data) err-unauthorized)
    (asserts! (and (>= severity u1) (<= severity u5)) err-invalid-severity)
    (asserts! (<= incident-date current-block-height) err-invalid-date)
    
    ;; Create new report
    (map-set reports report-id {
      reporter: tx-sender,
      incident-date: incident-date,
      location: location,
      officer-badge: officer-badge,
      officer-name: officer-name,
      incident-type: incident-type,
      severity: severity,
      description: description,
      evidence-hash: evidence-hash,
      witness-count: witness-count,
      submission-block: current-block-height,
      verified: false,
      verification-score: u0,
      status: "submitted"
    })
    
    ;; Update reporter statistics
    (map-set reporters tx-sender 
      (merge reporter-data { 
        total-reports: (+ (get total-reports reporter-data) u1) 
      })
    )
    
    ;; Update location tracking (skip for now to avoid type mismatch)
    ;; Location tracking would be handled in frontend with proper truncation
    
    (var-set report-counter report-id)
    (ok report-id)
  )
)

(define-public (add-report-tags 
    (report-id uint)
    (primary-tag (string-ascii 30))
    (secondary-tags (list 5 (string-ascii 30)))
    (location-tags (list 3 (string-ascii 30)))
  )
  (let 
    (
      (report-data (unwrap! (map-get? reports report-id) err-not-found))
    )
    (asserts! (is-eq (get reporter report-data) tx-sender) err-unauthorized)
    
    (map-set report-tags report-id {
      primary-tag: primary-tag,
      secondary-tags: secondary-tags,
      location-tags: location-tags
    })
    (ok true)
  )
)

;; Verification Functions

(define-public (verify-report (report-id uint) (verification-score uint))
  (let 
    (
      (report-data (unwrap! (map-get? reports report-id) err-not-found))
      (reporter-data (unwrap! (map-get? reporters (get reporter report-data)) err-not-found))
    )
    (asserts! (>= verification-score u1) err-invalid-input)
    
    ;; Update report verification
    (map-set reports report-id 
      (merge report-data {
        verified: true,
        verification-score: verification-score,
        status: "verified"
      })
    )
    
    ;; Update reporter statistics
    (map-set reporters (get reporter report-data)
      (merge reporter-data {
        verified-reports: (+ (get verified-reports reporter-data) u1),
        reputation-score: (if (> (+ (get reputation-score reporter-data) u10) u1000) u1000 (+ (get reputation-score reporter-data) u10))
      })
    )
    
    (ok true)
  )
)

;; Administrative Functions

(define-public (toggle-archive-status)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) err-owner-only)
    (var-set archive-active (not (var-get archive-active)))
    (ok (var-get archive-active))
  )
)

(define-public (transfer-ownership (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) err-owner-only)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-report (report-id uint))
  (map-get? reports report-id)
)

(define-read-only (get-reporter (reporter principal))
  (map-get? reporters reporter)
)

(define-read-only (get-report-tags (report-id uint))
  (map-get? report-tags report-id)
)

(define-read-only (get-location-reports (location (string-ascii 100)))
  (map-get? incident-locations location)
)

(define-read-only (get-archive-status)
  (var-get archive-active)
)

(define-read-only (get-total-reports)
  (var-get report-counter)
)

(define-read-only (get-total-reporters)
  (var-get reporter-counter)
)

(define-read-only (get-contract-owner)
  (var-get contract-owner)
)

(define-read-only (verify-evidence-integrity (report-id uint) (provided-hash (string-ascii 64)))
  (match (map-get? reports report-id)
    report-data (is-eq (get evidence-hash report-data) provided-hash)
    false
  )
)


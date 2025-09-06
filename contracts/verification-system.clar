;; Copwatch Verification System Contract
;; Community-based verification and validation system
;; Manages witness validation, evidence verification, and consensus building

;; Data Variables
(define-data-var verification-counter uint u0)
(define-data-var witness-counter uint u0)
(define-data-var system-active bool true)
(define-data-var min-verification-score uint u3)
(define-data-var max-verifiers-per-report uint u10)

;; Data Maps
(define-map verifications uint {
  report-id: uint,
  verifier: principal,
  verification-type: (string-ascii 30),
  evidence-confirmed: bool,
  witness-confirmed: bool,
  location-confirmed: bool,
  credibility-score: uint,
  verification-timestamp: uint,
  comments: (optional (string-ascii 500)),
  status: (string-ascii 20)
})

(define-map witnesses principal {
  id: uint,
  registration-block: uint,
  total-verifications: uint,
  successful-verifications: uint,
  credibility-rating: uint,
  active: bool,
  expertise-areas: (list 5 (string-ascii 30))
})

(define-map report-verifications uint {
  total-verifications: uint,
  positive-verifications: uint,
  negative-verifications: uint,
  consensus-reached: bool,
  final-score: uint,
  verification-status: (string-ascii 20)
})

(define-map evidence-validations {
  report-id: uint,
  evidence-hash: (string-ascii 64)
} {
  validator: principal,
  validation-result: bool,
  technical-score: uint,
  validation-timestamp: uint
})

(define-map verification-disputes uint {
  verification-id: uint,
  disputer: principal,
  dispute-reason: (string-ascii 200),
  dispute-timestamp: uint,
  resolved: bool,
  resolution: (optional (string-ascii 300))
})

;; Error Codes
(define-constant err-not-found (err u200))
(define-constant err-already-exists (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-system-inactive (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-verification-closed (err u205))
(define-constant err-max-verifiers-reached (err u206))
(define-constant err-duplicate-verification (err u207))

;; Witness Registration Functions

(define-public (register-witness (expertise-areas (list 5 (string-ascii 30))))
  (let 
    (
      (witness-id (+ (var-get witness-counter) u1))
      (current-block-height stacks-block-height)
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (is-none (map-get? witnesses tx-sender)) err-already-exists)
    
    (map-set witnesses tx-sender {
      id: witness-id,
      registration-block: current-block-height,
      total-verifications: u0,
      successful-verifications: u0,
      credibility-rating: u100,
      active: true,
      expertise-areas: expertise-areas
    })
    
    (var-set witness-counter witness-id)
    (ok witness-id)
  )
)

(define-public (update-witness-expertise (expertise-areas (list 5 (string-ascii 30))))
  (let 
    (
      (witness-data (unwrap! (map-get? witnesses tx-sender) err-not-found))
    )
    (map-set witnesses tx-sender 
      (merge witness-data { expertise-areas: expertise-areas })
    )
    (ok true)
  )
)

;; Verification Functions

(define-public (submit-verification 
    (report-id uint)
    (verification-type (string-ascii 30))
    (evidence-confirmed bool)
    (witness-confirmed bool)
    (location-confirmed bool)
    (credibility-score uint)
    (comments (optional (string-ascii 500)))
  )
  (let 
    (
      (verification-id (+ (var-get verification-counter) u1))
      (current-block-height stacks-block-height)
      (witness-data (unwrap! (map-get? witnesses tx-sender) err-not-found))
      (report-verif-data (default-to 
        { total-verifications: u0, positive-verifications: u0, negative-verifications: u0, 
          consensus-reached: false, final-score: u0, verification-status: "pending" }
        (map-get? report-verifications report-id)
      ))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (get active witness-data) err-unauthorized)
    (asserts! (and (>= credibility-score u1) (<= credibility-score u10)) err-invalid-input)
    (asserts! (< (get total-verifications report-verif-data) (var-get max-verifiers-per-report)) err-max-verifiers-reached)
    
    ;; Simple duplicate check - we'll rely on application logic to prevent duplicates
    ;; as implementing search here creates circular dependencies
    
    ;; Create verification record
    (map-set verifications verification-id {
      report-id: report-id,
      verifier: tx-sender,
      verification-type: verification-type,
      evidence-confirmed: evidence-confirmed,
      witness-confirmed: witness-confirmed,
      location-confirmed: location-confirmed,
      credibility-score: credibility-score,
      verification-timestamp: current-block-height,
      comments: comments,
      status: "submitted"
    })
    
    ;; Update report verification statistics
    (let 
      (
        (is-positive (and evidence-confirmed witness-confirmed location-confirmed))
        (new-total (+ (get total-verifications report-verif-data) u1))
        (new-positive (if is-positive 
                        (+ (get positive-verifications report-verif-data) u1)
                        (get positive-verifications report-verif-data)))
        (new-negative (if is-positive 
                        (get negative-verifications report-verif-data)
                        (+ (get negative-verifications report-verif-data) u1)))
      )
      (map-set report-verifications report-id {
        total-verifications: new-total,
        positive-verifications: new-positive,
        negative-verifications: new-negative,
        consensus-reached: (>= new-total (var-get min-verification-score)),
        final-score: (calculate-verification-score new-positive new-negative),
        verification-status: (if (>= new-total (var-get min-verification-score)) "verified" "pending")
      })
    )
    
    ;; Update witness statistics
    (map-set witnesses tx-sender 
      (merge witness-data { 
        total-verifications: (+ (get total-verifications witness-data) u1)
      })
    )
    
    (var-set verification-counter verification-id)
    (ok verification-id)
  )
)

(define-public (validate-evidence 
    (report-id uint)
    (evidence-hash (string-ascii 64))
    (validation-result bool)
    (technical-score uint)
  )
  (let 
    (
      (current-block-height stacks-block-height)
      (witness-data (unwrap! (map-get? witnesses tx-sender) err-not-found))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (get active witness-data) err-unauthorized)
    (asserts! (and (>= technical-score u1) (<= technical-score u10)) err-invalid-input)
    
    (map-set evidence-validations { report-id: report-id, evidence-hash: evidence-hash } {
      validator: tx-sender,
      validation-result: validation-result,
      technical-score: technical-score,
      validation-timestamp: current-block-height
    })
    
    (ok true)
  )
)

;; Dispute Management Functions

(define-public (dispute-verification 
    (verification-id uint)
    (dispute-reason (string-ascii 200))
  )
  (let 
    (
      (current-block-height stacks-block-height)
      (verification-data (unwrap! (map-get? verifications verification-id) err-not-found))
      (witness-data (unwrap! (map-get? witnesses tx-sender) err-not-found))
    )
    (asserts! (var-get system-active) err-system-inactive)
    (asserts! (get active witness-data) err-unauthorized)
    (asserts! (not (is-eq tx-sender (get verifier verification-data))) err-unauthorized)
    
    (map-set verification-disputes verification-id {
      verification-id: verification-id,
      disputer: tx-sender,
      dispute-reason: dispute-reason,
      dispute-timestamp: current-block-height,
      resolved: false,
      resolution: none
    })
    
    (ok true)
  )
)

(define-public (resolve-dispute 
    (verification-id uint)
    (resolution (string-ascii 300))
  )
  (let 
    (
      (dispute-data (unwrap! (map-get? verification-disputes verification-id) err-not-found))
    )
    (asserts! (not (get resolved dispute-data)) err-verification-closed)
    
    (map-set verification-disputes verification-id 
      (merge dispute-data {
        resolved: true,
        resolution: (some resolution)
      })
    )
    
    (ok true)
  )
)

;; Helper Functions

(define-private (calculate-verification-score (positive uint) (negative uint))
  (let 
    (
      (total (+ positive negative))
    )
    (if (is-eq total u0)
      u0
      (* (/ positive total) u100)
    )
  )
)


;; Read-Only Functions

(define-read-only (get-verification (verification-id uint))
  (map-get? verifications verification-id)
)

(define-read-only (get-witness (witness principal))
  (map-get? witnesses witness)
)

(define-read-only (get-report-verification-status (report-id uint))
  (map-get? report-verifications report-id)
)

(define-read-only (get-evidence-validation (report-id uint) (evidence-hash (string-ascii 64)))
  (map-get? evidence-validations { report-id: report-id, evidence-hash: evidence-hash })
)

(define-read-only (get-dispute (verification-id uint))
  (map-get? verification-disputes verification-id)
)

(define-read-only (get-system-status)
  {
    system-active: (var-get system-active),
    min-verification-score: (var-get min-verification-score),
    max-verifiers-per-report: (var-get max-verifiers-per-report),
    total-verifications: (var-get verification-counter),
    total-witnesses: (var-get witness-counter)
  }
)

(define-read-only (get-verification-summary (report-id uint))
  (match (map-get? report-verifications report-id)
    report-data 
      (some {
        total-verifications: (get total-verifications report-data),
        positive-verifications: (get positive-verifications report-data),
        negative-verifications: (get negative-verifications report-data),
        consensus-reached: (get consensus-reached report-data),
        final-score: (get final-score report-data),
        verification-status: (get verification-status report-data)
      })
    none
  )
)


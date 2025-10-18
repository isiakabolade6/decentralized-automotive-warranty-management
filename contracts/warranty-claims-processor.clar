;; title: warranty-claims-processor
;; version: 1.0.0
;; summary: Core smart contract for automotive warranty claim processing and management
;; description: Handles warranty claim submissions, coverage verification, fraud detection,
;;             and claim settlement for automotive warranty management system

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CLAIM-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATUS (err u102))
(define-constant ERR-EXPIRED-WARRANTY (err u103))
(define-constant ERR-DUPLICATE-CLAIM (err u104))
(define-constant ERR-INSUFFICIENT-COVERAGE (err u105))
(define-constant ERR-INVALID-AMOUNT (err u106))
(define-constant ERR-FRAUD-DETECTED (err u107))
(define-constant ERR-INVALID-VEHICLE (err u108))
(define-constant ERR-UNAUTHORIZED-DEALER (err u109))

;; Status constants
(define-constant STATUS-SUBMITTED u0)
(define-constant STATUS-UNDER-REVIEW u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-SETTLED u4)
(define-constant STATUS-FRAUD-FLAG u5)

;; Coverage type constants
(define-constant COVERAGE-POWERTRAIN u0)
(define-constant COVERAGE-BUMPER-TO-BUMPER u1)
(define-constant COVERAGE-EXTENDED u2)
(define-constant COVERAGE-MAINTENANCE u3)

;; Contract owner
(define-data-var contract-owner principal tx-sender)
(define-data-var claim-counter uint u0)
(define-data-var fraud-threshold uint u3)
(define-data-var max-claim-amount uint u100000000) ;; 1000 STX in microSTX

;; Warranty claims data structure
(define-map warranty-claims uint {
    claim-id: uint,
    vehicle-vin: (string-ascii 17),
    claimant: principal,
    dealer: principal,
    claim-type: uint,
    coverage-type: uint,
    claim-amount: uint,
    description: (string-utf8 500),
    status: uint,
    submission-date: uint,
    review-date: (optional uint),
    settlement-date: (optional uint),
    fraud-score: uint,
    approved-amount: uint
})

;; Vehicle warranty information
(define-map vehicle-warranties (string-ascii 17) {
    vin: (string-ascii 17),
    owner: principal,
    manufacturer: principal,
    model-year: uint,
    warranty-start: uint,
    powertrain-end: uint,
    bumper-to-bumper-end: uint,
    extended-end: (optional uint),
    mileage-limit: uint,
    current-mileage: uint,
    is-active: bool
})

;; Authorized dealers
(define-map authorized-dealers principal {
    dealer-id: (string-ascii 20),
    name: (string-utf8 100),
    location: (string-utf8 200),
    authorized: bool,
    certification-level: uint
})

;; Claim history for fraud detection
(define-map claimant-history principal {
    total-claims: uint,
    approved-claims: uint,
    rejected-claims: uint,
    fraud-flags: uint,
    last-claim-date: uint,
    risk-score: uint
})

;; Coverage limits by type
(define-map coverage-limits uint {
    coverage-type: uint,
    max-amount: uint,
    deductible: uint,
    components-covered: (list 20 (string-ascii 50))
})

;; Administrative functions
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

(define-public (authorize-dealer (dealer principal) (dealer-id (string-ascii 20)) 
                                (name (string-utf8 100)) (location (string-utf8 200)) 
                                (cert-level uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (map-set authorized-dealers dealer {
            dealer-id: dealer-id,
            name: name,
            location: location,
            authorized: true,
            certification-level: cert-level
        })
        (ok true)
    )
)

(define-public (register-vehicle-warranty (vin (string-ascii 17)) (owner principal)
                                        (manufacturer principal) (model-year uint)
                                        (warranty-start uint) (powertrain-months uint)
                                        (bumper-months uint) (mileage-limit uint))
    (let (
        (powertrain-end (+ warranty-start (* powertrain-months u2628000))) ;; ~30 days in seconds
        (bumper-end (+ warranty-start (* bumper-months u2628000)))
    )
        (asserts! (or (is-eq tx-sender (var-get contract-owner)) 
                     (is-eq tx-sender manufacturer)) ERR-NOT-AUTHORIZED)
        (map-set vehicle-warranties vin {
            vin: vin,
            owner: owner,
            manufacturer: manufacturer,
            model-year: model-year,
            warranty-start: warranty-start,
            powertrain-end: powertrain-end,
            bumper-to-bumper-end: bumper-end,
            extended-end: none,
            mileage-limit: mileage-limit,
            current-mileage: u0,
            is-active: true
        })
        (ok true)
    )
)

(define-public (set-coverage-limits (coverage-type uint) (max-amount uint) 
                                  (deductible uint) (components (list 20 (string-ascii 50))))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (map-set coverage-limits coverage-type {
            coverage-type: coverage-type,
            max-amount: max-amount,
            deductible: deductible,
            components-covered: components
        })
        (ok true)
    )
)

;; Core claim processing functions
(define-public (submit-warranty-claim (vehicle-vin (string-ascii 17)) 
                                    (claim-type uint) (coverage-type uint)
                                    (claim-amount uint) (description (string-utf8 500))
                                    (current-mileage uint))
    (let (
        (claim-id (+ (var-get claim-counter) u1))
        (warranty-info (unwrap! (map-get? vehicle-warranties vehicle-vin) ERR-INVALID-VEHICLE))
        (dealer-info (map-get? authorized-dealers tx-sender))
        (claimant-info (default-to 
            { total-claims: u0, approved-claims: u0, rejected-claims: u0, 
              fraud-flags: u0, last-claim-date: u0, risk-score: u0 }
            (map-get? claimant-history (get owner warranty-info))))
    )
        ;; Validate dealer authorization
        (asserts! (and (is-some dealer-info) 
                      (get authorized (unwrap-panic dealer-info))) ERR-UNAUTHORIZED-DEALER)
        
        ;; Basic validations
        (asserts! (> claim-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= claim-amount (var-get max-claim-amount)) ERR-INVALID-AMOUNT)
        (asserts! (get is-active warranty-info) ERR-EXPIRED-WARRANTY)
        
        ;; Update vehicle mileage
        (map-set vehicle-warranties vehicle-vin 
            (merge warranty-info { current-mileage: current-mileage }))
        
        ;; Calculate fraud score
        (let ((fraud-score (calculate-fraud-score claimant-info claim-amount coverage-type)))
            ;; Create claim record
            (map-set warranty-claims claim-id {
                claim-id: claim-id,
                vehicle-vin: vehicle-vin,
                claimant: (get owner warranty-info),
                dealer: tx-sender,
                claim-type: claim-type,
                coverage-type: coverage-type,
                claim-amount: claim-amount,
                description: description,
                status: (if (>= fraud-score (var-get fraud-threshold)) 
                           STATUS-FRAUD-FLAG STATUS-SUBMITTED),
                submission-date: stacks-block-height,
                review-date: none,
                settlement-date: none,
                fraud-score: fraud-score,
                approved-amount: u0
            })
            
            ;; Update claim counter and claimant history
            (var-set claim-counter claim-id)
            (update-claimant-history (get owner warranty-info) claimant-info)
            (ok claim-id)
        )
    )
)

(define-public (review-claim (claim-id uint) (decision uint) (approved-amount uint))
    (let (
        (claim-info (unwrap! (map-get? warranty-claims claim-id) ERR-CLAIM-NOT-FOUND))
        (warranty-info (unwrap! (map-get? vehicle-warranties (get vehicle-vin claim-info)) ERR-INVALID-VEHICLE))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status claim-info) STATUS-SUBMITTED) ERR-INVALID-STATUS)
        
        ;; Validate coverage and amount
        (asserts! (is-coverage-valid (get vehicle-vin claim-info) (get coverage-type claim-info)) 
                 ERR-EXPIRED-WARRANTY)
        
        (if (is-eq decision STATUS-APPROVED)
            (begin
                (asserts! (<= approved-amount (get claim-amount claim-info)) ERR-INVALID-AMOUNT)
                (map-set warranty-claims claim-id 
                    (merge claim-info {
                        status: STATUS-APPROVED,
                        review-date: (some stacks-block-height),
                        approved-amount: approved-amount
                    }))
            )
            (map-set warranty-claims claim-id 
                (merge claim-info {
                    status: STATUS-REJECTED,
                    review-date: (some stacks-block-height)
                }))
        )
        (ok true)
    )
)

(define-public (settle-claim (claim-id uint))
    (let (
        (claim-info (unwrap! (map-get? warranty-claims claim-id) ERR-CLAIM-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status claim-info) STATUS-APPROVED) ERR-INVALID-STATUS)
        
        (map-set warranty-claims claim-id 
            (merge claim-info {
                status: STATUS-SETTLED,
                settlement-date: (some stacks-block-height)
            }))
        (ok (get approved-amount claim-info))
    )
)

;; Read-only functions
(define-read-only (get-claim-details (claim-id uint))
    (map-get? warranty-claims claim-id)
)

(define-read-only (get-vehicle-warranty (vin (string-ascii 17)))
    (map-get? vehicle-warranties vin)
)

(define-read-only (get-claimant-history (claimant principal))
    (map-get? claimant-history claimant)
)

(define-read-only (is-dealer-authorized (dealer principal))
    (match (map-get? authorized-dealers dealer)
        dealer-info (get authorized dealer-info)
        false
    )
)

(define-read-only (get-coverage-info (coverage-type uint))
    (map-get? coverage-limits coverage-type)
)

(define-read-only (is-coverage-valid (vin (string-ascii 17)) (coverage-type uint))
    (match (map-get? vehicle-warranties vin)
        warranty-info
        (let (
            (current-block stacks-block-height)
            (mileage-valid (<= (get current-mileage warranty-info) (get mileage-limit warranty-info)))
        )
            (and (get is-active warranty-info)
                 mileage-valid
                 (if (is-eq coverage-type COVERAGE-POWERTRAIN)
                     (<= current-block (get powertrain-end warranty-info))
                     (if (is-eq coverage-type COVERAGE-BUMPER-TO-BUMPER)
                         (<= current-block (get bumper-to-bumper-end warranty-info))
                         (if (is-eq coverage-type COVERAGE-EXTENDED)
                             (match (get extended-end warranty-info)
                                 extended-end (<= current-block extended-end)
                                 false)
                             true)))) ;; maintenance coverage
        )
        false
    )
)

;; Private functions for fraud detection and scoring
(define-private (calculate-fraud-score (history-data { total-claims: uint, approved-claims: uint, 
                                                       rejected-claims: uint, fraud-flags: uint, 
                                                       last-claim-date: uint, risk-score: uint })
                                     (claim-amount uint) (coverage-type uint))
    (let (
        (frequency-score (if (< (- stacks-block-height (get last-claim-date history-data)) u1440) u2 u0)) ;; ~1 day
        (amount-score (if (> claim-amount u50000000) u2 u0)) ;; 500 STX threshold
        (history-score (if (> (get fraud-flags history-data) u0) u3 u0))
        (ratio-score (if (> (get total-claims history-data) u0)
                        (if (< (/ (get approved-claims history-data) (get total-claims history-data)) u50) u1 u0)
                        u0))
    )
        (+ frequency-score amount-score history-score ratio-score)
    )
)

(define-private (update-claimant-history (claimant principal) 
                                       (current-history { total-claims: uint, approved-claims: uint,
                                                         rejected-claims: uint, fraud-flags: uint,
                                                         last-claim-date: uint, risk-score: uint }))
    (map-set claimant-history claimant {
        total-claims: (+ (get total-claims current-history) u1),
        approved-claims: (get approved-claims current-history),
        rejected-claims: (get rejected-claims current-history),
        fraud-flags: (get fraud-flags current-history),
        last-claim-date: stacks-block-height,
        risk-score: (+ (get risk-score current-history) u1)
    })
)

;; Emergency functions
(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        ;; Implementation would set a paused state
        (ok true)
    )
)

(define-public (emergency-claim-override (claim-id uint) (new-status uint))
    (let (
        (claim-info (unwrap! (map-get? warranty-claims claim-id) ERR-CLAIM-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (map-set warranty-claims claim-id (merge claim-info { status: new-status }))
        (ok true)
    )
)


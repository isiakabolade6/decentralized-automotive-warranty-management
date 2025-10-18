;; title: vehicle-registration-manager
;; version: 1.0.0
;; summary: Smart contract for vehicle registration and warranty activation management
;; description: Handles vehicle registration, warranty activation, transfer of ownership,
;;             and maintenance of vehicle lifecycle data for warranty management

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-VEHICLE-EXISTS (err u201))
(define-constant ERR-VEHICLE-NOT-FOUND (err u202))
(define-constant ERR-INVALID-VIN (err u203))
(define-constant ERR-INVALID-MANUFACTURER (err u204))
(define-constant ERR-WARRANTY-EXPIRED (err u205))
(define-constant ERR-INVALID-TRANSFER (err u206))
(define-constant ERR-MAINTENANCE-OVERDUE (err u207))
(define-constant ERR-INVALID-RECALL (err u208))
(define-constant ERR-DUPLICATE-SERVICE (err u209))

;; Vehicle status constants
(define-constant STATUS-ACTIVE u0)
(define-constant STATUS-TRANSFERRED u1)
(define-constant STATUS-WARRANTY-EXPIRED u2)
(define-constant STATUS-RECALLED u3)
(define-constant STATUS-TOTAL-LOSS u4)

;; Service type constants
(define-constant SERVICE-ROUTINE-MAINTENANCE u0)
(define-constant SERVICE-WARRANTY-REPAIR u1)
(define-constant SERVICE-RECALL-SERVICE u2)
(define-constant SERVICE-ACCIDENT-REPAIR u3)

;; Contract variables
(define-data-var contract-owner principal tx-sender)
(define-data-var vehicle-counter uint u0)
(define-data-var service-record-counter uint u0)

;; Authorized manufacturers
(define-map authorized-manufacturers principal {
    manufacturer-id: (string-ascii 20),
    name: (string-utf8 100),
    country: (string-ascii 3),
    authorized: bool,
    warranty-programs: (list 10 (string-ascii 50))
})

;; Vehicle registry with comprehensive data
(define-map vehicle-registry (string-ascii 17) {
    vin: (string-ascii 17),
    make: (string-utf8 50),
    model: (string-utf8 50),
    year: uint,
    engine-type: (string-ascii 20),
    transmission-type: (string-ascii 20),
    fuel-type: (string-ascii 15),
    color: (string-utf8 30),
    initial-owner: principal,
    current-owner: principal,
    manufacturer: principal,
    dealer: principal,
    registration-date: uint,
    warranty-start-date: uint,
    warranty-end-date: uint,
    extended-warranty-end: (optional uint),
    initial-mileage: uint,
    current-mileage: uint,
    status: uint,
    last-service-date: uint,
    next-service-due: uint,
    recall-status: (list 10 (string-ascii 50)),
    lien-holder: (optional principal)
})

;; Vehicle ownership transfer history
(define-map ownership-transfers uint {
    transfer-id: uint,
    vin: (string-ascii 17),
    previous-owner: principal,
    new-owner: principal,
    transfer-date: uint,
    mileage-at-transfer: uint,
    transfer-reason: (string-utf8 200),
    lien-holder: (optional principal),
    warranty-transferred: bool
})

;; Service records for each vehicle
(define-map service-records uint {
    service-id: uint,
    vin: (string-ascii 17),
    service-type: uint,
    service-date: uint,
    mileage-at-service: uint,
    service-provider: principal,
    description: (string-utf8 500),
    parts-replaced: (list 20 (string-ascii 100)),
    labor-hours: uint,
    total-cost: uint,
    warranty-covered: bool,
    next-service-recommendation: uint
})

;; Recall information
(define-map vehicle-recalls (string-ascii 50) {
    recall-id: (string-ascii 50),
    manufacturer: principal,
    affected-models: (list 50 (string-utf8 50)),
    affected-years: (list 10 uint),
    recall-date: uint,
    severity-level: uint,
    description: (string-utf8 1000),
    repair-deadline: uint,
    parts-availability: bool
})

;; Vehicle recall status tracking
(define-map recall-compliance (string-ascii 17) {
    vin: (string-ascii 17),
    pending-recalls: (list 10 (string-ascii 50)),
    completed-recalls: (list 10 (string-ascii 50)),
    recall-notifications-sent: uint,
    compliance-status: uint
})

;; Administrative functions
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

(define-public (authorize-manufacturer (manufacturer principal) 
                                     (manufacturer-id (string-ascii 20))
                                     (name (string-utf8 100))
                                     (country (string-ascii 3))
                                     (warranty-programs (list 10 (string-ascii 50))))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (map-set authorized-manufacturers manufacturer {
            manufacturer-id: manufacturer-id,
            name: name,
            country: country,
            authorized: true,
            warranty-programs: warranty-programs
        })
        (ok true)
    )
)

;; Vehicle registration functions
(define-public (register-new-vehicle (vin (string-ascii 17)) 
                                   (make (string-utf8 50)) (model (string-utf8 50))
                                   (year uint) (engine-type (string-ascii 20))
                                   (transmission (string-ascii 20)) (fuel-type (string-ascii 15))
                                   (color (string-utf8 30)) (owner principal)
                                   (dealer principal) (initial-mileage uint)
                                   (warranty-months uint))
    (let (
        (manufacturer (default-to tx-sender (some tx-sender)))
        (warranty-end (+ stacks-block-height (* warranty-months u4320))) ;; ~30 days per month
        (next-service (+ stacks-block-height u12960)) ;; ~3 months
    )
        ;; Validate manufacturer authorization
        (asserts! (is-manufacturer-authorized tx-sender) ERR-INVALID-MANUFACTURER)
        
        ;; Check VIN doesn't already exist
        (asserts! (is-none (map-get? vehicle-registry vin)) ERR-VEHICLE-EXISTS)
        
        ;; Validate VIN format (basic check for 17 characters)
        (asserts! (is-eq (len vin) u17) ERR-INVALID-VIN)
        
        ;; Register the vehicle
        (map-set vehicle-registry vin {
            vin: vin,
            make: make,
            model: model,
            year: year,
            engine-type: engine-type,
            transmission-type: transmission,
            fuel-type: fuel-type,
            color: color,
            initial-owner: owner,
            current-owner: owner,
            manufacturer: tx-sender,
            dealer: dealer,
            registration-date: stacks-block-height,
            warranty-start-date: stacks-block-height,
            warranty-end-date: warranty-end,
            extended-warranty-end: none,
            initial-mileage: initial-mileage,
            current-mileage: initial-mileage,
            status: STATUS-ACTIVE,
            last-service-date: u0,
            next-service-due: next-service,
            recall-status: (list),
            lien-holder: none
        })
        
        ;; Update counter
        (var-set vehicle-counter (+ (var-get vehicle-counter) u1))
        (ok true)
    )
)

(define-public (transfer-vehicle-ownership (vin (string-ascii 17)) 
                                         (new-owner principal)
                                         (current-mileage uint)
                                         (transfer-reason (string-utf8 200))
                                         (lien-holder (optional principal))
                                         (transfer-warranty bool))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
        (transfer-id (+ (var-get vehicle-counter) u1))
    )
        ;; Only current owner or authorized dealer can transfer
        (asserts! (or (is-eq tx-sender (get current-owner vehicle-info))
                     (is-eq tx-sender (get dealer vehicle-info))) ERR-NOT-AUTHORIZED)
        
        ;; Update vehicle registry
        (map-set vehicle-registry vin 
            (merge vehicle-info {
                current-owner: new-owner,
                current-mileage: current-mileage,
                status: STATUS-TRANSFERRED,
                lien-holder: lien-holder
            }))
        
        ;; Record transfer history
        (map-set ownership-transfers transfer-id {
            transfer-id: transfer-id,
            vin: vin,
            previous-owner: (get current-owner vehicle-info),
            new-owner: new-owner,
            transfer-date: stacks-block-height,
            mileage-at-transfer: current-mileage,
            transfer-reason: transfer-reason,
            lien-holder: lien-holder,
            warranty-transferred: transfer-warranty
        })
        
        ;; If warranty not transferred, mark as expired
        (if (not transfer-warranty)
            (map-set vehicle-registry vin 
                (merge (unwrap-panic (map-get? vehicle-registry vin)) {
                    warranty-end-date: stacks-block-height,
                    status: STATUS-WARRANTY-EXPIRED
                }))
            (ok true))
        
        (var-set vehicle-counter transfer-id)
        (ok transfer-id)
    )
)

(define-public (update-vehicle-mileage (vin (string-ascii 17)) (new-mileage uint))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
    )
        ;; Only owner, dealer, or authorized service provider
        (asserts! (or (is-eq tx-sender (get current-owner vehicle-info))
                     (is-eq tx-sender (get dealer vehicle-info))) ERR-NOT-AUTHORIZED)
        
        ;; Mileage should not decrease (odometer fraud protection)
        (asserts! (>= new-mileage (get current-mileage vehicle-info)) ERR-INVALID-TRANSFER)
        
        (map-set vehicle-registry vin 
            (merge vehicle-info { current-mileage: new-mileage }))
        (ok true)
    )
)

;; Service record management
(define-public (record-vehicle-service (vin (string-ascii 17))
                                     (service-type uint) (mileage uint)
                                     (description (string-utf8 500))
                                     (parts-replaced (list 20 (string-ascii 100)))
                                     (labor-hours uint) (total-cost uint)
                                     (warranty-covered bool)
                                     (next-service-miles uint))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
        (service-id (+ (var-get service-record-counter) u1))
        (next-service-date (+ stacks-block-height next-service-miles))
    )
        ;; Only authorized dealers or service providers
        (asserts! (or (is-eq tx-sender (get dealer vehicle-info))
                     (is-manufacturer-authorized tx-sender)) ERR-NOT-AUTHORIZED)
        
        ;; Record service
        (map-set service-records service-id {
            service-id: service-id,
            vin: vin,
            service-type: service-type,
            service-date: stacks-block-height,
            mileage-at-service: mileage,
            service-provider: tx-sender,
            description: description,
            parts-replaced: parts-replaced,
            labor-hours: labor-hours,
            total-cost: total-cost,
            warranty-covered: warranty-covered,
            next-service-recommendation: next-service-date
        })
        
        ;; Update vehicle service information
        (map-set vehicle-registry vin 
            (merge vehicle-info {
                last-service-date: stacks-block-height,
                next-service-due: next-service-date,
                current-mileage: mileage
            }))
        
        (var-set service-record-counter service-id)
        (ok service-id)
    )
)

;; Recall management
(define-public (issue-vehicle-recall (recall-id (string-ascii 50))
                                   (affected-models (list 50 (string-utf8 50)))
                                   (affected-years (list 10 uint))
                                   (severity uint) (description (string-utf8 1000))
                                   (repair-deadline-days uint))
    (let (
        (deadline (+ stacks-block-height (* repair-deadline-days u144))) ;; ~1 day = 144 blocks
    )
        (asserts! (is-manufacturer-authorized tx-sender) ERR-INVALID-MANUFACTURER)
        
        (map-set vehicle-recalls recall-id {
            recall-id: recall-id,
            manufacturer: tx-sender,
            affected-models: affected-models,
            affected-years: affected-years,
            recall-date: stacks-block-height,
            severity-level: severity,
            description: description,
            repair-deadline: deadline,
            parts-availability: true
        })
        (ok true)
    )
)

(define-public (complete-recall-service (vin (string-ascii 17)) (recall-id (string-ascii 50)))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
        (recall-info (unwrap! (map-get? vehicle-recalls recall-id) ERR-INVALID-RECALL))
        (compliance-info (default-to 
            { vin: vin, pending-recalls: (list), completed-recalls: (list),
              recall-notifications-sent: u0, compliance-status: u0 }
            (map-get? recall-compliance vin)))
    )
        ;; Only authorized service providers
        (asserts! (is-eq tx-sender (get manufacturer recall-info)) ERR-NOT-AUTHORIZED)
        
        ;; Update recall compliance
        (map-set recall-compliance vin 
            (merge compliance-info {
                completed-recalls: (unwrap-panic (as-max-len? 
                    (append (get completed-recalls compliance-info) recall-id) u10)),
                compliance-status: u1
            }))
        
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-vehicle-info (vin (string-ascii 17)))
    (map-get? vehicle-registry vin)
)

(define-read-only (get-service-record (service-id uint))
    (map-get? service-records service-id)
)

(define-read-only (get-ownership-history (transfer-id uint))
    (map-get? ownership-transfers transfer-id)
)

(define-read-only (get-recall-info (recall-id (string-ascii 50)))
    (map-get? vehicle-recalls recall-id)
)

(define-read-only (get-vehicle-recall-status (vin (string-ascii 17)))
    (map-get? recall-compliance vin)
)

(define-read-only (is-manufacturer-authorized (manufacturer principal))
    (match (map-get? authorized-manufacturers manufacturer)
        manufacturer-info (get authorized manufacturer-info)
        false
    )
)

(define-read-only (is-warranty-active (vin (string-ascii 17)))
    (match (map-get? vehicle-registry vin)
        vehicle-info 
        (and (< stacks-block-height (get warranty-end-date vehicle-info))
             (is-eq (get status vehicle-info) STATUS-ACTIVE))
        false
    )
)

(define-read-only (get-vehicle-service-history (vin (string-ascii 17)))
    (let (
        (vehicle-info (map-get? vehicle-registry vin))
    )
        (if (is-some vehicle-info)
            (some {
                last-service: (get last-service-date (unwrap-panic vehicle-info)),
                next-due: (get next-service-due (unwrap-panic vehicle-info)),
                current-mileage: (get current-mileage (unwrap-panic vehicle-info))
            })
            none
        )
    )
)

;; Utility functions
(define-read-only (calculate-warranty-remaining (vin (string-ascii 17)))
    (match (map-get? vehicle-registry vin)
        vehicle-info
        (if (> (get warranty-end-date vehicle-info) stacks-block-height)
            (some (- (get warranty-end-date vehicle-info) stacks-block-height))
            (some u0))
        none
    )
)

(define-read-only (is-service-overdue (vin (string-ascii 17)))
    (match (map-get? vehicle-registry vin)
        vehicle-info
        (> stacks-block-height (get next-service-due vehicle-info))
        false
    )
)

;; Emergency functions
(define-public (emergency-vehicle-status-update (vin (string-ascii 17)) (new-status uint))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
        (map-set vehicle-registry vin (merge vehicle-info { status: new-status }))
        (ok true)
    )
)

(define-public (extend-vehicle-warranty (vin (string-ascii 17)) (additional-months uint))
    (let (
        (vehicle-info (unwrap! (map-get? vehicle-registry vin) ERR-VEHICLE-NOT-FOUND))
        (extension-blocks (* additional-months u4320)) ;; ~30 days per month
        (new-end-date (+ (get warranty-end-date vehicle-info) extension-blocks))
    )
        (asserts! (or (is-eq tx-sender (var-get contract-owner))
                     (is-eq tx-sender (get manufacturer vehicle-info))) ERR-NOT-AUTHORIZED)
        
        (map-set vehicle-registry vin 
            (merge vehicle-info { 
                extended-warranty-end: (some new-end-date),
                warranty-end-date: new-end-date
            }))
        (ok new-end-date)
    )
)
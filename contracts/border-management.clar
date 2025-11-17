;; BorderDAO - Blockchain Smart Border Management System
;; A comprehensive smart contract for optimizing customs operations through sensor integration

;; =================================================
;; CONSTANTS
;; =================================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u1001))
(define-constant ERR-CARGO-NOT-FOUND (err u1002))
(define-constant ERR-INVALID-STATUS (err u1003))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u1004))
(define-constant ERR-ALREADY-PROCESSED (err u1005))
(define-constant ERR-SENSOR-DATA-INVALID (err u1006))
(define-constant ERR-EMERGENCY-HALT-ACTIVE (err u1007))
(define-constant ERR-INVALID-RISK-SCORE (err u1008))
(define-constant ERR-CUSTOMS-NOT-CLEARED (err u1009))
(define-constant ERR-INVALID-CARGO-TYPE (err u1010))

;; Cargo status constants
(define-constant STATUS-REGISTERED u1)
(define-constant STATUS-IN-TRANSIT u2)
(define-constant STATUS-CUSTOMS-PENDING u3)
(define-constant STATUS-CUSTOMS-CLEARED u4)
(define-constant STATUS-DELIVERED u5)
(define-constant STATUS-DELAYED u6)
(define-constant STATUS-SEIZED u7)

;; Risk assessment levels
(define-constant RISK-LOW u1)
(define-constant RISK-MEDIUM u2)
(define-constant RISK-HIGH u3)
(define-constant RISK-CRITICAL u4)

;; =================================================
;; DATA STRUCTURES
;; =================================================

;; Cargo information structure
(define-map cargo-registry
  { cargo-id: uint }
  {
    owner: principal,
    origin: (string-ascii 50),
    destination: (string-ascii 50),
    cargo-type: (string-ascii 30),
    declared-value: uint,
    weight: uint,
    status: uint,
    risk-score: uint,
    customs-fee: uint,
    registration-time: uint,
    clearance-time: (optional uint),
    border-official: (optional principal)
  }
)

;; Sensor data structure for real-time monitoring
(define-map sensor-data
  { cargo-id: uint, sensor-id: (string-ascii 20) }
  {
    temperature: int,
    humidity: uint,
    pressure: uint,
    location-lat: int,
    location-lng: int,
    timestamp: uint,
    security-status: bool,
    data-validator: principal
  }
)

;; Border crossing records
(define-map border-crossings
  { crossing-id: uint }
  {
    cargo-id: uint,
    border-point: (string-ascii 50),
    crossing-time: uint,
    processing-official: principal,
    customs-cleared: bool,
    fees-paid: uint,
    notes: (optional (string-ascii 200))
  }
)

;; Authorized border officials
(define-map border-officials
  { official: principal }
  {
    name: (string-ascii 50),
    border-point: (string-ascii 50),
    clearance-level: uint,
    active: bool,
    added-by: principal,
    added-time: uint
  }
)

;; Fee structure for different cargo types
(define-map fee-structure
  { cargo-type: (string-ascii 30) }
  {
    base-fee: uint,
    value-percentage: uint,
    weight-multiplier: uint,
    risk-multiplier: uint
  }
)

;; Risk assessment parameters
(define-map risk-parameters
  { parameter-name: (string-ascii 20) }
  { value: uint }
)

;; =================================================
;; DATA VARIABLES
;; =================================================

(define-data-var cargo-counter uint u0)
(define-data-var crossing-counter uint u0)
(define-data-var emergency-halt bool false)
(define-data-var contract-version (string-ascii 10) "1.0.0")
(define-data-var total-fees-collected uint u0)

;; =================================================
;; PRIVATE FUNCTIONS
;; =================================================

;; Calculate risk score based on multiple factors
(define-private (calculate-risk-score (cargo-type (string-ascii 30)) (declared-value uint) (origin (string-ascii 50)))
  (let (
    (base-risk (default-to u1 (get value (map-get? risk-parameters { parameter-name: "base-risk" }))))
    (value-risk (if (> declared-value u10000000) u2 u1))
    (type-risk (if (or (is-eq cargo-type "electronics") (is-eq cargo-type "pharmaceuticals")) u2 u1))
  )
  (+ base-risk value-risk type-risk)
  )
)

;; Calculate customs fees based on cargo details
(define-private (calculate-customs-fee (cargo-type (string-ascii 30)) (declared-value uint) (weight uint) (risk-score uint))
  (let (
    (fee-data (default-to 
      { base-fee: u1000, value-percentage: u5, weight-multiplier: u10, risk-multiplier: u100 }
      (map-get? fee-structure { cargo-type: cargo-type })
    ))
    (base-fee (get base-fee fee-data))
    (value-fee (/ (* declared-value (get value-percentage fee-data)) u100))
    (weight-fee (* weight (get weight-multiplier fee-data)))
    (risk-fee (* risk-score (get risk-multiplier fee-data)))
  )
  (+ base-fee value-fee weight-fee risk-fee)
  )
)

;; Validate sensor data integrity
(define-private (validate-sensor-data (temperature int) (humidity uint) (pressure uint))
  (and 
    (and (>= temperature -40) (<= temperature 80))  ;; Temperature range check
    (and (>= humidity u0) (<= humidity u100))       ;; Humidity percentage check
    (and (>= pressure u800) (<= pressure u1200))    ;; Pressure range check
  )
)

;; Check if caller is authorized border official
(define-private (is-authorized-official (caller principal))
  (match (map-get? border-officials { official: caller })
    official-data (get active official-data)
    false
  )
)

;; =================================================
;; PUBLIC FUNCTIONS
;; =================================================

;; Register new cargo shipment
(define-public (register-cargo 
  (origin (string-ascii 50))
  (destination (string-ascii 50))
  (cargo-type (string-ascii 30))
  (declared-value uint)
  (weight uint)
  )
  (let (
    (cargo-id (+ (var-get cargo-counter) u1))
    (risk-score (calculate-risk-score cargo-type declared-value origin))
    (customs-fee (calculate-customs-fee cargo-type declared-value weight risk-score))
  )
    (asserts! (not (var-get emergency-halt)) ERR-EMERGENCY-HALT-ACTIVE)
    (asserts! (> weight u0) ERR-INVALID-CARGO-TYPE)
    
    (map-set cargo-registry
      { cargo-id: cargo-id }
      {
        owner: tx-sender,
        origin: origin,
        destination: destination,
        cargo-type: cargo-type,
        declared-value: declared-value,
        weight: weight,
        status: STATUS-REGISTERED,
        risk-score: risk-score,
        customs-fee: customs-fee,
        registration-time: stacks-block-height,
        clearance-time: none,
        border-official: none
      }
    )
    
    (var-set cargo-counter cargo-id)
    (ok cargo-id)
  )
)

;; Update cargo status
(define-public (update-cargo-status (cargo-id uint) (new-status uint))
  (let ((cargo-data (unwrap! (map-get? cargo-registry { cargo-id: cargo-id }) ERR-CARGO-NOT-FOUND)))
    (asserts! (or (is-eq tx-sender (get owner cargo-data)) (is-authorized-official tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-status u1) (<= new-status u7)) ERR-INVALID-STATUS)
    
    (map-set cargo-registry
      { cargo-id: cargo-id }
      (merge cargo-data { status: new-status })
    )
    (ok true)
  )
)

;; Record sensor data for cargo monitoring
(define-public (update-sensor-data
  (cargo-id uint)
  (sensor-id (string-ascii 20))
  (temperature int)
  (humidity uint)
  (pressure uint)
  (location-lat int)
  (location-lng int)
  (security-status bool)
  )
  (let ((cargo-data (unwrap! (map-get? cargo-registry { cargo-id: cargo-id }) ERR-CARGO-NOT-FOUND)))
    (asserts! (validate-sensor-data temperature humidity pressure) ERR-SENSOR-DATA-INVALID)
    
    (map-set sensor-data
      { cargo-id: cargo-id, sensor-id: sensor-id }
      {
        temperature: temperature,
        humidity: humidity,
        pressure: pressure,
        location-lat: location-lat,
        location-lng: location-lng,
        timestamp: stacks-block-height,
        security-status: security-status,
        data-validator: tx-sender
      }
    )
    (ok true)
  )
)

;; Process customs clearance
(define-public (process-customs (cargo-id uint) (payment uint))
  (let (
    (cargo-data (unwrap! (map-get? cargo-registry { cargo-id: cargo-id }) ERR-CARGO-NOT-FOUND))
    (required-fee (get customs-fee cargo-data))
  )
    (asserts! (is-authorized-official tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status cargo-data) STATUS-CUSTOMS-PENDING) ERR-INVALID-STATUS)
    (asserts! (>= payment required-fee) ERR-INSUFFICIENT-PAYMENT)
    
    ;; Update cargo status to cleared
    (map-set cargo-registry
      { cargo-id: cargo-id }
      (merge cargo-data 
        { 
          status: STATUS-CUSTOMS-CLEARED,
          clearance-time: (some stacks-block-height),
          border-official: (some tx-sender)
        }
      )
    )
    
    ;; Update total fees collected
    (var-set total-fees-collected (+ (var-get total-fees-collected) required-fee))
    (ok true)
  )
)

;; Complete border crossing
(define-public (complete-crossing
  (cargo-id uint)
  (border-point (string-ascii 50))
  (notes (optional (string-ascii 200)))
  )
  (let (
    (cargo-data (unwrap! (map-get? cargo-registry { cargo-id: cargo-id }) ERR-CARGO-NOT-FOUND))
    (crossing-id (+ (var-get crossing-counter) u1))
  )
    (asserts! (is-authorized-official tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status cargo-data) STATUS-CUSTOMS-CLEARED) ERR-CUSTOMS-NOT-CLEARED)
    
    (map-set border-crossings
      { crossing-id: crossing-id }
      {
        cargo-id: cargo-id,
        border-point: border-point,
        crossing-time: stacks-block-height,
        processing-official: tx-sender,
        customs-cleared: true,
        fees-paid: (get customs-fee cargo-data),
        notes: notes
      }
    )
    
    ;; Update cargo status to delivered
    (map-set cargo-registry
      { cargo-id: cargo-id }
      (merge cargo-data { status: STATUS-DELIVERED })
    )
    
    (var-set crossing-counter crossing-id)
    (ok crossing-id)
  )
)

;; Add authorized border official
(define-public (add-border-official
  (official principal)
  (name (string-ascii 50))
  (border-point (string-ascii 50))
  (clearance-level uint)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set border-officials
      { official: official }
      {
        name: name,
        border-point: border-point,
        clearance-level: clearance-level,
        active: true,
        added-by: tx-sender,
        added-time: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Set fee structure for cargo types
(define-public (set-fee-structure
  (cargo-type (string-ascii 30))
  (base-fee uint)
  (value-percentage uint)
  (weight-multiplier uint)
  (risk-multiplier uint)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    
    (map-set fee-structure
      { cargo-type: cargo-type }
      {
        base-fee: base-fee,
        value-percentage: value-percentage,
        weight-multiplier: weight-multiplier,
        risk-multiplier: risk-multiplier
      }
    )
    (ok true)
  )
)

;; Emergency halt functionality
(define-public (set-emergency-halt (halt bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set emergency-halt halt)
    (ok halt)
  )
)

;; =================================================
;; READ-ONLY FUNCTIONS
;; =================================================

;; Get cargo information
(define-read-only (get-cargo-info (cargo-id uint))
  (map-get? cargo-registry { cargo-id: cargo-id })
)

;; Get sensor data for specific cargo and sensor
(define-read-only (get-sensor-data (cargo-id uint) (sensor-id (string-ascii 20)))
  (map-get? sensor-data { cargo-id: cargo-id, sensor-id: sensor-id })
)

;; Get border crossing information
(define-read-only (get-crossing-info (crossing-id uint))
  (map-get? border-crossings { crossing-id: crossing-id })
)

;; Get border official information
(define-read-only (get-official-info (official principal))
  (map-get? border-officials { official: official })
)

;; Get fee structure for cargo type
(define-read-only (get-fee-structure (cargo-type (string-ascii 30)))
  (map-get? fee-structure { cargo-type: cargo-type })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-cargo: (var-get cargo-counter),
    total-crossings: (var-get crossing-counter),
    total-fees-collected: (var-get total-fees-collected),
    emergency-halt: (var-get emergency-halt),
    contract-version: (var-get contract-version)
  }
)

;; Calculate estimated customs fee (read-only)
(define-read-only (estimate-customs-fee (cargo-type (string-ascii 30)) (declared-value uint) (weight uint) (origin (string-ascii 50)))
  (let (
    (risk-score (calculate-risk-score cargo-type declared-value origin))
    (customs-fee (calculate-customs-fee cargo-type declared-value weight risk-score))
  )
    {
      estimated-fee: customs-fee,
      risk-score: risk-score
    }
  )
)

;; title: border-management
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


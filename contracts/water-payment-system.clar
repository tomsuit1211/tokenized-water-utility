;; Tokenized Public Water Utility Payments System
;; A smart contract for managing pay-as-you-use water metering and payment

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_METER_NOT_FOUND (err u101))
(define-constant ERR_METER_ALREADY_EXISTS (err u102))
(define-constant ERR_INSUFFICIENT_CREDITS (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_METER_INACTIVE (err u105))
(define-constant ERR_INVALID_RATE (err u106))
(define-constant ERR_INVALID_METER_ID (err u107))
(define-constant ERR_TRANSFER_FAILED (err u108))
(define-constant ERR_ALREADY_OPERATOR (err u109))
(define-constant ERR_NOT_OPERATOR (err u110))
(define-constant ERR_NO_CONSUMPTION_HISTORY (err u111))
(define-constant ERR_INVALID_LIMIT (err u112))

;; Data Variables
(define-data-var water-rate-per-liter uint u10) ;; Cost per liter in micro-tokens
(define-data-var total-meters-registered uint u0)
(define-data-var total-water-consumed uint u0)
(define-data-var total-credits-purchased uint u0)
(define-data-var emergency-shutdown bool false)

;; Data Maps

;; Store water meter information
(define-map water-meters
  { meter-id: (string-ascii 64) }
  {
    owner: principal,
    credit-balance: uint,
    total-consumption: uint,
    is-active: bool,
    installation-block: uint,
    last-reading-block: uint,
    property-address: (string-ascii 256),
    meter-type: (string-ascii 32)
  }
)

;; Store consumption history records
(define-map consumption-records
  { meter-id: (string-ascii 64), record-id: uint }
  {
    liters-consumed: uint,
    credits-deducted: uint,
    timestamp-block: uint,
    recorded-by: principal,
    previous-balance: uint,
    new-balance: uint
  }
)

;; Track number of consumption records per meter
(define-map meter-record-count
  { meter-id: (string-ascii 64) }
  { count: uint }
)

;; Store credit purchase history
(define-map credit-purchases
  { meter-id: (string-ascii 64), purchase-id: uint }
  {
    amount: uint,
    purchaser: principal,
    block-height: uint,
    payment-amount: uint
  }
)

;; Track number of purchases per meter
(define-map meter-purchase-count
  { meter-id: (string-ascii 64) }
  { count: uint }
)

;; Authorized meter operators who can record consumption
(define-map authorized-operators
  { operator: principal }
  { 
    authorized: bool,
    authorized-at: uint,
    authorized-by: principal
  }
)

;; Meter ownership verification
(define-map owner-meters
  { owner: principal, meter-id: (string-ascii 64) }
  { registered: bool }
)

;; Low balance alerts threshold per meter
(define-map meter-alert-threshold
  { meter-id: (string-ascii 64) }
  { threshold: uint }
)

;; Read-only functions

(define-read-only (get-meter-info (meter-id (string-ascii 64)))
  (map-get? water-meters { meter-id: meter-id })
)

(define-read-only (get-meter-balance (meter-id (string-ascii 64)))
  (match (map-get? water-meters { meter-id: meter-id })
    meter-data (ok (get credit-balance meter-data))
    ERR_METER_NOT_FOUND
  )
)

(define-read-only (get-consumption-record (meter-id (string-ascii 64)) (record-id uint))
  (map-get? consumption-records { meter-id: meter-id, record-id: record-id })
)

(define-read-only (get-meter-record-count (meter-id (string-ascii 64)))
  (default-to 
    { count: u0 }
    (map-get? meter-record-count { meter-id: meter-id })
  )
)

(define-read-only (get-credit-purchase (meter-id (string-ascii 64)) (purchase-id uint))
  (map-get? credit-purchases { meter-id: meter-id, purchase-id: purchase-id })
)

(define-read-only (get-meter-purchase-count (meter-id (string-ascii 64)))
  (default-to 
    { count: u0 }
    (map-get? meter-purchase-count { meter-id: meter-id })
  )
)

(define-read-only (get-water-rate)
  (ok (var-get water-rate-per-liter))
)

(define-read-only (calculate-cost (liters uint))
  (ok (* liters (var-get water-rate-per-liter)))
)

(define-read-only (is-operator (operator principal))
  (match (map-get? authorized-operators { operator: operator })
    operator-data (get authorized operator-data)
    false
  )
)

(define-read-only (get-total-meters)
  (ok (var-get total-meters-registered))
)

(define-read-only (get-total-consumption)
  (ok (var-get total-water-consumed))
)

(define-read-only (get-total-credits-purchased)
  (ok (var-get total-credits-purchased))
)

(define-read-only (is-meter-active (meter-id (string-ascii 64)))
  (match (map-get? water-meters { meter-id: meter-id })
    meter-data (ok (get is-active meter-data))
    ERR_METER_NOT_FOUND
  )
)

(define-read-only (get-meter-owner (meter-id (string-ascii 64)))
  (match (map-get? water-meters { meter-id: meter-id })
    meter-data (ok (get owner meter-data))
    ERR_METER_NOT_FOUND
  )
)

(define-read-only (get-alert-threshold (meter-id (string-ascii 64)))
  (default-to 
    { threshold: u0 }
    (map-get? meter-alert-threshold { meter-id: meter-id })
  )
)

(define-read-only (check-low-balance-alert (meter-id (string-ascii 64)))
  (match (map-get? water-meters { meter-id: meter-id })
    meter-data
      (let
        (
          (threshold-data (get-alert-threshold meter-id))
          (threshold (get threshold threshold-data))
          (balance (get credit-balance meter-data))
        )
        (ok (<= balance threshold))
      )
    ERR_METER_NOT_FOUND
  )
)

(define-read-only (is-emergency-shutdown)
  (ok (var-get emergency-shutdown))
)

;; Public functions

;; Register a new water meter
(define-public (register-meter 
    (meter-id (string-ascii 64)) 
    (owner principal)
    (property-address (string-ascii 256))
    (meter-type (string-ascii 32))
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? water-meters { meter-id: meter-id })) ERR_METER_ALREADY_EXISTS)
    (asserts! (> (len meter-id) u0) ERR_INVALID_METER_ID)
    
    (map-set water-meters
      { meter-id: meter-id }
      {
        owner: owner,
        credit-balance: u0,
        total-consumption: u0,
        is-active: true,
        installation-block: stacks-block-height,
        last-reading-block: stacks-block-height,
        property-address: property-address,
        meter-type: meter-type
      }
    )
    
    (map-set owner-meters
      { owner: owner, meter-id: meter-id }
      { registered: true }
    )
    
    (map-set meter-alert-threshold
      { meter-id: meter-id }
      { threshold: u50000 }
    )
    
    (var-set total-meters-registered (+ (var-get total-meters-registered) u1))
    (ok meter-id)
  )
)

;; Purchase water credits for a meter
(define-public (purchase-credits (meter-id (string-ascii 64)) (credit-amount uint))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
      (current-balance (get credit-balance meter-data))
      (purchase-count-data (get-meter-purchase-count meter-id))
      (purchase-count (get count purchase-count-data))
    )
    (asserts! (> credit-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (is-eq tx-sender (get owner meter-data)) ERR_UNAUTHORIZED)
    (asserts! (get is-active meter-data) ERR_METER_INACTIVE)
    (asserts! (not (var-get emergency-shutdown)) ERR_UNAUTHORIZED)
    
    (map-set water-meters
      { meter-id: meter-id }
      (merge meter-data { credit-balance: (+ current-balance credit-amount) })
    )
    
    (map-set credit-purchases
      { meter-id: meter-id, purchase-id: purchase-count }
      {
        amount: credit-amount,
        purchaser: tx-sender,
        block-height: stacks-block-height,
        payment-amount: credit-amount
      }
    )
    
    (map-set meter-purchase-count
      { meter-id: meter-id }
      { count: (+ purchase-count u1) }
    )
    
    (var-set total-credits-purchased (+ (var-get total-credits-purchased) credit-amount))
    (ok (+ current-balance credit-amount))
  )
)

;; Record water consumption and deduct credits
(define-public (record-consumption (meter-id (string-ascii 64)) (liters uint))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
      (current-balance (get credit-balance meter-data))
      (cost (unwrap! (calculate-cost liters) ERR_INVALID_AMOUNT))
      (record-count-data (get-meter-record-count meter-id))
      (record-count (get count record-count-data))
    )
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-operator tx-sender)) ERR_UNAUTHORIZED)
    (asserts! (> liters u0) ERR_INVALID_AMOUNT)
    (asserts! (get is-active meter-data) ERR_METER_INACTIVE)
    (asserts! (>= current-balance cost) ERR_INSUFFICIENT_CREDITS)
    (asserts! (not (var-get emergency-shutdown)) ERR_UNAUTHORIZED)
    
    (let
      (
        (new-balance (- current-balance cost))
      )
      (map-set water-meters
        { meter-id: meter-id }
        (merge meter-data 
          { 
            credit-balance: new-balance,
            total-consumption: (+ (get total-consumption meter-data) liters),
            last-reading-block: stacks-block-height
          }
        )
      )
      
      (map-set consumption-records
        { meter-id: meter-id, record-id: record-count }
        {
          liters-consumed: liters,
          credits-deducted: cost,
          timestamp-block: stacks-block-height,
          recorded-by: tx-sender,
          previous-balance: current-balance,
          new-balance: new-balance
        }
      )
      
      (map-set meter-record-count
        { meter-id: meter-id }
        { count: (+ record-count u1) }
      )
      
      (var-set total-water-consumed (+ (var-get total-water-consumed) liters))
      (ok new-balance)
    )
  )
)

;; Update water rate per liter
(define-public (set-water-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> new-rate u0) ERR_INVALID_RATE)
    (var-set water-rate-per-liter new-rate)
    (ok new-rate)
  )
)

;; Activate or deactivate a meter
(define-public (set-meter-status (meter-id (string-ascii 64)) (active bool))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set water-meters
      { meter-id: meter-id }
      (merge meter-data { is-active: active })
    )
    (ok active)
  )
)

;; Transfer meter ownership
(define-public (transfer-meter-ownership (meter-id (string-ascii 64)) (new-owner principal))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
      (current-owner (get owner meter-data))
    )
    (asserts! (is-eq tx-sender current-owner) ERR_UNAUTHORIZED)
    
    (map-delete owner-meters { owner: current-owner, meter-id: meter-id })
    
    (map-set water-meters
      { meter-id: meter-id }
      (merge meter-data { owner: new-owner })
    )
    
    (map-set owner-meters
      { owner: new-owner, meter-id: meter-id }
      { registered: true }
    )
    
    (ok new-owner)
  )
)

;; Authorize an operator to record consumption
(define-public (authorize-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (is-operator operator)) ERR_ALREADY_OPERATOR)
    
    (map-set authorized-operators
      { operator: operator }
      {
        authorized: true,
        authorized-at: stacks-block-height,
        authorized-by: tx-sender
      }
    )
    (ok true)
  )
)

;; Revoke operator authorization
(define-public (revoke-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-operator operator) ERR_NOT_OPERATOR)
    
    (map-delete authorized-operators { operator: operator })
    (ok true)
  )
)

;; Set low balance alert threshold for a meter
(define-public (set-alert-threshold (meter-id (string-ascii 64)) (threshold uint))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner meter-data)) ERR_UNAUTHORIZED)
    (asserts! (> threshold u0) ERR_INVALID_AMOUNT)
    
    (map-set meter-alert-threshold
      { meter-id: meter-id }
      { threshold: threshold }
    )
    (ok threshold)
  )
)

;; Emergency shutdown toggle
(define-public (toggle-emergency-shutdown)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set emergency-shutdown (not (var-get emergency-shutdown)))
    (ok (var-get emergency-shutdown))
  )
)

;; Get multiple consumption records at once
(define-public (get-recent-consumption-records (meter-id (string-ascii 64)) (limit uint))
  (let
    (
      (record-count-data (get-meter-record-count meter-id))
      (total-records (get count record-count-data))
    )
    (asserts! (> total-records u0) ERR_NO_CONSUMPTION_HISTORY)
    (asserts! (> limit u0) ERR_INVALID_LIMIT)
    (asserts! (<= limit u50) ERR_INVALID_LIMIT)
    
    (ok { total-records: total-records, limit: limit })
  )
)

;; Refund unused credits when meter is decommissioned
(define-public (refund-meter-credits (meter-id (string-ascii 64)))
  (let
    (
      (meter-data (unwrap! (map-get? water-meters { meter-id: meter-id }) ERR_METER_NOT_FOUND))
      (remaining-balance (get credit-balance meter-data))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (get is-active meter-data)) ERR_METER_INACTIVE)
    (asserts! (> remaining-balance u0) ERR_INVALID_AMOUNT)
    
    (map-set water-meters
      { meter-id: meter-id }
      (merge meter-data { credit-balance: u0 })
    )
    
    (ok remaining-balance)
  )
)

;; title: water-payment-system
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


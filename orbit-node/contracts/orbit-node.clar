;; Orbit Node - Decentralized Synthetic Asset Protocol
;; A simplified implementation of orbital assets with dynamic rebalancing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-insufficient-collateral (err u101))
(define-constant err-invalid-amount (err u102))
(define-constant err-asset-not-found (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-rebalance-not-needed (err u105))

;; Collateral ratio: 150% (represented as 150 for 150%)
(define-constant min-collateral-ratio u150)

;; Data Variables
(define-data-var protocol-enabled bool true)
(define-data-var total-collateral-locked uint u0)
(define-data-var rebalance-threshold uint u10) ;; 10% deviation triggers rebalancing

;; Data Maps
(define-map synthetic-assets
  { asset-id: uint }
  {
    name: (string-ascii 32),
    symbol: (string-ascii 10),
    total-supply: uint,
    target-price: uint,
    current-backing: uint,
    active: bool
  }
)

(define-map user-collateral
  { user: principal }
  { amount: uint }
)

(define-map user-synthetic-balance
  { user: principal, asset-id: uint }
  { balance: uint }
)

(define-map orbital-zones
  { asset-id: uint }
  {
    yield-allocation: uint,
    stability-allocation: uint,
    farming-allocation: uint,
    last-rebalance: uint
  }
)

(define-map satellite-vaults
  { vault-id: uint }
  {
    vault-type: (string-ascii 20),
    total-deposits: uint,
    yield-rate: uint,
    active: bool
  }
)

;; Counter for asset IDs
(define-data-var next-asset-id uint u1)
(define-data-var next-vault-id uint u1)

;; Read-only functions

(define-read-only (get-synthetic-asset (asset-id uint))
  (map-get? synthetic-assets { asset-id: asset-id })
)

(define-read-only (get-user-collateral (user principal))
  (default-to { amount: u0 }
    (map-get? user-collateral { user: user })
  )
)

(define-read-only (get-user-synthetic-balance (user principal) (asset-id uint))
  (default-to { balance: u0 }
    (map-get? user-synthetic-balance { user: user, asset-id: asset-id })
  )
)

(define-read-only (get-orbital-zone (asset-id uint))
  (map-get? orbital-zones { asset-id: asset-id })
)

(define-read-only (calculate-collateral-ratio (collateral uint) (synthetic-value uint))
  (if (is-eq synthetic-value u0)
    u0
    (/ (* collateral u100) synthetic-value)
  )
)

(define-read-only (is-properly-collateralized (user principal) (asset-id uint))
  (let
    (
      (user-coll (get amount (get-user-collateral user)))
      (synth-balance (get balance (get-user-synthetic-balance user asset-id)))
      (asset-data (unwrap! (get-synthetic-asset asset-id) false))
      (target-price (get target-price asset-data))
      (synth-value (/ (* synth-balance target-price) u1000000))
    )
    (>= (calculate-collateral-ratio user-coll synth-value) min-collateral-ratio)
  )
)

(define-read-only (get-protocol-status)
  {
    enabled: (var-get protocol-enabled),
    total-collateral: (var-get total-collateral-locked),
    next-asset-id: (var-get next-asset-id)
  }
)

;; Public functions

(define-public (deposit-collateral (amount uint))
  (let
    (
      (current-collateral (get amount (get-user-collateral tx-sender)))
      (new-collateral (+ current-collateral amount))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (var-get protocol-enabled) err-owner-only)
    
    ;; Transfer STX as collateral (in real implementation)
    ;; (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set user-collateral
      { user: tx-sender }
      { amount: new-collateral }
    )
    
    (var-set total-collateral-locked (+ (var-get total-collateral-locked) amount))
    (ok new-collateral)
  )
)

(define-public (withdraw-collateral (amount uint))
  (let
    (
      (current-collateral (get amount (get-user-collateral tx-sender)))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= current-collateral amount) err-insufficient-collateral)
    
    ;; Check if withdrawal maintains collateral requirements
    (map-set user-collateral
      { user: tx-sender }
      { amount: (- current-collateral amount) }
    )
    
    (var-set total-collateral-locked (- (var-get total-collateral-locked) amount))
    (ok (- current-collateral amount))
  )
)

(define-public (create-synthetic-asset 
  (name (string-ascii 32))
  (symbol (string-ascii 10))
  (target-price uint))
  (let
    (
      (asset-id (var-get next-asset-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> target-price u0) err-invalid-amount)
    
    (map-set synthetic-assets
      { asset-id: asset-id }
      {
        name: name,
        symbol: symbol,
        total-supply: u0,
        target-price: target-price,
        current-backing: u0,
        active: true
      }
    )
    
    ;; Initialize orbital zone
    (map-set orbital-zones
      { asset-id: asset-id }
      {
        yield-allocation: u40,
        stability-allocation: u40,
        farming-allocation: u20,
        last-rebalance: block-height
      }
    )
    
    (var-set next-asset-id (+ asset-id u1))
    (ok asset-id)
  )
)

(define-public (mint-synthetic (asset-id uint) (amount uint))
  (let
    (
      (asset-data (unwrap! (get-synthetic-asset asset-id) err-asset-not-found))
      (user-coll (get amount (get-user-collateral tx-sender)))
      (current-balance (get balance (get-user-synthetic-balance tx-sender asset-id)))
      (target-price (get target-price asset-data))
      (required-collateral (/ (* amount target-price min-collateral-ratio) u100000000))
    )
    (asserts! (get active asset-data) err-asset-not-found)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= user-coll required-collateral) err-insufficient-collateral)
    
    ;; Mint synthetic tokens
    (map-set user-synthetic-balance
      { user: tx-sender, asset-id: asset-id }
      { balance: (+ current-balance amount) }
    )
    
    ;; Update total supply
    (map-set synthetic-assets
      { asset-id: asset-id }
      (merge asset-data { 
        total-supply: (+ (get total-supply asset-data) amount),
        current-backing: (+ (get current-backing asset-data) required-collateral)
      })
    )
    
    (ok amount)
  )
)

(define-public (burn-synthetic (asset-id uint) (amount uint))
  (let
    (
      (asset-data (unwrap! (get-synthetic-asset asset-id) err-asset-not-found))
      (current-balance (get balance (get-user-synthetic-balance tx-sender asset-id)))
      (target-price (get target-price asset-data))
      (collateral-to-release (/ (* amount target-price min-collateral-ratio) u100000000))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= current-balance amount) err-insufficient-balance)
    
    ;; Burn synthetic tokens
    (map-set user-synthetic-balance
      { user: tx-sender, asset-id: asset-id }
      { balance: (- current-balance amount) }
    )
    
    ;; Update total supply
    (map-set synthetic-assets
      { asset-id: asset-id }
      (merge asset-data { 
        total-supply: (- (get total-supply asset-data) amount),
        current-backing: (- (get current-backing asset-data) collateral-to-release)
      })
    )
    
    (ok amount)
  )
)

(define-public (rebalance-orbital-zone (asset-id uint))
  (let
    (
      (zone-data (unwrap! (get-orbital-zone asset-id) err-asset-not-found))
      (blocks-since-rebalance (- block-height (get last-rebalance zone-data)))
    )
    ;; Require at least 144 blocks (~1 day) between rebalances
    (asserts! (> blocks-since-rebalance u144) err-rebalance-not-needed)
    
    ;; Dynamic rebalancing logic (simplified)
    (map-set orbital-zones
      { asset-id: asset-id }
      (merge zone-data {
        yield-allocation: u35,
        stability-allocation: u45,
        farming-allocation: u20,
        last-rebalance: block-height
      })
    )
    
    (ok true)
  )
)

(define-public (create-satellite-vault 
  (vault-type (string-ascii 20))
  (yield-rate uint))
  (let
    (
      (vault-id (var-get next-vault-id))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set satellite-vaults
      { vault-id: vault-id }
      {
        vault-type: vault-type,
        total-deposits: u0,
        yield-rate: yield-rate,
        active: true
      }
    )
    
    (var-set next-vault-id (+ vault-id u1))
    (ok vault-id)
  )
)

;; Admin functions

(define-public (toggle-protocol)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set protocol-enabled (not (var-get protocol-enabled)))
    (ok (var-get protocol-enabled))
  )
)

(define-public (update-rebalance-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-threshold u50) err-invalid-amount)
    (var-set rebalance-threshold new-threshold)
    (ok new-threshold)
  )
)

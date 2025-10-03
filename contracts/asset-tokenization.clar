;; Asset Tokenization Smart Contract
;; NFT contract for tokenizing in-game items with comprehensive metadata and ownership features

;; NFT contract following SIP-009 standard principles

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-METADATA (err u103))
(define-constant ERR-INVALID-GAME (err u104))
(define-constant ERR-INVALID-TOKEN-ID (err u105))
(define-constant ERR-TRANSFER-FAILED (err u106))
(define-constant ERR-INSUFFICIENT-BALANCE (err u107))
(define-constant ERR-INVALID-RECIPIENT (err u108))
(define-constant ERR-ASSET-LOCKED (err u109))
(define-constant ERR-INVALID-RARITY (err u110))
(define-constant ERR-GAME-NOT-REGISTERED (err u111))

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Token counter
(define-data-var last-token-id uint u0)

;; Rarity levels
(define-constant RARITY-COMMON u1)
(define-constant RARITY-UNCOMMON u2)
(define-constant RARITY-RARE u3)
(define-constant RARITY-EPIC u4)
(define-constant RARITY-LEGENDARY u5)

;; NFT Definition
(define-non-fungible-token gaming-asset uint)

;; Asset metadata
(define-map asset-metadata
  { token-id: uint }
  {
    name: (string-ascii 64),
    description: (string-ascii 256),
    image-uri: (string-ascii 256),
    game-id: (string-ascii 32),
    asset-type: (string-ascii 32),
    rarity: uint,
    attributes: (string-ascii 512),
    creation-block: uint,
    creator: principal,
    is-transferable: bool,
    level: uint,
    experience: uint
  }
)

;; Game registration
(define-map registered-games
  { game-id: (string-ascii 32) }
  {
    game-name: (string-ascii 64),
    developer: principal,
    registration-date: uint,
    is-active: bool,
    total-assets: uint,
    contract-address: (optional principal)
  }
)

;; Asset collections by game
(define-map game-collections
  { game-id: (string-ascii 32), collection-id: (string-ascii 32) }
  {
    collection-name: (string-ascii 64),
    max-supply: uint,
    current-supply: uint,
    creator: principal,
    royalty-percentage: uint
  }
)

;; Asset lock status (for cross-game exchanges)
(define-map asset-locks
  { token-id: uint }
  {
    locked-by: principal,
    lock-expiry: uint,
    purpose: (string-ascii 64)
  }
)

;; Asset trading history
(define-map trading-history
  { token-id: uint, trade-id: uint }
  {
    from-owner: principal,
    to-owner: principal,
    trade-date: uint,
    trade-value: uint,
    game-context: (string-ascii 32)
  }
)

;; Player statistics
(define-map player-stats
  { player: principal }
  {
    assets-owned: uint,
    assets-created: uint,
    total-trades: uint,
    registration-date: uint,
    reputation-score: uint
  }
)

;; Data variables for counters
(define-data-var total-games uint u0)
(define-data-var total-collections uint u0)
(define-data-var total-trades uint u0)
(define-data-var trade-counter uint u0)

;; Admin functions
(define-public (set-contract-owner (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; Game registration functions
(define-public (register-game
    (game-id (string-ascii 32))
    (game-name (string-ascii 64))
    (contract-address (optional principal))
  )
  (let ((existing-game (map-get? registered-games { game-id: game-id })))
    (asserts! (is-none existing-game) ERR-ALREADY-EXISTS)
    (asserts! (> (len game-id) u0) ERR-INVALID-GAME)
    (asserts! (> (len game-name) u0) ERR-INVALID-GAME)
    
    (map-set registered-games
      { game-id: game-id }
      {
        game-name: game-name,
        developer: tx-sender,
        registration-date: stacks-block-height,
        is-active: true,
        total-assets: u0,
        contract-address: contract-address
      }
    )
    (var-set total-games (+ (var-get total-games) u1))
    (ok true)
  )
)

(define-public (create-collection
    (game-id (string-ascii 32))
    (collection-id (string-ascii 32))
    (collection-name (string-ascii 64))
    (max-supply uint)
    (royalty-percentage uint)
  )
  (let ((game-info (map-get? registered-games { game-id: game-id }))
        (existing-collection (map-get? game-collections { game-id: game-id, collection-id: collection-id })))
    
    (asserts! (is-some game-info) ERR-GAME-NOT-REGISTERED)
    (asserts! (is-eq tx-sender (get developer (unwrap! game-info ERR-GAME-NOT-REGISTERED))) ERR-UNAUTHORIZED)
    (asserts! (is-none existing-collection) ERR-ALREADY-EXISTS)
    (asserts! (> max-supply u0) ERR-INVALID-METADATA)
    (asserts! (<= royalty-percentage u1000) ERR-INVALID-METADATA) ;; Max 10% royalty
    
    (map-set game-collections
      { game-id: game-id, collection-id: collection-id }
      {
        collection-name: collection-name,
        max-supply: max-supply,
        current-supply: u0,
        creator: tx-sender,
        royalty-percentage: royalty-percentage
      }
    )
    (var-set total-collections (+ (var-get total-collections) u1))
    (ok true)
  )
)

;; NFT minting functions
(define-public (mint-asset
    (recipient principal)
    (name (string-ascii 64))
    (description (string-ascii 256))
    (image-uri (string-ascii 256))
    (game-id (string-ascii 32))
    (asset-type (string-ascii 32))
    (rarity uint)
    (attributes (string-ascii 512))
    (level uint)
  )
  (let ((token-id (+ (var-get last-token-id) u1))
        (game-info (map-get? registered-games { game-id: game-id })))
    
    ;; Validations
    (asserts! (is-some game-info) ERR-GAME-NOT-REGISTERED)
    (asserts! (get is-active (unwrap! game-info ERR-GAME-NOT-REGISTERED)) ERR-INVALID-GAME)
    (asserts! (> (len name) u0) ERR-INVALID-METADATA)
    (asserts! (> (len description) u0) ERR-INVALID-METADATA)
    (asserts! (<= rarity RARITY-LEGENDARY) ERR-INVALID-RARITY)
    (asserts! (>= rarity RARITY-COMMON) ERR-INVALID-RARITY)
    
    ;; Mint NFT
    (try! (nft-mint? gaming-asset token-id recipient))
    
    ;; Store metadata
    (map-set asset-metadata
      { token-id: token-id }
      {
        name: name,
        description: description,
        image-uri: image-uri,
        game-id: game-id,
        asset-type: asset-type,
        rarity: rarity,
        attributes: attributes,
        creation-block: stacks-block-height,
        creator: tx-sender,
        is-transferable: true,
        level: level,
        experience: u0
      }
    )
    
    ;; Update counters
    (var-set last-token-id token-id)
    (map-set registered-games
      { game-id: game-id }
      (merge (unwrap! game-info ERR-GAME-NOT-REGISTERED)
             { total-assets: (+ (get total-assets (unwrap! game-info ERR-GAME-NOT-REGISTERED)) u1) })
    )
    
    ;; Update player stats
    (update-player-stats recipient "mint")
    (ok token-id)
  )
)

;; Asset management functions
(define-public (update-asset-metadata
    (token-id uint)
    (new-level uint)
    (new-experience uint)
    (new-attributes (string-ascii 512))
  )
  (let ((metadata (map-get? asset-metadata { token-id: token-id }))
        (owner (nft-get-owner? gaming-asset token-id)))
    
    (asserts! (is-some metadata) ERR-NOT-FOUND)
    (asserts! (is-some owner) ERR-NOT-FOUND)
    (asserts! (is-eq (some tx-sender) owner) ERR-UNAUTHORIZED)
    
    (map-set asset-metadata
      { token-id: token-id }
      (merge (unwrap! metadata ERR-NOT-FOUND)
             {
               level: new-level,
               experience: new-experience,
               attributes: new-attributes
             })
    )
    (ok true)
  )
)

(define-public (lock-asset (token-id uint) (lock-duration uint) (purpose (string-ascii 64)))
  (let ((owner (nft-get-owner? gaming-asset token-id)))
    (asserts! (is-some owner) ERR-NOT-FOUND)
    (asserts! (is-eq (some tx-sender) owner) ERR-UNAUTHORIZED)
    
    (map-set asset-locks
      { token-id: token-id }
      {
        locked-by: tx-sender,
        lock-expiry: (+ stacks-block-height lock-duration),
        purpose: purpose
      }
    )
    (ok true)
  )
)

(define-public (unlock-asset (token-id uint))
  (let ((lock-info (map-get? asset-locks { token-id: token-id }))
        (owner (nft-get-owner? gaming-asset token-id)))
    
    (asserts! (is-some lock-info) ERR-NOT-FOUND)
    (asserts! (is-some owner) ERR-NOT-FOUND)
    (asserts! (or 
                (is-eq tx-sender (get locked-by (unwrap! lock-info ERR-NOT-FOUND)))
                (> stacks-block-height (get lock-expiry (unwrap! lock-info ERR-NOT-FOUND)))
              ) ERR-UNAUTHORIZED)
    
    (map-delete asset-locks { token-id: token-id })
    (ok true)
  )
)

;; Helper functions
(define-private (update-player-stats (player principal) (action (string-ascii 10)))
  (let ((stats (default-to 
                 { assets-owned: u0, assets-created: u0, total-trades: u0, 
                   registration-date: stacks-block-height, reputation-score: u100 }
                 (map-get? player-stats { player: player }))))
    
    (map-set player-stats
      { player: player }
      (if (is-eq action "mint")
        (merge stats { assets-created: (+ (get assets-created stats) u1),
                       assets-owned: (+ (get assets-owned stats) u1) })
        (if (is-eq action "trade")
          (merge stats { total-trades: (+ (get total-trades stats) u1) })
          stats
        )
      )
    )
  )
)

;; SIP-009 NFT Standard Implementation
(define-read-only (get-last-token-id)
  (ok (var-get last-token-id))
)

(define-read-only (get-token-uri (token-id uint))
  (match (map-get? asset-metadata { token-id: token-id })
    metadata (ok (some (get image-uri metadata)))
    (ok none)
  )
)

(define-read-only (get-owner (token-id uint))
  (ok (nft-get-owner? gaming-asset token-id))
)

(define-public (transfer (token-id uint) (sender principal) (recipient principal))
  (let ((lock-info (map-get? asset-locks { token-id: token-id }))
        (metadata (map-get? asset-metadata { token-id: token-id })))
    
    (asserts! (is-some metadata) ERR-NOT-FOUND)
    (asserts! (get is-transferable (unwrap! metadata ERR-NOT-FOUND)) ERR-TRANSFER-FAILED)
    (asserts! (is-none lock-info) ERR-ASSET-LOCKED)
    (asserts! (is-eq tx-sender sender) ERR-UNAUTHORIZED)
    
    ;; Record trade
    (let ((trade-id (var-get trade-counter)))
      (map-set trading-history
        { token-id: token-id, trade-id: trade-id }
        {
          from-owner: sender,
          to-owner: recipient,
          trade-date: stacks-block-height,
          trade-value: u0,
          game-context: (get game-id (unwrap! metadata ERR-NOT-FOUND))
        }
      )
      (var-set trade-counter (+ trade-id u1))
    )
    
    ;; Update player stats
    (update-player-stats sender "trade")
    (update-player-stats recipient "trade")
    
    ;; Perform transfer
    (nft-transfer? gaming-asset token-id sender recipient)
  )
)

;; Read-only functions
(define-read-only (get-asset-metadata (token-id uint))
  (map-get? asset-metadata { token-id: token-id })
)

(define-read-only (get-game-info (game-id (string-ascii 32)))
  (map-get? registered-games { game-id: game-id })
)

(define-read-only (get-collection-info (game-id (string-ascii 32)) (collection-id (string-ascii 32)))
  (map-get? game-collections { game-id: game-id, collection-id: collection-id })
)

(define-read-only (get-player-stats (player principal))
  (map-get? player-stats { player: player })
)

(define-read-only (is-asset-locked (token-id uint))
  (match (map-get? asset-locks { token-id: token-id })
    lock-info (< stacks-block-height (get lock-expiry lock-info))
    false
  )
)

(define-read-only (get-contract-stats)
  {
    total-tokens: (var-get last-token-id),
    total-games: (var-get total-games),
    total-collections: (var-get total-collections),
    total-trades: (var-get total-trades),
    contract-owner: (var-get contract-owner)
  }
)

;; title: asset-tokenization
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


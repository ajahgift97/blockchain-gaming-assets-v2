;; Cross-Game Exchange Smart Contract
;; Facilitates listing, trading, and exchanging assets between compatible games

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-PRICE (err u203))
(define-constant ERR-INSUFFICIENT-FUNDS (err u204))
(define-constant ERR-LISTING-EXPIRED (err u205))
(define-constant ERR-OFFER-EXPIRED (err u206))
(define-constant ERR-INVALID-OFFER (err u207))
(define-constant ERR-TRADE-FAILED (err u208))
(define-constant ERR-ASSET-NOT-OWNED (err u209))
(define-constant ERR-INVALID-LISTING (err u210))
(define-constant ERR-MARKETPLACE-PAUSED (err u211))

;; Contract owner
(define-data-var contract-owner principal tx-sender)
(define-data-var marketplace-paused bool false)

;; Marketplace fee (in basis points, 250 = 2.5%)
(define-data-var marketplace-fee uint u250)
(define-data-var fee-recipient principal tx-sender)

;; Counters
(define-data-var listing-counter uint u0)
(define-data-var offer-counter uint u0)
(define-data-var trade-counter uint u0)

;; Listing status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-SOLD u2)
(define-constant STATUS-CANCELLED u3)
(define-constant STATUS-EXPIRED u4)

;; Asset listings
(define-map asset-listings
  { listing-id: uint }
  {
    token-id: uint,
    seller: principal,
    price: uint,
    currency: principal,
    listing-date: uint,
    expiry-date: uint,
    status: uint,
    game-id: (string-ascii 32),
    minimum-offer: uint,
    accepts-offers: bool
  }
)

;; Trade offers
(define-map trade-offers
  { offer-id: uint }
  {
    listing-id: uint,
    offerer: principal,
    offer-amount: uint,
    offer-token-id: (optional uint),
    offer-date: uint,
    expiry-date: uint,
    status: uint,
    message: (string-ascii 256)
  }
)

;; Cross-game swap proposals
(define-map swap-proposals
  { swap-id: uint }
  {
    proposer: principal,
    proposer-token-id: uint,
    target-game-id: (string-ascii 32),
    desired-asset-type: (string-ascii 32),
    desired-rarity: uint,
    swap-ratio: uint,
    proposal-date: uint,
    expiry-date: uint,
    status: uint,
    description: (string-ascii 256)
  }
)

;; Game compatibility matrix
(define-map game-compatibility
  { game-a: (string-ascii 32), game-b: (string-ascii 32) }
  {
    is-compatible: bool,
    swap-rate: uint,
    admin-approved: bool
  }
)

;; Completed trades
(define-map completed-trades
  { trade-id: uint }
  {
    buyer: principal,
    seller: principal,
    token-id: uint,
    trade-price: uint,
    trade-date: uint,
    marketplace-fee: uint,
    game-context: (string-ascii 32)
  }
)

;; User trading statistics
(define-map user-trade-stats
  { user: principal }
  {
    total-sales: uint,
    total-purchases: uint,
    total-volume: uint,
    successful-trades: uint,
    reputation: uint,
    last-trade-date: uint
  }
)

;; Admin functions
(define-public (set-marketplace-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (asserts! (<= new-fee u1000) ERR-INVALID-PRICE) ;; Max 10%
    (var-set marketplace-fee new-fee)
    (ok true)
  )
)

(define-public (pause-marketplace)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (var-set marketplace-paused true)
    (ok true)
  )
)

(define-public (unpause-marketplace)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
    (var-set marketplace-paused false)
    (ok true)
  )
)

;; Listing functions
(define-public (create-listing
    (token-id uint)
    (price uint)
    (currency principal)
    (duration uint)
    (minimum-offer uint)
    (accepts-offers bool)
  )
  (let ((listing-id (+ (var-get listing-counter) u1)))
    (asserts! (not (var-get marketplace-paused)) ERR-MARKETPLACE-PAUSED)
    (asserts! (> price u0) ERR-INVALID-PRICE)
    (asserts! (> duration u0) ERR-INVALID-LISTING)
    
    (map-set asset-listings
      { listing-id: listing-id }
      {
        token-id: token-id,
        seller: tx-sender,
        price: price,
        currency: currency,
        listing-date: stacks-block-height,
        expiry-date: (+ stacks-block-height duration),
        status: STATUS-ACTIVE,
        game-id: "unknown",
        minimum-offer: minimum-offer,
        accepts-offers: accepts-offers
      }
    )
    
    (var-set listing-counter listing-id)
    (ok listing-id)
  )
)

(define-public (cancel-listing (listing-id uint))
  (let ((listing (map-get? asset-listings { listing-id: listing-id })))
    (asserts! (is-some listing) ERR-NOT-FOUND)
    (asserts! (is-eq tx-sender (get seller (unwrap! listing ERR-NOT-FOUND))) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status (unwrap! listing ERR-NOT-FOUND)) STATUS-ACTIVE) ERR-INVALID-LISTING)
    
    (map-set asset-listings
      { listing-id: listing-id }
      (merge (unwrap! listing ERR-NOT-FOUND) { status: STATUS-CANCELLED })
    )
    (ok true)
  )
)

;; Purchase functions
(define-public (purchase-asset (listing-id uint))
  (let ((listing (map-get? asset-listings { listing-id: listing-id }))
        (trade-id (+ (var-get trade-counter) u1)))
    
    (asserts! (not (var-get marketplace-paused)) ERR-MARKETPLACE-PAUSED)
    (asserts! (is-some listing) ERR-NOT-FOUND)
    (asserts! (is-eq (get status (unwrap! listing ERR-NOT-FOUND)) STATUS-ACTIVE) ERR-INVALID-LISTING)
    (asserts! (< stacks-block-height (get expiry-date (unwrap! listing ERR-NOT-FOUND))) ERR-LISTING-EXPIRED)
    
    (let ((seller (get seller (unwrap! listing ERR-NOT-FOUND)))
          (price (get price (unwrap! listing ERR-NOT-FOUND)))
          (token-id (get token-id (unwrap! listing ERR-NOT-FOUND)))
          (fee-amount (/ (* price (var-get marketplace-fee)) u10000)))
      
      ;; Record completed trade
      (map-set completed-trades
        { trade-id: trade-id }
        {
          buyer: tx-sender,
          seller: seller,
          token-id: token-id,
          trade-price: price,
          trade-date: stacks-block-height,
          marketplace-fee: fee-amount,
          game-context: (get game-id (unwrap! listing ERR-NOT-FOUND))
        }
      )
      
      ;; Update listing status
      (map-set asset-listings
        { listing-id: listing-id }
        (merge (unwrap! listing ERR-NOT-FOUND) { status: STATUS-SOLD })
      )
      
      ;; Update counters and stats
      (var-set trade-counter trade-id)
      (update-user-stats tx-sender "purchase" price)
      (update-user-stats seller "sale" price)
      
      (ok trade-id)
    )
  )
)

;; Offer functions
(define-public (make-offer
    (listing-id uint)
    (offer-amount uint)
    (offer-token-id (optional uint))
    (duration uint)
    (message (string-ascii 256))
  )
  (let ((offer-id (+ (var-get offer-counter) u1))
        (listing (map-get? asset-listings { listing-id: listing-id })))
    
    (asserts! (not (var-get marketplace-paused)) ERR-MARKETPLACE-PAUSED)
    (asserts! (is-some listing) ERR-NOT-FOUND)
    (asserts! (get accepts-offers (unwrap! listing ERR-NOT-FOUND)) ERR-INVALID-OFFER)
    (asserts! (>= offer-amount (get minimum-offer (unwrap! listing ERR-NOT-FOUND))) ERR-INVALID-OFFER)
    
    (map-set trade-offers
      { offer-id: offer-id }
      {
        listing-id: listing-id,
        offerer: tx-sender,
        offer-amount: offer-amount,
        offer-token-id: offer-token-id,
        offer-date: stacks-block-height,
        expiry-date: (+ stacks-block-height duration),
        status: STATUS-ACTIVE,
        message: message
      }
    )
    
    (var-set offer-counter offer-id)
    (ok offer-id)
  )
)

(define-public (accept-offer (offer-id uint))
  (let ((offer (map-get? trade-offers { offer-id: offer-id }))
        (listing (map-get? asset-listings { listing-id: (get listing-id (unwrap! (map-get? trade-offers { offer-id: offer-id }) ERR-NOT-FOUND)) })))
    
    (asserts! (is-some offer) ERR-NOT-FOUND)
    (asserts! (is-some listing) ERR-NOT-FOUND)
    (asserts! (is-eq tx-sender (get seller (unwrap! listing ERR-NOT-FOUND))) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status (unwrap! offer ERR-NOT-FOUND)) STATUS-ACTIVE) ERR-INVALID-OFFER)
    (asserts! (< stacks-block-height (get expiry-date (unwrap! offer ERR-NOT-FOUND))) ERR-OFFER-EXPIRED)
    
    ;; Update offer and listing status
    (map-set trade-offers
      { offer-id: offer-id }
      (merge (unwrap! offer ERR-NOT-FOUND) { status: STATUS-SOLD })
    )
    
    (map-set asset-listings
      { listing-id: (get listing-id (unwrap! offer ERR-NOT-FOUND)) }
      (merge (unwrap! listing ERR-NOT-FOUND) { status: STATUS-SOLD })
    )
    
    (ok true)
  )
)

;; Helper functions
(define-private (update-user-stats (user principal) (action (string-ascii 10)) (amount uint))
  (let ((stats (default-to
                 { total-sales: u0, total-purchases: u0, total-volume: u0,
                   successful-trades: u0, reputation: u100, last-trade-date: u0 }
                 (map-get? user-trade-stats { user: user }))))
    
    (map-set user-trade-stats
      { user: user }
      (if (is-eq action "sale")
        (merge stats {
          total-sales: (+ (get total-sales stats) u1),
          total-volume: (+ (get total-volume stats) amount),
          successful-trades: (+ (get successful-trades stats) u1),
          last-trade-date: stacks-block-height
        })
        (if (is-eq action "purchase")
          (merge stats {
            total-purchases: (+ (get total-purchases stats) u1),
            total-volume: (+ (get total-volume stats) amount),
            successful-trades: (+ (get successful-trades stats) u1),
            last-trade-date: stacks-block-height
          })
          stats
        )
      )
    )
  )
)

;; Read-only functions
(define-read-only (get-listing (listing-id uint))
  (map-get? asset-listings { listing-id: listing-id })
)

(define-read-only (get-offer (offer-id uint))
  (map-get? trade-offers { offer-id: offer-id })
)

(define-read-only (get-trade (trade-id uint))
  (map-get? completed-trades { trade-id: trade-id })
)

(define-read-only (get-user-stats (user principal))
  (map-get? user-trade-stats { user: user })
)

(define-read-only (get-marketplace-stats)
  {
    total-listings: (var-get listing-counter),
    total-offers: (var-get offer-counter),
    total-trades: (var-get trade-counter),
    marketplace-fee: (var-get marketplace-fee),
    is-paused: (var-get marketplace-paused)
  }
)

(define-read-only (is-listing-active (listing-id uint))
  (match (map-get? asset-listings { listing-id: listing-id })
    listing (and 
              (is-eq (get status listing) STATUS-ACTIVE)
              (< stacks-block-height (get expiry-date listing))
            )
    false
  )
)

;; title: cross-game-exchange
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


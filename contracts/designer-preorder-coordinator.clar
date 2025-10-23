;; Designer Pre-order Coordinator Contract
;; Manages fashion design crowdfunding through customer pre-orders with milestone-based fund release

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-CAMPAIGN (err u101))
(define-constant ERR-CAMPAIGN-ENDED (err u102))
(define-constant ERR-CAMPAIGN-ACTIVE (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-GOAL-NOT-MET (err u105))
(define-constant ERR-ALREADY-REFUNDED (err u106))
(define-constant ERR-NO-PREORDER (err u107))
(define-constant ERR-MILESTONE-NOT-READY (err u108))
(define-constant ERR-ALREADY-FULFILLED (err u109))
(define-constant ERR-INVALID-MILESTONE (err u110))

;; Data Variables
(define-data-var next-campaign-id uint u1)

;; Campaign Status
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-FUNDED u2)
(define-constant STATUS-FAILED u3)
(define-constant STATUS-PRODUCTION u4)
(define-constant STATUS-COMPLETED u5)
(define-constant STATUS-CANCELLED u6)

;; Milestone Status
(define-constant MILESTONE-PENDING u0)
(define-constant MILESTONE-COMPLETED u1)
(define-constant MILESTONE-RELEASED u2)

;; Data Maps
(define-map campaigns
  { campaign-id: uint }
  {
    designer: principal,
    collection-name: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    price-per-unit: uint,
    total-raised: uint,
    total-orders: uint,
    deadline: uint,
    status: uint,
    creation-height: uint,
    funds-released: uint
  }
)

(define-map preorders
  { campaign-id: uint, customer: principal }
  {
    quantity: uint,
    total-paid: uint,
    refunded: bool,
    fulfilled: bool,
    preorder-height: uint
  }
)

(define-map milestones
  { campaign-id: uint, milestone-id: uint }
  {
    description: (string-ascii 200),
    funding-percentage: uint,
    status: uint,
    completion-height: uint
  }
)

(define-map campaign-milestone-counter
  { campaign-id: uint }
  { counter: uint }
)

(define-map customer-order-count
  { campaign-id: uint, customer: principal }
  { count: uint }
)

;; Read-only functions
(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-preorder (campaign-id uint) (customer principal))
  (map-get? preorders { campaign-id: campaign-id, customer: customer })
)

(define-read-only (get-milestone (campaign-id uint) (milestone-id uint))
  (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id })
)

(define-read-only (get-campaign-progress (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) (err ERR-INVALID-CAMPAIGN)))
      (goal (get funding-goal campaign))
      (raised (get total-raised campaign))
    )
    (ok {
      total-raised: raised,
      funding-goal: goal,
      percentage: (if (> goal u0) (/ (* raised u100) goal) u0),
      is-funded: (>= raised goal)
    })
  )
)

(define-read-only (calculate-available-funds (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) (err ERR-INVALID-CAMPAIGN)))
    )
    (ok (- (get total-raised campaign) (get funds-released campaign)))
  )
)

(define-read-only (is-campaign-active (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) (err ERR-INVALID-CAMPAIGN)))
    )
    (ok (and
      (is-eq (get status campaign) STATUS-ACTIVE)
      (< burn-block-height (get deadline campaign))
    ))
  )
)

;; Public functions
(define-public (create-campaign
    (collection-name (string-ascii 100))
    (description (string-ascii 500))
    (funding-goal uint)
    (price-per-unit uint)
    (duration uint)
  )
  (let
    (
      (campaign-id (var-get next-campaign-id))
      (deadline (+ burn-block-height duration))
    )
    (asserts! (> funding-goal u0) ERR-INVALID-AMOUNT)
    (asserts! (> price-per-unit u0) ERR-INVALID-AMOUNT)
    (asserts! (> duration u0) ERR-INVALID-AMOUNT)
    
    (map-set campaigns
      { campaign-id: campaign-id }
      {
        designer: tx-sender,
        collection-name: collection-name,
        description: description,
        funding-goal: funding-goal,
        price-per-unit: price-per-unit,
        total-raised: u0,
        total-orders: u0,
        deadline: deadline,
        status: STATUS-ACTIVE,
        creation-height: burn-block-height,
        funds-released: u0
      }
    )
    
    (map-set campaign-milestone-counter { campaign-id: campaign-id } { counter: u0 })
    (var-set next-campaign-id (+ campaign-id u1))
    (ok campaign-id)
  )
)

(define-public (place-preorder (campaign-id uint) (quantity uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (is-active (unwrap! (is-campaign-active campaign-id) ERR-CAMPAIGN-ENDED))
      (total-cost (* quantity (get price-per-unit campaign)))
      (existing-order (default-to
        { quantity: u0, total-paid: u0, refunded: false, fulfilled: false, preorder-height: burn-block-height }
        (get-preorder campaign-id tx-sender)
      ))
    )
    (asserts! is-active ERR-CAMPAIGN-ENDED)
    (asserts! (> quantity u0) ERR-INVALID-AMOUNT)
    
    ;; Update or create preorder
    (map-set preorders
      { campaign-id: campaign-id, customer: tx-sender }
      {
        quantity: (+ (get quantity existing-order) quantity),
        total-paid: (+ (get total-paid existing-order) total-cost),
        refunded: false,
        fulfilled: false,
        preorder-height: burn-block-height
      }
    )
    
    ;; Update campaign totals
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign {
        total-raised: (+ (get total-raised campaign) total-cost),
        total-orders: (+ (get total-orders campaign) quantity)
      })
    )
    
    (ok true)
  )
)

(define-public (add-milestone
    (campaign-id uint)
    (description (string-ascii 200))
    (funding-percentage uint)
  )
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (milestone-counter (default-to { counter: u0 } (map-get? campaign-milestone-counter { campaign-id: campaign-id })))
      (milestone-id (get counter milestone-counter))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (<= funding-percentage u100) ERR-INVALID-AMOUNT)
    
    (map-set milestones
      { campaign-id: campaign-id, milestone-id: milestone-id }
      {
        description: description,
        funding-percentage: funding-percentage,
        status: MILESTONE-PENDING,
        completion-height: u0
      }
    )
    
    (map-set campaign-milestone-counter
      { campaign-id: campaign-id }
      { counter: (+ milestone-id u1) }
    )
    
    (ok milestone-id)
  )
)

(define-public (complete-milestone (campaign-id uint) (milestone-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (milestone (unwrap! (get-milestone campaign-id milestone-id) ERR-INVALID-MILESTONE))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status milestone) MILESTONE-PENDING) ERR-MILESTONE-NOT-READY)
    
    (map-set milestones
      { campaign-id: campaign-id, milestone-id: milestone-id }
      (merge milestone {
        status: MILESTONE-COMPLETED,
        completion-height: burn-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (release-milestone-funds (campaign-id uint) (milestone-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (milestone (unwrap! (get-milestone campaign-id milestone-id) ERR-INVALID-MILESTONE))
      (total-raised (get total-raised campaign))
      (release-amount (/ (* total-raised (get funding-percentage milestone)) u100))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status milestone) MILESTONE-COMPLETED) ERR-MILESTONE-NOT-READY)
    (asserts! (>= total-raised (get funding-goal campaign)) ERR-GOAL-NOT-MET)
    
    (map-set milestones
      { campaign-id: campaign-id, milestone-id: milestone-id }
      (merge milestone { status: MILESTONE-RELEASED })
    )
    
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign {
        funds-released: (+ (get funds-released campaign) release-amount),
        status: STATUS-PRODUCTION
      })
    )
    
    (ok release-amount)
  )
)

(define-public (finalize-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (progress (unwrap! (get-campaign-progress campaign-id) ERR-INVALID-CAMPAIGN))
    )
    (asserts! (>= burn-block-height (get deadline campaign)) ERR-CAMPAIGN-ACTIVE)
    (asserts! (is-eq (get status campaign) STATUS-ACTIVE) ERR-CAMPAIGN-ENDED)
    
    (if (get is-funded progress)
      (begin
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign { status: STATUS-FUNDED })
        )
        (ok STATUS-FUNDED)
      )
      (begin
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign { status: STATUS-FAILED })
        )
        (ok STATUS-FAILED)
      )
    )
  )
)

(define-public (request-refund (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (preorder (unwrap! (get-preorder campaign-id tx-sender) ERR-NO-PREORDER))
    )
    (asserts! (is-eq (get status campaign) STATUS-FAILED) ERR-CAMPAIGN-ACTIVE)
    (asserts! (not (get refunded preorder)) ERR-ALREADY-REFUNDED)
    
    (map-set preorders
      { campaign-id: campaign-id, customer: tx-sender }
      (merge preorder { refunded: true })
    )
    
    (ok (get total-paid preorder))
  )
)

(define-public (mark-order-fulfilled (campaign-id uint) (customer principal))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
      (preorder (unwrap! (get-preorder campaign-id customer) ERR-NO-PREORDER))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get fulfilled preorder)) ERR-ALREADY-FULFILLED)
    
    (map-set preorders
      { campaign-id: campaign-id, customer: customer }
      (merge preorder { fulfilled: true })
    )
    
    (ok true)
  )
)

(define-public (cancel-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status campaign) STATUS-ACTIVE) ERR-CAMPAIGN-ENDED)
    
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { status: STATUS-CANCELLED })
    )
    
    (ok true)
  )
)

(define-public (complete-campaign (campaign-id uint))
  (let
    (
      (campaign (unwrap! (get-campaign campaign-id) ERR-INVALID-CAMPAIGN))
    )
    (asserts! (is-eq tx-sender (get designer campaign)) ERR-NOT-AUTHORIZED)
    (asserts! (or
      (is-eq (get status campaign) STATUS-PRODUCTION)
      (is-eq (get status campaign) STATUS-FUNDED)
    ) ERR-INVALID-CAMPAIGN)
    
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { status: STATUS-COMPLETED })
    )
    
    (ok true)
  )
)

;; title: designer-preorder-coordinator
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


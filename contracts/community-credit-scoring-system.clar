;; Community Credit Scoring System
;; Tracks repayment history, implements peer vouching, rewards on-time payments,
;; provides transparent credit history, and enables cross-platform portability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-user-not-found (err u202))
(define-constant err-invalid-score (err u203))
(define-constant err-already-vouched (err u204))
(define-constant err-cannot-vouch-self (err u205))
(define-constant err-insufficient-reputation (err u206))

;; Credit score tiers
(define-constant score-excellent u800)
(define-constant score-good u650)
(define-constant score-fair u500)
(define-constant score-poor u350)
(define-constant score-initial u500)

;; Reputation thresholds
(define-constant min-vouch-reputation u600)
(define-constant max-vouches-per-user u10)

;; Score adjustment factors
(define-constant on-time-payment-bonus u10)
(define-constant late-payment-penalty u15)
(define-constant default-penalty u100)
(define-constant vouch-bonus u5)

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-vouches uint u0)

;; Data Maps
(define-map credit-profiles
  { user: principal }
  {
    credit-score: uint,
    total-loans: uint,
    repaid-loans: uint,
    defaulted-loans: uint,
    on-time-payments: uint,
    late-payments: uint,
    total-vouches-received: uint,
    total-vouches-given: uint,
    reputation-score: uint,
    registered-at: uint,
    last-updated: uint
  }
)

(define-map payment-history
  { user: principal, payment-id: uint }
  {
    amount: uint,
    due-date: uint,
    paid-date: uint,
    on-time: bool,
    loan-id: uint
  }
)

(define-map vouches
  { voucher: principal, vouchee: principal }
  {
    vouched-at: uint,
    trust-level: uint,
    active: bool,
    notes: (string-ascii 200)
  }
)

(define-map credit-score-history
  { user: principal, timestamp: uint }
  {
    score: uint,
    change: int,
    reason: (string-ascii 100)
  }
)

(define-map reputation-endorsements
  { endorser: principal, endorsee: principal }
  {
    skill-area: (string-ascii 50),
    rating: uint,
    endorsed-at: uint,
    comment: (string-ascii 200)
  }
)

(define-map dispute-records
  { dispute-id: uint }
  {
    initiator: principal,
    subject: principal,
    dispute-type: (string-ascii 50),
    status: (string-ascii 20),
    created-at: uint,
    resolved-at: uint
  }
)

;; Read-only functions
(define-read-only (get-credit-profile (user principal))
  (map-get? credit-profiles { user: user })
)

(define-read-only (get-payment-record (user principal) (payment-id uint))
  (map-get? payment-history { user: user, payment-id: payment-id })
)

(define-read-only (get-vouch (voucher principal) (vouchee principal))
  (map-get? vouches { voucher: voucher, vouchee: vouchee })
)

(define-read-only (get-credit-score-at (user principal) (timestamp uint))
  (map-get? credit-score-history { user: user, timestamp: timestamp })
)

(define-read-only (get-endorsement (endorser principal) (endorsee principal))
  (map-get? reputation-endorsements { endorser: endorser, endorsee: endorsee })
)

(define-read-only (get-total-users)
  (ok (var-get total-users))
)

(define-read-only (calculate-credit-tier (score uint))
  (ok
    (if (>= score score-excellent)
      "excellent"
      (if (>= score score-good)
        "good"
        (if (>= score score-fair)
          "fair"
          "poor"
        )
      )
    )
  )
)

;; Private functions
(define-private (calculate-reputation-score 
  (on-time-payments uint) 
  (late-payments uint) 
  (defaulted-loans uint) 
  (vouches-received uint))
  (let
    (
      (base-score u500)
      (on-time-bonus (* on-time-payments u5))
      (late-penalty (* late-payments u10))
      (default-loan-penalty (* defaulted-loans u50))
      (reputation-vouch-bonus (* vouches-received u10))
    )
    (if (> (+ late-penalty default-loan-penalty) (+ base-score on-time-bonus reputation-vouch-bonus))
      u0
      (- (+ base-score on-time-bonus reputation-vouch-bonus) (+ late-penalty default-loan-penalty))
    )
  )
)

(define-private (adjust-credit-score (current-score uint) (adjustment int))
  (if (< adjustment 0)
    (if (> (to-uint (- 0 adjustment)) current-score)
      u0
      (- current-score (to-uint (- 0 adjustment)))
    )
    (let ((new-score (+ current-score (to-uint adjustment))))
      (if (> new-score u1000)
        u1000
        new-score
      )
    )
  )
)

;; Public functions
(define-public (register-user)
  (let ((user tx-sender))
    (asserts! (is-none (map-get? credit-profiles { user: user })) (err u205))
    
    (map-set credit-profiles
      { user: user }
      {
        credit-score: score-initial,
        total-loans: u0,
        repaid-loans: u0,
        defaulted-loans: u0,
        on-time-payments: u0,
        late-payments: u0,
        total-vouches-received: u0,
        total-vouches-given: u0,
        reputation-score: score-initial,
        registered-at: stacks-block-height,
        last-updated: stacks-block-height
      }
    )
    
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

(define-public (record-payment 
  (user principal) 
  (payment-id uint) 
  (amount uint) 
  (due-date uint) 
  (loan-id uint))
  (let
    (
      (profile (unwrap! (map-get? credit-profiles { user: user }) err-user-not-found))
      (is-on-time (<= stacks-block-height due-date))
      (score-adjustment (if is-on-time (to-int on-time-payment-bonus) (- 0 (to-int late-payment-penalty))))
    )
    
    ;; Record payment
    (map-set payment-history
      { user: user, payment-id: payment-id }
      {
        amount: amount,
        due-date: due-date,
        paid-date: stacks-block-height,
        on-time: is-on-time,
        loan-id: loan-id
      }
    )
    
    ;; Update credit profile
    (map-set credit-profiles
      { user: user }
      (merge profile {
        credit-score: (adjust-credit-score (get credit-score profile) score-adjustment),
        on-time-payments: (if is-on-time (+ (get on-time-payments profile) u1) (get on-time-payments profile)),
        late-payments: (if is-on-time (get late-payments profile) (+ (get late-payments profile) u1)),
        reputation-score: (calculate-reputation-score 
          (if is-on-time (+ (get on-time-payments profile) u1) (get on-time-payments profile))
          (if is-on-time (get late-payments profile) (+ (get late-payments profile) u1))
          (get defaulted-loans profile)
          (get total-vouches-received profile)
        ),
        last-updated: stacks-block-height
      })
    )
    
    ;; Record score history
    (map-set credit-score-history
      { user: user, timestamp: stacks-block-height }
      {
        score: (adjust-credit-score (get credit-score profile) score-adjustment),
        change: score-adjustment,
        reason: (if is-on-time "on-time-payment" "late-payment")
      }
    )
    
    (ok true)
  )
)

(define-public (record-loan-completion (user principal) (repaid bool))
  (let
    (
      (profile (unwrap! (map-get? credit-profiles { user: user }) err-user-not-found))
      (score-adjustment (if repaid 0 (- 0 (to-int default-penalty))))
    )
    
    (map-set credit-profiles
      { user: user }
      (merge profile {
        total-loans: (+ (get total-loans profile) u1),
        repaid-loans: (if repaid (+ (get repaid-loans profile) u1) (get repaid-loans profile)),
        defaulted-loans: (if repaid (get defaulted-loans profile) (+ (get defaulted-loans profile) u1)),
        credit-score: (adjust-credit-score (get credit-score profile) score-adjustment),
        reputation-score: (calculate-reputation-score 
          (get on-time-payments profile)
          (get late-payments profile)
          (if repaid (get defaulted-loans profile) (+ (get defaulted-loans profile) u1))
          (get total-vouches-received profile)
        ),
        last-updated: stacks-block-height
      })
    )
    
    (if (not repaid)
      (map-set credit-score-history
        { user: user, timestamp: stacks-block-height }
        {
          score: (adjust-credit-score (get credit-score profile) score-adjustment),
          change: score-adjustment,
          reason: "loan-default"
        }
      )
      true
    )
    
    (ok true)
  )
)

(define-public (vouch-for-user (vouchee principal) (trust-level uint) (notes (string-ascii 200)))
  (let
    (
      (voucher tx-sender)
      (voucher-profile (unwrap! (map-get? credit-profiles { user: voucher }) err-user-not-found))
      (vouchee-profile (unwrap! (map-get? credit-profiles { user: vouchee }) err-user-not-found))
    )
    (asserts! (not (is-eq voucher vouchee)) err-cannot-vouch-self)
    (asserts! (is-none (map-get? vouches { voucher: voucher, vouchee: vouchee })) err-already-vouched)
    (asserts! (>= (get reputation-score voucher-profile) min-vouch-reputation) err-insufficient-reputation)
    (asserts! (< (get total-vouches-given voucher-profile) max-vouches-per-user) err-insufficient-reputation)
    (asserts! (<= trust-level u100) err-invalid-score)
    
    ;; Create vouch
    (map-set vouches
      { voucher: voucher, vouchee: vouchee }
      {
        vouched-at: stacks-block-height,
        trust-level: trust-level,
        active: true,
        notes: notes
      }
    )
    
    ;; Update voucher stats
    (map-set credit-profiles
      { user: voucher }
      (merge voucher-profile {
        total-vouches-given: (+ (get total-vouches-given voucher-profile) u1)
      })
    )
    
    ;; Update vouchee stats and score
    (map-set credit-profiles
      { user: vouchee }
      (merge vouchee-profile {
        total-vouches-received: (+ (get total-vouches-received vouchee-profile) u1),
        credit-score: (adjust-credit-score (get credit-score vouchee-profile) (to-int vouch-bonus)),
        reputation-score: (calculate-reputation-score 
          (get on-time-payments vouchee-profile)
          (get late-payments vouchee-profile)
          (get defaulted-loans vouchee-profile)
          (+ (get total-vouches-received vouchee-profile) u1)
        ),
        last-updated: stacks-block-height
      })
    )
    
    (var-set total-vouches (+ (var-get total-vouches) u1))
    (ok true)
  )
)

(define-public (revoke-vouch (vouchee principal))
  (let
    (
      (voucher tx-sender)
      (vouch-info (unwrap! (map-get? vouches { voucher: voucher, vouchee: vouchee }) err-user-not-found))
      (vouchee-profile (unwrap! (map-get? credit-profiles { user: vouchee }) err-user-not-found))
    )
    (asserts! (get active vouch-info) err-not-authorized)
    
    ;; Deactivate vouch
    (map-set vouches
      { voucher: voucher, vouchee: vouchee }
      (merge vouch-info { active: false })
    )
    
    ;; Adjust vouchee score
    (map-set credit-profiles
      { user: vouchee }
      (merge vouchee-profile {
        total-vouches-received: (if (> (get total-vouches-received vouchee-profile) u0)
          (- (get total-vouches-received vouchee-profile) u1)
          u0
        ),
        credit-score: (adjust-credit-score (get credit-score vouchee-profile) (- 0 (to-int vouch-bonus))),
        last-updated: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (endorse-user 
  (endorsee principal) 
  (skill-area (string-ascii 50)) 
  (rating uint) 
  (comment (string-ascii 200)))
  (let
    (
      (endorser tx-sender)
      (endorser-profile (unwrap! (map-get? credit-profiles { user: endorser }) err-user-not-found))
    )
    (asserts! (not (is-eq endorser endorsee)) err-cannot-vouch-self)
    (asserts! (<= rating u100) err-invalid-score)
    (asserts! (>= (get reputation-score endorser-profile) min-vouch-reputation) err-insufficient-reputation)
    
    (map-set reputation-endorsements
      { endorser: endorser, endorsee: endorsee }
      {
        skill-area: skill-area,
        rating: rating,
        endorsed-at: stacks-block-height,
        comment: comment
      }
    )
    
    (ok true)
  )
)

(define-public (update-credit-score-manual (user principal) (new-score uint) (reason (string-ascii 100)))
  (let
    (
      (profile (unwrap! (map-get? credit-profiles { user: user }) err-user-not-found))
      (score-change (- (to-int new-score) (to-int (get credit-score profile))))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-score u1000) err-invalid-score)
    
    (map-set credit-profiles
      { user: user }
      (merge profile {
        credit-score: new-score,
        last-updated: stacks-block-height
      })
    )
    
    (map-set credit-score-history
      { user: user, timestamp: stacks-block-height }
      {
        score: new-score,
        change: score-change,
        reason: reason
      }
    )
    
    (ok true)
  )
)


;; title: community-credit-scoring-system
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


;; Peer-to-Peer Lending Protocol
;; Facilitates direct lending with automated interest, collateral management,
;; tiered rates, repayment schedules, and loan fractionalization

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-loan-not-found (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-collateral (err u104))
(define-constant err-loan-not-active (err u105))
(define-constant err-payment-failed (err u106))
(define-constant err-already-defaulted (err u107))
(define-constant err-invalid-credit-score (err u108))
(define-constant err-insufficient-funds (err u109))

;; Interest rate tiers (basis points)
(define-constant rate-tier-excellent u500)  ;; 5%
(define-constant rate-tier-good u800)       ;; 8%
(define-constant rate-tier-fair u1200)      ;; 12%
(define-constant rate-tier-poor u1500)      ;; 15%

;; Collateral requirements (percentage)
(define-constant collateral-tier-excellent u110)  ;; 110%
(define-constant collateral-tier-good u125)       ;; 125%
(define-constant collateral-tier-fair u150)       ;; 150%
(define-constant collateral-tier-poor u200)       ;; 200%

;; Grace period (blocks)
(define-constant grace-period-blocks u1440) ;; ~10 days

;; Data Variables
(define-data-var next-loan-id uint u1)
(define-data-var total-loans-issued uint u0)
(define-data-var total-amount-lent uint u0)
(define-data-var total-amount-repaid uint u0)

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    amount: uint,
    collateral: uint,
    interest-rate: uint,
    duration-blocks: uint,
    created-at: uint,
    due-at: uint,
    amount-repaid: uint,
    status: (string-ascii 20),
    credit-score: uint
  }
)

(define-map loan-lenders
  { loan-id: uint, lender: principal }
  {
    amount-contributed: uint,
    amount-returned: uint,
    share-percentage: uint
  }
)

(define-map collateral-deposits
  { loan-id: uint }
  {
    amount: uint,
    locked: bool,
    released-at: uint
  }
)

(define-map payment-schedule
  { loan-id: uint, payment-number: uint }
  {
    amount-due: uint,
    due-block: uint,
    paid: bool,
    paid-at: uint,
    paid-amount: uint
  }
)

(define-map borrower-stats
  { borrower: principal }
  {
    total-borrowed: uint,
    total-repaid: uint,
    active-loans: uint,
    defaulted-loans: uint,
    on-time-payments: uint,
    late-payments: uint
  }
)

(define-map lender-stats
  { lender: principal }
  {
    total-lent: uint,
    total-returned: uint,
    active-investments: uint,
    total-interest-earned: uint
  }
)

;; Read-only functions
(define-read-only (get-loan (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-loan-lender (loan-id uint) (lender principal))
  (map-get? loan-lenders { loan-id: loan-id, lender: lender })
)

(define-read-only (get-collateral (loan-id uint))
  (map-get? collateral-deposits { loan-id: loan-id })
)

(define-read-only (get-payment-info (loan-id uint) (payment-number uint))
  (map-get? payment-schedule { loan-id: loan-id, payment-number: payment-number })
)

(define-read-only (get-borrower-stats (borrower principal))
  (map-get? borrower-stats { borrower: borrower })
)

(define-read-only (get-lender-stats (lender principal))
  (map-get? lender-stats { lender: lender })
)

(define-read-only (get-next-loan-id)
  (ok (var-get next-loan-id))
)

(define-read-only (get-total-loans)
  (ok (var-get total-loans-issued))
)

(define-read-only (calculate-interest-rate (credit-score uint))
  (ok
    (if (>= credit-score u800)
      rate-tier-excellent
      (if (>= credit-score u650)
        rate-tier-good
        (if (>= credit-score u500)
          rate-tier-fair
          rate-tier-poor
        )
      )
    )
  )
)

(define-read-only (calculate-collateral-requirement (credit-score uint))
  (ok
    (if (>= credit-score u800)
      collateral-tier-excellent
      (if (>= credit-score u650)
        collateral-tier-good
        (if (>= credit-score u500)
          collateral-tier-fair
          collateral-tier-poor
        )
      )
    )
  )
)

;; Private functions
(define-private (is-loan-owner (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan (is-eq tx-sender (get borrower loan))
    false
  )
)

(define-private (calculate-total-repayment (amount uint) (interest-rate uint))
  (+ amount (/ (* amount interest-rate) u10000))
)

;; Public functions
(define-public (create-loan-request 
  (amount uint) 
  (collateral uint) 
  (credit-score uint) 
  (duration-blocks uint))
  (let
    (
      (loan-id (var-get next-loan-id))
      (interest-rate (unwrap! (calculate-interest-rate credit-score) err-invalid-credit-score))
      (required-collateral (unwrap! (calculate-collateral-requirement credit-score) err-invalid-credit-score))
      (min-collateral (/ (* amount required-collateral) u100))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= collateral min-collateral) err-insufficient-collateral)
    (asserts! (> duration-blocks u0) err-invalid-amount)
    
    ;; Create loan
    (map-set loans
      { loan-id: loan-id }
      {
        borrower: tx-sender,
        amount: amount,
        collateral: collateral,
        interest-rate: interest-rate,
        duration-blocks: duration-blocks,
        created-at: stacks-block-height,
        due-at: (+ stacks-block-height duration-blocks),
        amount-repaid: u0,
        status: "pending",
        credit-score: credit-score
      }
    )
    
    ;; Lock collateral
    (map-set collateral-deposits
      { loan-id: loan-id }
      {
        amount: collateral,
        locked: true,
        released-at: u0
      }
    )
    
    ;; Update stats
    (match (map-get? borrower-stats { borrower: tx-sender })
      stats
      (map-set borrower-stats
        { borrower: tx-sender }
        (merge stats { total-borrowed: (+ (get total-borrowed stats) amount) })
      )
      (map-set borrower-stats
        { borrower: tx-sender }
        {
          total-borrowed: amount,
          total-repaid: u0,
          active-loans: u0,
          defaulted-loans: u0,
          on-time-payments: u0,
          late-payments: u0
        }
      )
    )
    
    (var-set next-loan-id (+ loan-id u1))
    (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
    (ok loan-id)
  )
)

(define-public (fund-loan (loan-id uint) (contribution uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-loan-not-found))
      (remaining (- (get amount loan) (get amount-repaid loan)))
    )
    (asserts! (is-eq (get status loan) "pending") err-loan-not-active)
    (asserts! (> contribution u0) err-invalid-amount)
    (asserts! (<= contribution remaining) err-invalid-amount)
    
    ;; Record lender contribution
    (match (map-get? loan-lenders { loan-id: loan-id, lender: tx-sender })
      existing
      (map-set loan-lenders
        { loan-id: loan-id, lender: tx-sender }
        (merge existing {
          amount-contributed: (+ (get amount-contributed existing) contribution)
        })
      )
      (map-set loan-lenders
        { loan-id: loan-id, lender: tx-sender }
        {
          amount-contributed: contribution,
          amount-returned: u0,
          share-percentage: (/ (* contribution u100) (get amount loan))
        }
      )
    )
    
    ;; Update lender stats
    (match (map-get? lender-stats { lender: tx-sender })
      stats
      (map-set lender-stats
        { lender: tx-sender }
        (merge stats {
          total-lent: (+ (get total-lent stats) contribution),
          active-investments: (+ (get active-investments stats) u1)
        })
      )
      (map-set lender-stats
        { lender: tx-sender }
        {
          total-lent: contribution,
          total-returned: u0,
          active-investments: u1,
          total-interest-earned: u0
        }
      )
    )
    
    ;; Activate loan if fully funded
    (if (>= (+ contribution (get amount-repaid loan)) (get amount loan))
      (begin
        (map-set loans
          { loan-id: loan-id }
          (merge loan { status: "active" })
        )
        (var-set total-amount-lent (+ (var-get total-amount-lent) (get amount loan)))
        (ok true)
      )
      (ok true)
    )
  )
)

(define-public (make-payment (loan-id uint) (payment-amount uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-loan-not-found))
      (total-due (calculate-total-repayment (get amount loan) (get interest-rate loan)))
      (remaining (- total-due (get amount-repaid loan)))
    )
    (asserts! (is-loan-owner loan-id) err-not-authorized)
    (asserts! (is-eq (get status loan) "active") err-loan-not-active)
    (asserts! (> payment-amount u0) err-invalid-amount)
    (asserts! (<= payment-amount remaining) err-invalid-amount)
    
    ;; Update loan
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        amount-repaid: (+ (get amount-repaid loan) payment-amount),
        status: (if (>= (+ (get amount-repaid loan) payment-amount) total-due)
          "repaid"
          "active"
        )
      })
    )
    
    ;; Update borrower stats
    (unwrap! 
      (match (map-get? borrower-stats { borrower: tx-sender })
        stats
        (begin
          (map-set borrower-stats
            { borrower: tx-sender }
            (merge stats {
              total-repaid: (+ (get total-repaid stats) payment-amount),
              on-time-payments: (if (<= stacks-block-height (get due-at loan))
                (+ (get on-time-payments stats) u1)
                (get on-time-payments stats)
              ),
              late-payments: (if (> stacks-block-height (get due-at loan))
                (+ (get late-payments stats) u1)
                (get late-payments stats)
              )
            })
          )
          (ok true)
        )
        err-loan-not-found
      )
      err-loan-not-found
    )
    
    (var-set total-amount-repaid (+ (var-get total-amount-repaid) payment-amount))
    (ok true)
  )
)

(define-public (mark-default (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-loan-not-found))
    )
    (asserts! (is-eq (get status loan) "active") err-loan-not-active)
    (asserts! (> stacks-block-height (+ (get due-at loan) grace-period-blocks)) err-not-authorized)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: "defaulted" })
    )
    
    ;; Update borrower stats
    (unwrap!
      (match (map-get? borrower-stats { borrower: (get borrower loan) })
        stats
        (begin
          (map-set borrower-stats
            { borrower: (get borrower loan) }
            (merge stats { defaulted-loans: (+ (get defaulted-loans stats) u1) })
          )
          (ok true)
        )
        err-loan-not-found
      )
      err-loan-not-found
    )
    
    (ok true)
  )
)

(define-public (release-collateral (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) err-loan-not-found))
      (collateral-info (unwrap! (map-get? collateral-deposits { loan-id: loan-id }) err-loan-not-found))
    )
    (asserts! (is-loan-owner loan-id) err-not-authorized)
    (asserts! (is-eq (get status loan) "repaid") err-loan-not-active)
    (asserts! (get locked collateral-info) err-loan-not-found)
    
    (map-set collateral-deposits
      { loan-id: loan-id }
      (merge collateral-info {
        locked: false,
        released-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)


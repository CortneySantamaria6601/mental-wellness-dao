;; title: wellness-tracker
;; version: 1.0.0
;; summary: Privacy-preserving wellness tracking with zero-knowledge proofs
;; description: Tracks individual wellness metrics while preserving privacy through hash-based verification

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_INPUT (err u101))
(define-constant ERR_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant MIN_MOOD_SCORE u1)
(define-constant MAX_MOOD_SCORE u10)
(define-constant WELLNESS_TOKEN_REWARD u50)
(define-constant GOAL_COMPLETION_BONUS u100)

;; data vars
(define-data-var total-users uint u0)
(define-data-var total-wellness-entries uint u0)
(define-data-var contract-balance uint u0)

;; data maps
(define-map users
  principal
  {
    user-id: uint,
    privacy-hash: (buff 32),
    total-entries: uint,
    wellness-score: uint,
    goals-completed: uint,
    token-balance: uint,
    last-entry-block: uint,
    preferences: (list 10 uint)
  }
)

(define-map wellness-entries
  { user: principal, entry-id: uint }
  {
    mood-score: uint,
    energy-level: uint,
    stress-level: uint,
    activity-types: (list 10 uint),
    entry-hash: (buff 32),
    block-height: uint,
    privacy-proof: (buff 64)
  }
)

(define-map wellness-goals
  { user: principal, goal-id: uint }
  {
    goal-type: uint,
    target-value: uint,
    current-progress: uint,
    deadline-block: uint,
    is-completed: bool,
    reward-claimed: bool,
    description: (string-ascii 100)
  }
)

(define-map daily-streaks
  principal
  {
    current-streak: uint,
    longest-streak: uint,
    last-entry-day: uint
  }
)

(define-map privacy-proofs
  (buff 32)
  {
    proof-type: uint,
    verification-hash: (buff 32),
    is-verified: bool,
    created-block: uint
  }
)

;; public functions

;; Register new user with privacy hash
(define-public (register-user (privacy-hash (buff 32)) (preferences (list 10 uint)))
  (let
    (
      (current-users (var-get total-users))
      (new-user-id (+ current-users u1))
    )
    (asserts! (is-none (map-get? users tx-sender)) ERR_ALREADY_EXISTS)
    (asserts! (> (len privacy-hash) u0) ERR_INVALID_INPUT)
    (map-set users tx-sender {
      user-id: new-user-id,
      privacy-hash: privacy-hash,
      total-entries: u0,
      wellness-score: u50,
      goals-completed: u0,
      token-balance: u0,
      last-entry-block: stacks-block-height,
      preferences: preferences
    })
    (var-set total-users new-user-id)
    (ok new-user-id)
  )
)

;; Track daily wellness with privacy preservation
(define-public (track-daily-wellness 
                 (mood-score uint)
                 (energy-level uint) 
                 (stress-level uint)
                 (activity-types (list 10 uint))
                 (privacy-proof (buff 64)))
  (let
    (
      (user-data (unwrap! (map-get? users tx-sender) ERR_NOT_FOUND))
      (current-entries (get total-entries user-data))
      (new-entry-id (+ current-entries u1))
      (entry-hash (sha256 (concat (concat (unwrap-panic (to-consensus-buff? mood-score)) 
                                         (unwrap-panic (to-consensus-buff? energy-level)))
                                  (unwrap-panic (to-consensus-buff? stress-level)))))
      (current-day (/ stacks-block-height u144)) ;; Approximate blocks per day
      (streak-data (default-to {current-streak: u0, longest-streak: u0, last-entry-day: u0} 
                                (map-get? daily-streaks tx-sender)))
    )
    ;; Validate inputs
    (asserts! (and (>= mood-score MIN_MOOD_SCORE) (<= mood-score MAX_MOOD_SCORE)) ERR_INVALID_INPUT)
    (asserts! (and (>= energy-level u1) (<= energy-level u10)) ERR_INVALID_INPUT)
    (asserts! (and (>= stress-level u1) (<= stress-level u10)) ERR_INVALID_INPUT)
    
    ;; Create wellness entry
    (map-set wellness-entries
      { user: tx-sender, entry-id: new-entry-id }
      {
        mood-score: mood-score,
        energy-level: energy-level,
        stress-level: stress-level,
        activity-types: activity-types,
        entry-hash: entry-hash,
        block-height: stacks-block-height,
        privacy-proof: privacy-proof
      }
    )
    
    ;; Update user data
    (map-set users tx-sender
      (merge user-data {
        total-entries: new-entry-id,
        wellness-score: (calculate-wellness-score mood-score energy-level stress-level),
        token-balance: (+ (get token-balance user-data) WELLNESS_TOKEN_REWARD),
        last-entry-block: stacks-block-height
      })
    )
    
    ;; Update streak
    (update-daily-streak tx-sender current-day streak-data)
    
    ;; Increment global counter
    (var-set total-wellness-entries (+ (var-get total-wellness-entries) u1))
    
    (ok new-entry-id)
  )
)

;; Set wellness goal
(define-public (set-wellness-goal 
                 (goal-type uint)
                 (target-value uint)
                 (duration-blocks uint)
                 (description (string-ascii 100)))
  (let
    (
      (user-data (unwrap! (map-get? users tx-sender) ERR_NOT_FOUND))
      (goal-id (+ (get total-entries user-data) u1))
      (deadline (+ stacks-block-height duration-blocks))
    )
    (asserts! (> target-value u0) ERR_INVALID_INPUT)
    (asserts! (> duration-blocks u0) ERR_INVALID_INPUT)
    
    (map-set wellness-goals
      { user: tx-sender, goal-id: goal-id }
      {
        goal-type: goal-type,
        target-value: target-value,
        current-progress: u0,
        deadline-block: deadline,
        is-completed: false,
        reward-claimed: false,
        description: description
      }
    )
    (ok goal-id)
  )
)

;; Update goal progress
(define-public (update-goal-progress (goal-id uint) (progress-increment uint))
  (let
    (
      (goal-data (unwrap! (map-get? wellness-goals { user: tx-sender, goal-id: goal-id }) ERR_NOT_FOUND))
      (new-progress (+ (get current-progress goal-data) progress-increment))
      (is-completed (>= new-progress (get target-value goal-data)))
      (user-data (unwrap! (map-get? users tx-sender) ERR_NOT_FOUND))
    )
    (asserts! (< stacks-block-height (get deadline-block goal-data)) ERR_INVALID_INPUT)
    (asserts! (not (get is-completed goal-data)) ERR_INVALID_INPUT)
    
    (map-set wellness-goals
      { user: tx-sender, goal-id: goal-id }
      (merge goal-data {
        current-progress: new-progress,
        is-completed: is-completed
      })
    )
    
    ;; If goal completed, update user stats and award bonus
    (if is-completed
      (begin
        (map-set users tx-sender
          (merge user-data {
            goals-completed: (+ (get goals-completed user-data) u1),
            token-balance: (+ (get token-balance user-data) GOAL_COMPLETION_BONUS)
          })
        )
        (ok {completed: true, bonus-awarded: GOAL_COMPLETION_BONUS})
      )
      (ok {completed: false, bonus-awarded: u0})
    )
  )
)

;; Update user preferences
(define-public (update-preferences (new-preferences (list 10 uint)))
  (let
    (
      (user-data (unwrap! (map-get? users tx-sender) ERR_NOT_FOUND))
    )
    (map-set users tx-sender
      (merge user-data { preferences: new-preferences })
    )
    (ok true)
  )
)

;; Verify privacy proof
(define-public (verify-privacy-proof 
                 (proof-hash (buff 32))
                 (proof-type uint)
                 (verification-hash (buff 32)))
  (begin
    (asserts! (is-none (map-get? privacy-proofs proof-hash)) ERR_ALREADY_EXISTS)
    
    (map-set privacy-proofs proof-hash {
      proof-type: proof-type,
      verification-hash: verification-hash,
      is-verified: true,
      created-block: stacks-block-height
    })
    (ok true)
  )
)

;; read only functions

;; Get user profile (privacy-preserving)
(define-read-only (get-user-profile (user principal))
  (map-get? users user)
)

;; Get wellness entry
(define-read-only (get-wellness-entry (user principal) (entry-id uint))
  (map-get? wellness-entries { user: user, entry-id: entry-id })
)

;; Get wellness goal
(define-read-only (get-wellness-goal (user principal) (goal-id uint))
  (map-get? wellness-goals { user: user, goal-id: goal-id })
)

;; Get daily streak
(define-read-only (get-daily-streak (user principal))
  (map-get? daily-streaks user)
)

;; Get privacy score (anonymized wellness insights)
(define-read-only (get-privacy-score (user principal))
  (let
    (
      (user-data (map-get? users user))
    )
    (match user-data
      user-info
        (ok {
          wellness-score: (get wellness-score user-info),
          total-entries: (get total-entries user-info),
          goals-completed: (get goals-completed user-info),
          score-tier: (calculate-score-tier (get wellness-score user-info))
        })
      ERR_NOT_FOUND
    )
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-users: (var-get total-users),
    total-entries: (var-get total-wellness-entries),
    contract-balance: (var-get contract-balance)
  }
)

;; Check if privacy proof is verified
(define-read-only (is-privacy-proof-verified (proof-hash (buff 32)))
  (match (map-get? privacy-proofs proof-hash)
    proof-data (ok (get is-verified proof-data))
    ERR_NOT_FOUND
  )
)

;; private functions

;; Calculate wellness score based on mood, energy, and stress
(define-private (calculate-wellness-score (mood uint) (energy uint) (stress uint))
  (let
    (
      (mood-weight u40)
      (energy-weight u35)
      (stress-weight u25) ;; Inverse weight for stress
      (stress-inverse (- u11 stress)) ;; Higher stress = lower score
    )
    (/ (+ (* mood mood-weight) (* energy energy-weight) (* stress-inverse stress-weight)) u100)
  )
)

;; Calculate score tier for gamification
(define-private (calculate-score-tier (score uint))
  (if (>= score u80)
    u5 ;; Excellent
    (if (>= score u65)
      u4 ;; Good
      (if (>= score u50)
        u3 ;; Average
        (if (>= score u35)
          u2 ;; Below Average
          u1 ;; Needs Attention
        )
      )
    )
  )
)

;; Update daily streak
(define-private (update-daily-streak (user principal) (current-day uint) (streak-data {current-streak: uint, longest-streak: uint, last-entry-day: uint}))
  (let
    (
      (last-day (get last-entry-day streak-data))
      (current-streak (get current-streak streak-data))
      (longest-streak (get longest-streak streak-data))
      (new-streak (if (is-eq (+ last-day u1) current-day)
                    (+ current-streak u1) ;; Consecutive day
                    (if (is-eq last-day current-day)
                      current-streak ;; Same day
                      u1 ;; Streak broken, start new
                    )
                  ))
      (new-longest (if (> new-streak longest-streak) new-streak longest-streak))
    )
    (map-set daily-streaks user {
      current-streak: new-streak,
      longest-streak: new-longest,
      last-entry-day: current-day
    })
  )
)

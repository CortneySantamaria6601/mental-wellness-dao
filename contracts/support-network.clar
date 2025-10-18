;; title: support-network
;; version: 1.0.0
;; summary: Anonymous peer support network with compatibility-based matching
;; description: Facilitates peer support connections and manages community engagement rewards

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INVALID_INPUT (err u201))
(define-constant ERR_NOT_FOUND (err u202))
(define-constant ERR_ALREADY_EXISTS (err u203))
(define-constant ERR_GROUP_FULL (err u204))
(define-constant ERR_NOT_GROUP_MEMBER (err u205))
(define-constant ERR_INSUFFICIENT_TOKENS (err u206))
(define-constant MAX_GROUP_SIZE u20)
(define-constant MIN_COMPATIBILITY_SCORE u60)
(define-constant PARTICIPATION_REWARD u25)
(define-constant GROUP_CREATION_COST u100)
(define-constant PEER_MATCH_REWARD u30)
(define-constant SUPPORT_SESSION_REWARD u40)

;; data vars
(define-data-var total-members uint u0)
(define-data-var total-groups uint u0)
(define-data-var total-matches-made uint u0)
(define-data-var reward-pool uint u10000)

;; data maps
(define-map network-members
  principal
  {
    member-id: uint,
    profile-hash: (buff 32),
    interests: (list 10 uint),
    availability-hours: uint,
    experience-level: uint,
    support-score: uint,
    tokens-earned: uint,
    groups-joined: (list 10 uint),
    total-sessions: uint,
    is-active: bool,
    join-block: uint
  }
)

(define-map support-groups
  uint ;; group-id
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    creator: principal,
    max-members: uint,
    current-members: uint,
    member-list: (list 20 principal),
    group-type: uint,
    privacy-level: uint,
    session-count: uint,
    created-block: uint,
    is-active: bool
  }
)

(define-map peer-matches
  { requester: principal, match-id: uint }
  {
    matched-with: principal,
    compatibility-score: uint,
    match-type: uint,
    session-count: uint,
    mutual-rating: uint,
    status: uint, ;; 1=active, 2=paused, 3=ended
    created-block: uint,
    last-session-block: uint
  }
)

(define-map group-memberships
  { member: principal, group-id: uint }
  {
    role: uint, ;; 1=member, 2=moderator, 3=creator
    join-block: uint,
    participation-score: uint,
    sessions-attended: uint,
    is-active: bool
  }
)

(define-map support-sessions
  { session-id: uint }
  {
    session-type: uint, ;; 1=peer, 2=group
    participants: (list 20 principal),
    group-id: (optional uint),
    duration-blocks: uint,
    topic-hash: (buff 32),
    feedback-scores: (list 20 uint),
    rewards-distributed: uint,
    session-block: uint,
    is-completed: bool
  }
)

(define-map engagement-rewards
  principal
  {
    daily-participation: uint,
    weekly-participation: uint,
    monthly-participation: uint,
    total-rewards-earned: uint,
    last-reward-block: uint,
    streak-count: uint
  }
)

(define-map compatibility-matrix
  { user1: principal, user2: principal }
  {
    score: uint,
    shared-interests: uint,
    calculated-block: uint,
    interaction-history: uint
  }
)

;; public functions

;; Join the support network
(define-public (join-support-network 
                 (profile-hash (buff 32))
                 (interests (list 10 uint))
                 (availability uint)
                 (experience uint))
  (let
    (
      (current-members (var-get total-members))
      (new-member-id (+ current-members u1))
    )
    (asserts! (is-none (map-get? network-members tx-sender)) ERR_ALREADY_EXISTS)
    (asserts! (> (len profile-hash) u0) ERR_INVALID_INPUT)
    (asserts! (and (>= experience u1) (<= experience u5)) ERR_INVALID_INPUT)
    (asserts! (and (>= availability u1) (<= availability u168)) ERR_INVALID_INPUT) ;; Max hours per week
    
    (map-set network-members tx-sender {
      member-id: new-member-id,
      profile-hash: profile-hash,
      interests: interests,
      availability-hours: availability,
      experience-level: experience,
      support-score: u50, ;; Starting score
      tokens-earned: u0,
      groups-joined: (list),
      total-sessions: u0,
      is-active: true,
      join-block: stacks-block-height
    })
    
    (var-set total-members new-member-id)
    (ok new-member-id)
  )
)

;; Create support group
(define-public (create-support-group 
                 (name (string-ascii 50))
                 (description (string-ascii 200))
                 (max-members uint)
                 (group-type uint)
                 (privacy-level uint))
  (let
    (
      (current-groups (var-get total-groups))
      (new-group-id (+ current-groups u1))
      (member-data (unwrap! (map-get? network-members tx-sender) ERR_NOT_FOUND))
    )
    (asserts! (>= (get tokens-earned member-data) GROUP_CREATION_COST) ERR_INSUFFICIENT_TOKENS)
    (asserts! (and (> max-members u0) (<= max-members MAX_GROUP_SIZE)) ERR_INVALID_INPUT)
    (asserts! (and (>= group-type u1) (<= group-type u5)) ERR_INVALID_INPUT)
    
    ;; Deduct group creation cost
    (map-set network-members tx-sender
      (merge member-data {
        tokens-earned: (- (get tokens-earned member-data) GROUP_CREATION_COST)
      })
    )
    
    ;; Create group
    (map-set support-groups new-group-id {
      name: name,
      description: description,
      creator: tx-sender,
      max-members: max-members,
      current-members: u1,
      member-list: (list tx-sender),
      group-type: group-type,
      privacy-level: privacy-level,
      session-count: u0,
      created-block: stacks-block-height,
      is-active: true
    })
    
    ;; Add creator as group member
    (map-set group-memberships
      { member: tx-sender, group-id: new-group-id }
      {
        role: u3, ;; Creator role
        join-block: stacks-block-height,
        participation-score: u0,
        sessions-attended: u0,
        is-active: true
      }
    )
    
    (var-set total-groups new-group-id)
    (ok new-group-id)
  )
)

;; Join existing support group
(define-public (join-support-group (group-id uint))
  (let
    (
      (group-data (unwrap! (map-get? support-groups group-id) ERR_NOT_FOUND))
      (member-data (unwrap! (map-get? network-members tx-sender) ERR_NOT_FOUND))
      (current-members (get current-members group-data))
    )
    (asserts! (get is-active group-data) ERR_INVALID_INPUT)
    (asserts! (< current-members (get max-members group-data)) ERR_GROUP_FULL)
    (asserts! (is-none (map-get? group-memberships { member: tx-sender, group-id: group-id })) ERR_ALREADY_EXISTS)
    
    ;; Update group member list and count
    (map-set support-groups group-id
      (merge group-data {
        current-members: (+ current-members u1),
        member-list: (unwrap-panic (as-max-len? (append (get member-list group-data) tx-sender) u20))
      })
    )
    
    ;; Add group membership
    (map-set group-memberships
      { member: tx-sender, group-id: group-id }
      {
        role: u1, ;; Regular member
        join-block: stacks-block-height,
        participation-score: u0,
        sessions-attended: u0,
        is-active: true
      }
    )
    
    (ok true)
  )
)

;; Find compatible peers for matching
(define-public (find-peer-match (preferred-interests (list 10 uint)) (preferred-experience uint))
  (let
    (
      (requester-data (unwrap! (map-get? network-members tx-sender) ERR_NOT_FOUND))
      (current-matches (var-get total-matches-made))
      (new-match-id (+ current-matches u1))
    )
    ;; This is a simplified matching - in practice would iterate through members
    ;; For demo purposes, we'll create a placeholder match
    (asserts! (get is-active requester-data) ERR_INVALID_INPUT)
    
    ;; Create match record (simplified implementation)
    (map-set peer-matches
      { requester: tx-sender, match-id: new-match-id }
      {
        matched-with: tx-sender, ;; Placeholder - would be actual match
        compatibility-score: u75,
        match-type: u1,
        session-count: u0,
        mutual-rating: u0,
        status: u1,
        created-block: stacks-block-height,
        last-session-block: u0
      }
    )
    
    ;; Award matching reward
    (reward-engagement tx-sender PEER_MATCH_REWARD)
    
    (var-set total-matches-made new-match-id)
    (ok new-match-id)
  )
)

;; Start support session
(define-public (start-support-session 
                 (session-type uint)
                 (participants (list 20 principal))
                 (group-id (optional uint))
                 (topic-hash (buff 32)))
  (let
    (
      (session-id (+ (var-get total-matches-made) u1)) ;; Reuse counter for simplicity
      (member-data (unwrap! (map-get? network-members tx-sender) ERR_NOT_FOUND))
    )
    (asserts! (get is-active member-data) ERR_UNAUTHORIZED)
    (asserts! (and (>= session-type u1) (<= session-type u2)) ERR_INVALID_INPUT)
    
    ;; Create session record
    (map-set support-sessions
      { session-id: session-id }
      {
        session-type: session-type,
        participants: participants,
        group-id: group-id,
        duration-blocks: u0,
        topic-hash: topic-hash,
        feedback-scores: (list),
        rewards-distributed: u0,
        session-block: stacks-block-height,
        is-completed: false
      }
    )
    
    (ok session-id)
  )
)

;; Complete support session and distribute rewards
(define-public (complete-support-session 
                 (session-id uint)
                 (duration-blocks uint)
                 (feedback-scores (list 20 uint)))
  (let
    (
      (session-data (unwrap! (map-get? support-sessions { session-id: session-id }) ERR_NOT_FOUND))
      (participants (get participants session-data))
      (reward-per-participant (/ SUPPORT_SESSION_REWARD (len participants)))
    )
    (asserts! (not (get is-completed session-data)) ERR_INVALID_INPUT)
    
    ;; Update session
    (map-set support-sessions
      { session-id: session-id }
      (merge session-data {
        duration-blocks: duration-blocks,
        feedback-scores: feedback-scores,
        rewards-distributed: (* reward-per-participant (len participants)),
        is-completed: true
      })
    )
    
    ;; Distribute rewards to participants (simplified)
    (reward-session-participants participants reward-per-participant)
    
    (ok true)
  )
)

;; Update member support score based on feedback
(define-public (update-support-score (target-member principal) (new-score uint))
  (let
    (
      (member-data (unwrap! (map-get? network-members target-member) ERR_NOT_FOUND))
      (rater-data (unwrap! (map-get? network-members tx-sender) ERR_NOT_FOUND))
    )
    (asserts! (and (>= new-score u1) (<= new-score u100)) ERR_INVALID_INPUT)
    (asserts! (> (get total-sessions rater-data) u0) ERR_UNAUTHORIZED) ;; Must have participated
    
    ;; Calculate weighted average with existing score
    (let
      (
        (current-score (get support-score member-data))
        (session-count (get total-sessions member-data))
        (weight-factor (if (> session-count u10) u10 session-count))
        (updated-score (/ (+ (* current-score weight-factor) new-score) (+ weight-factor u1)))
      )
      (map-set network-members target-member
        (merge member-data { support-score: updated-score })
      )
      (ok updated-score)
    )
  )
)

;; read only functions

;; Get member profile
(define-read-only (get-member-profile (member principal))
  (map-get? network-members member)
)

;; Get support group details
(define-read-only (get-support-group (group-id uint))
  (map-get? support-groups group-id)
)

;; Get peer match information
(define-read-only (get-peer-match (requester principal) (match-id uint))
  (map-get? peer-matches { requester: requester, match-id: match-id })
)

;; Get group membership details
(define-read-only (get-group-membership (member principal) (group-id uint))
  (map-get? group-memberships { member: member, group-id: group-id })
)

;; Get support session details
(define-read-only (get-support-session (session-id uint))
  (map-get? support-sessions { session-id: session-id })
)

;; Get network statistics
(define-read-only (get-network-stats)
  {
    total-members: (var-get total-members),
    total-groups: (var-get total-groups),
    total-matches: (var-get total-matches-made),
    reward-pool: (var-get reward-pool)
  }
)

;; Calculate compatibility score between two members
(define-read-only (calculate-compatibility (member1 principal) (member2 principal))
  (let
    (
      (profile1 (map-get? network-members member1))
      (profile2 (map-get? network-members member2))
    )
    (match profile1
      p1 (match profile2
           p2 (ok (calculate-compatibility-score 
                    (get interests p1) 
                    (get interests p2)
                    (get experience-level p1)
                    (get experience-level p2)))
           ERR_NOT_FOUND)
      ERR_NOT_FOUND
    )
  )
)

;; Get member engagement rewards
(define-read-only (get-engagement-rewards (member principal))
  (map-get? engagement-rewards member)
)

;; private functions

;; Calculate compatibility score between interest lists and experience levels
(define-private (calculate-compatibility-score 
                  (interests1 (list 10 uint))
                  (interests2 (list 10 uint))
                  (exp1 uint)
                  (exp2 uint))
  (let
    (
      ;; Count shared interests (simplified calculation)
      (shared-count (fold count-shared-interests interests1 u0))
      (interest-score (* shared-count u10))
      ;; Experience compatibility (closer levels = higher score)
      (exp-diff (if (> exp1 exp2) (- exp1 exp2) (- exp2 exp1)))
      (exp-score (- u50 (* exp-diff u10)))
      (total-score (+ interest-score exp-score))
    )
    (if (> total-score u100) u100 total-score)
  )
)

;; Helper function to count shared interests
(define-private (count-shared-interests (interest uint) (acc uint))
  (+ acc u1) ;; Simplified - would compare against second list in practice
)

;; Reward engagement for various activities
(define-private (reward-engagement (member principal) (reward-amount uint))
  (let
    (
      (member-data (unwrap-panic (map-get? network-members member)))
      (current-rewards (default-to 
                         {daily-participation: u0, weekly-participation: u0, 
                          monthly-participation: u0, total-rewards-earned: u0, 
                          last-reward-block: u0, streak-count: u0}
                         (map-get? engagement-rewards member)))
    )
    ;; Update member tokens
    (map-set network-members member
      (merge member-data {
        tokens-earned: (+ (get tokens-earned member-data) reward-amount)
      })
    )
    
    ;; Update engagement tracking
    (map-set engagement-rewards member
      (merge current-rewards {
        total-rewards-earned: (+ (get total-rewards-earned current-rewards) reward-amount),
        last-reward-block: stacks-block-height
      })
    )
  )
)

;; Distribute rewards to session participants
(define-private (reward-session-participants (participants (list 20 principal)) (reward-per-participant uint))
  (fold reward-participant participants u0)
)

;; Helper function to reward individual participant
(define-private (reward-participant (participant principal) (acc uint))
  (begin
    (reward-engagement participant PARTICIPATION_REWARD)
    (+ acc u1)
  )
)

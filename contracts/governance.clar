;; title: SchoolDAO Governance Contract
;; version: 1.0.0
;; summary: Democratic governance system for school decision-making
;; description: Handles proposal creation, voting, and execution for school community decisions

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_VOTED (err u102))
(define-constant ERR_VOTING_CLOSED (err u103))
(define-constant ERR_VOTING_NOT_STARTED (err u104))
(define-constant ERR_INVALID_PROPOSAL (err u105))
(define-constant ERR_NOT_MEMBER (err u106))
(define-constant ERR_INSUFFICIENT_QUORUM (err u107))
(define-constant ERR_PROPOSAL_EXECUTED (err u108))
(define-constant ERR_INVALID_VOTING_PERIOD (err u109))

;; Proposal status constants
(define-constant PROPOSAL_STATUS_PENDING u1)
(define-constant PROPOSAL_STATUS_ACTIVE u2)
(define-constant PROPOSAL_STATUS_PASSED u3)
(define-constant PROPOSAL_STATUS_REJECTED u4)
(define-constant PROPOSAL_STATUS_EXECUTED u5)
(define-constant PROPOSAL_STATUS_CANCELLED u6)

;; Proposal type constants
(define-constant PROPOSAL_TYPE_POLICY u1)
(define-constant PROPOSAL_TYPE_BUDGET u2)
(define-constant PROPOSAL_TYPE_CURRICULUM u3)
(define-constant PROPOSAL_TYPE_INFRASTRUCTURE u4)
(define-constant PROPOSAL_TYPE_STAFF u5)
(define-constant PROPOSAL_TYPE_EVENT u6)

;; Voting configuration
(define-constant MIN_VOTING_PERIOD u144)      ;; 24 hours in blocks (~10 min blocks)
(define-constant MAX_VOTING_PERIOD u4320)     ;; 30 days in blocks
(define-constant QUORUM_PERCENTAGE u20)       ;; 20% minimum participation
(define-constant SIMPLE_MAJORITY_THRESHOLD u50)   ;; 50% + 1
(define-constant SUPERMAJORITY_THRESHOLD u60)     ;; 60% for major decisions

;; Data variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var governance-active bool true)
(define-data-var proposal-submission-fee uint u0)

;; Proposal structure
(define-map proposals uint {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: uint,
    voting-start: uint,
    voting-end: uint,
    votes-for: uint,
    votes-against: uint,
    votes-abstain: uint,
    total-votes: uint,
    status: uint,
    requires-supermajority: bool,
    execution-data: (optional (string-ascii 200)),
    created-at: uint
})

;; Individual vote records
(define-map votes { proposal-id: uint, voter: principal } {
    vote-type: uint,  ;; 1=for, 2=against, 3=abstain
    vote-weight: uint,
    comment: (string-ascii 200),
    voted-at: uint
})

;; Member voting power and participation
(define-map member-voting-power principal {
    base-power: uint,
    participation-bonus: uint,
    total-proposals-voted: uint,
    reputation-score: uint,
    last-activity: uint
})

;; Proposal categories and settings
(define-map proposal-type-settings uint {
    name: (string-ascii 50),
    requires-supermajority: bool,
    min-voting-period: uint,
    description: (string-ascii 200)
})

;; Voting delegation (optional feature)
(define-map delegations { delegator: principal, proposal-id: uint } principal)

;; Administrative members with special privileges
(define-map admin-members principal bool)

;; Initialize the contract with default proposal types
(begin
    (map-set admin-members CONTRACT_OWNER true)
    (map-set proposal-type-settings PROPOSAL_TYPE_POLICY {
        name: "Policy Change",
        requires-supermajority: false,
        min-voting-period: MIN_VOTING_PERIOD,
        description: "Changes to school policies and procedures"
    })
    (map-set proposal-type-settings PROPOSAL_TYPE_BUDGET {
        name: "Budget Allocation",
        requires-supermajority: true,
        min-voting-period: u288,  ;; 48 hours
        description: "Decisions on school budget and spending"
    })
    (map-set proposal-type-settings PROPOSAL_TYPE_CURRICULUM {
        name: "Curriculum Update",
        requires-supermajority: false,
        min-voting-period: u432,  ;; 72 hours
        description: "Changes to academic programs and courses"
    })
    (map-set proposal-type-settings PROPOSAL_TYPE_INFRASTRUCTURE {
        name: "Infrastructure",
        requires-supermajority: true,
        min-voting-period: u432,
        description: "Physical improvements and facility changes"
    })
)

;; Public functions

;; Create a new proposal
(define-public (create-proposal
    (title (string-ascii 100))
    (description (string-ascii 500))
    (proposal-type uint)
    (voting-period uint)
    (execution-data (optional (string-ascii 200))))
    (let ((proposal-id (var-get next-proposal-id))
          (type-settings (unwrap! (map-get? proposal-type-settings proposal-type) ERR_INVALID_PROPOSAL))
          (voting-start (+ burn-block-height u6))  ;; Start voting in ~1 hour
          (voting-end (+ voting-start voting-period)))
        
        ;; Validate inputs
        (asserts! (is-member tx-sender) ERR_NOT_MEMBER)
        (asserts! (>= (len title) u5) ERR_INVALID_PROPOSAL)
        (asserts! (>= (len description) u20) ERR_INVALID_PROPOSAL)
        (asserts! (and (>= voting-period (get min-voting-period type-settings)) 
                      (<= voting-period MAX_VOTING_PERIOD)) ERR_INVALID_VOTING_PERIOD)
        (asserts! (var-get governance-active) ERR_UNAUTHORIZED)
        
        ;; Create the proposal
        (map-set proposals proposal-id {
            proposer: tx-sender,
            title: title,
            description: description,
            proposal-type: proposal-type,
            voting-start: voting-start,
            voting-end: voting-end,
            votes-for: u0,
            votes-against: u0,
            votes-abstain: u0,
            total-votes: u0,
            status: PROPOSAL_STATUS_PENDING,
            requires-supermajority: (get requires-supermajority type-settings),
            execution-data: execution-data,
            created-at: burn-block-height
        })
        
        ;; Update member activity
        (update-member-activity tx-sender)
        
        (var-set next-proposal-id (+ proposal-id u1))
        (print {action: "proposal-created", proposal-id: proposal-id, proposer: tx-sender, title: title})
        (ok proposal-id)
    )
)

;; Cast a vote on a proposal
(define-public (cast-vote
    (proposal-id uint)
    (vote-for bool)
    (comment (string-ascii 200)))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
          (vote-key { proposal-id: proposal-id, voter: tx-sender })
          (current-block burn-block-height)
          (vote-type (if vote-for u1 u2))
          (voter-power (get-voting-power tx-sender)))
        
        ;; Validation checks
        (asserts! (is-member tx-sender) ERR_NOT_MEMBER)
        (asserts! (is-none (map-get? votes vote-key)) ERR_ALREADY_VOTED)
        (asserts! (>= current-block (get voting-start proposal)) ERR_VOTING_NOT_STARTED)
        (asserts! (<= current-block (get voting-end proposal)) ERR_VOTING_CLOSED)
        (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_ACTIVE) ERR_VOTING_CLOSED)
        
        ;; Record the vote
        (map-set votes vote-key {
            vote-type: vote-type,
            vote-weight: voter-power,
            comment: comment,
            voted-at: current-block
        })
        
        ;; Update proposal vote counts
        (map-set proposals proposal-id (merge proposal {
            votes-for: (if vote-for 
                          (+ (get votes-for proposal) voter-power)
                          (get votes-for proposal)),
            votes-against: (if vote-for 
                              (get votes-against proposal)
                              (+ (get votes-against proposal) voter-power)),
            total-votes: (+ (get total-votes proposal) voter-power)
        }))
        
        ;; Update member participation
        (update-member-participation tx-sender)
        
        (print {action: "vote-cast", proposal-id: proposal-id, voter: tx-sender, vote: vote-for})
        (ok true)
    )
)

;; Cast abstention vote
(define-public (cast-abstain-vote
    (proposal-id uint)
    (comment (string-ascii 200)))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
          (vote-key { proposal-id: proposal-id, voter: tx-sender })
          (voter-power (get-voting-power tx-sender)))
        
        ;; Validation checks
        (asserts! (is-member tx-sender) ERR_NOT_MEMBER)
        (asserts! (is-none (map-get? votes vote-key)) ERR_ALREADY_VOTED)
        (asserts! (>= burn-block-height (get voting-start proposal)) ERR_VOTING_NOT_STARTED)
        (asserts! (<= burn-block-height (get voting-end proposal)) ERR_VOTING_CLOSED)
        
        ;; Record abstention
        (map-set votes vote-key {
            vote-type: u3,
            vote-weight: voter-power,
            comment: comment,
            voted-at: burn-block-height
        })
        
        ;; Update proposal counts
        (map-set proposals proposal-id (merge proposal {
            votes-abstain: (+ (get votes-abstain proposal) voter-power),
            total-votes: (+ (get total-votes proposal) voter-power)
        }))
        
        (update-member-participation tx-sender)
        (print {action: "abstain-vote-cast", proposal-id: proposal-id, voter: tx-sender})
        (ok true)
    )
)

;; Finalize a proposal after voting period ends
(define-public (finalize-proposal (proposal-id uint))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
          (total-members-count (var-get total-members))
          (quorum-required (/ (* total-members-count QUORUM_PERCENTAGE) u100))
          (votes-for (get votes-for proposal))
          (votes-against (get votes-against proposal))
          (total-votes (get total-votes proposal))
          (threshold (if (get requires-supermajority proposal) 
                        SUPERMAJORITY_THRESHOLD 
                        SIMPLE_MAJORITY_THRESHOLD))
          (pass-threshold (/ (* (+ votes-for votes-against) threshold) u100)))
        
        ;; Validation
        (asserts! (> burn-block-height (get voting-end proposal)) ERR_VOTING_CLOSED)
        (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_ACTIVE) ERR_PROPOSAL_EXECUTED)
        
        ;; Check quorum
        (asserts! (>= total-votes quorum-required) ERR_INSUFFICIENT_QUORUM)
        
        ;; Determine outcome
        (let ((proposal-passed (>= votes-for pass-threshold))
              (new-status (if proposal-passed PROPOSAL_STATUS_PASSED PROPOSAL_STATUS_REJECTED)))
            
            (map-set proposals proposal-id (merge proposal {
                status: new-status
            }))
            
            (print {action: "proposal-finalized", proposal-id: proposal-id, passed: proposal-passed})
            (ok proposal-passed)
        )
    )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
        ;; Only admins or the proposer can execute
        (asserts! (or (is-admin tx-sender) (is-eq tx-sender (get proposer proposal))) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_PASSED) ERR_PROPOSAL_EXECUTED)
        
        ;; Mark as executed
        (map-set proposals proposal-id (merge proposal {
            status: PROPOSAL_STATUS_EXECUTED
        }))
        
        (print {action: "proposal-executed", proposal-id: proposal-id, executor: tx-sender})
        (ok true)
    )
)

;; Register a member for voting
(define-public (register-member (member principal))
    (begin
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (map-set member-voting-power member {
            base-power: u1,
            participation-bonus: u0,
            total-proposals-voted: u0,
            reputation-score: u100,
            last-activity: burn-block-height
        })
        (var-set total-members (+ (var-get total-members) u1))
        (print {action: "member-registered", member: member})
        (ok true)
    )
)

;; Administrative functions

;; Add admin member
(define-public (add-admin (new-admin principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (map-set admin-members new-admin true)
        (print {action: "admin-added", admin: new-admin})
        (ok true)
    )
)

;; Cancel a proposal (admin only)
(define-public (cancel-proposal (proposal-id uint) (reason (string-ascii 200)))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (is-eq (get status proposal) PROPOSAL_STATUS_EXECUTED)) ERR_PROPOSAL_EXECUTED)
        
        (map-set proposals proposal-id (merge proposal {
            status: PROPOSAL_STATUS_CANCELLED
        }))
        
        (print {action: "proposal-cancelled", proposal-id: proposal-id, reason: reason})
        (ok true)
    )
)

;; Activate a pending proposal
(define-public (activate-proposal (proposal-id uint))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status proposal) PROPOSAL_STATUS_PENDING) ERR_INVALID_PROPOSAL)
        (asserts! (<= burn-block-height (get voting-start proposal)) ERR_VOTING_NOT_STARTED)
        
        (map-set proposals proposal-id (merge proposal {
            status: PROPOSAL_STATUS_ACTIVE
        }))
        
        (print {action: "proposal-activated", proposal-id: proposal-id})
        (ok true)
    )
)

;; Read-only functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Check if user is a member
(define-read-only (is-member (user principal))
    (is-some (map-get? member-voting-power user))
)

;; Check if user is an admin
(define-read-only (is-admin (user principal))
    (default-to false (map-get? admin-members user))
)

;; Get voting power for a member
(define-read-only (get-voting-power (member principal))
    (match (map-get? member-voting-power member)
        power (+ (get base-power power) (get participation-bonus power))
        u0
    )
)

;; Get proposal results
(define-read-only (get-proposal-results (proposal-id uint))
    (match (map-get? proposals proposal-id)
        proposal (ok {
            votes-for: (get votes-for proposal),
            votes-against: (get votes-against proposal),
            votes-abstain: (get votes-abstain proposal),
            total-votes: (get total-votes proposal),
            status: (get status proposal),
            passed: (or (is-eq (get status proposal) PROPOSAL_STATUS_PASSED)
                       (is-eq (get status proposal) PROPOSAL_STATUS_EXECUTED))
        })
        ERR_PROPOSAL_NOT_FOUND
    )
)

;; Get governance statistics
(define-read-only (get-governance-stats)
    {
        total-proposals: (- (var-get next-proposal-id) u1),
        total-members: (var-get total-members),
        governance-active: (var-get governance-active),
        current-block: burn-block-height
    }
)

;; Get member stats
(define-read-only (get-member-stats (member principal))
    (map-get? member-voting-power member)
)

;; Private functions

;; Update member activity timestamp
(define-private (update-member-activity (member principal))
    (match (map-get? member-voting-power member)
        current-power (map-set member-voting-power member (merge current-power {
            last-activity: burn-block-height
        }))
        false
    )
)

;; Update member participation and potentially increase voting power
(define-private (update-member-participation (member principal))
    (match (map-get? member-voting-power member)
        current-power (let ((new-total-votes (+ (get total-proposals-voted current-power) u1))
                           (new-bonus (if (>= new-total-votes u10) u1 u0))
                           (new-reputation (if (<= (+ (get reputation-score current-power) u5) u200)
                                           (+ (get reputation-score current-power) u5)
                                           u200)))
            (map-set member-voting-power member {
                base-power: (get base-power current-power),
                participation-bonus: new-bonus,
                total-proposals-voted: new-total-votes,
                reputation-score: new-reputation,
                last-activity: burn-block-height
            })
            true)
        false
    )
)

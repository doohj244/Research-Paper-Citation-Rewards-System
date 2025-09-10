;; Research Paper Citation Rewards System Smart Contract
;; This contract manages research paper submissions, citations, and rewards distribution

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-paper (err u104))
(define-constant err-already-cited (err u105))
(define-constant err-self-citation (err u106))
(define-constant err-invalid-amount (err u107))
(define-constant err-transfer-failed (err u108))
(define-constant err-paper-not-verified (err u109))
(define-constant err-already-verified (err u110))

;; Reward constants
(define-constant base-citation-reward u1000000) ;; 1 STX in microSTX
(define-constant quality-multiplier-high u2) ;; 2x for high quality
(define-constant quality-multiplier-medium u1) ;; 1x for medium quality
(define-constant reviewer-reward u500000) ;; 0.5 STX for reviewing
(define-constant platform-fee-percentage u5) ;; 5% platform fee

;; Data Variables
(define-data-var next-paper-id uint u1)
(define-data-var next-citation-id uint u1)
(define-data-var next-review-id uint u1)
(define-data-var total-rewards-distributed uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var citation-threshold uint u3) ;; Minimum citations for rewards

;; Paper quality levels
(define-constant quality-high "high")
(define-constant quality-medium "medium")
(define-constant quality-low "low")

;; Research Paper Registry
(define-map research-papers
    { paper-id: uint }
    {
        title: (string-ascii 200),
        authors: (list 10 principal), ;; Up to 10 authors
        abstract: (string-ascii 1000),
        doi: (string-ascii 100),
        journal: (string-ascii 100),
        publication-year: uint,
        field: (string-ascii 50),
        submitter: principal,
        verified: bool,
        quality-score: (string-ascii 10), ;; "high", "medium", "low"
        citation-count: uint,
        total-rewards-earned: uint,
        submission-timestamp: uint,
        verification-timestamp: (optional uint)
    }
)

;; Citations tracking
(define-map citations
    { citation-id: uint }
    {
        citing-paper-id: uint,
        cited-paper-id: uint,
        citer: principal,
        citation-context: (string-ascii 500),
        timestamp: uint,
        reward-distributed: bool
    }
)

;; Paper reviews for verification
(define-map paper-reviews
    { review-id: uint }
    {
        paper-id: uint,
        reviewer: principal,
        quality-assessment: (string-ascii 10), ;; "high", "medium", "low"
        review-comments: (string-ascii 1000),
        approved: bool,
        timestamp: uint,
        reward-claimed: bool
    }
)

;; Researcher profiles
(define-map researchers
    { researcher: principal }
    {
        name: (string-ascii 100),
        affiliation: (string-ascii 200),
        field: (string-ascii 50),
        papers-submitted: uint,
        citations-received: uint,
        citations-made: uint,
        total-rewards: uint,
        reputation-score: uint, ;; Based on citations and quality
        joined-timestamp: uint
    }
)

;; Paper-to-citation mapping for quick lookups
(define-map paper-citations
    { paper-id: uint, citer: principal }
    { citation-id: uint }
)

;; Author rewards distribution
(define-map author-rewards
    { paper-id: uint, author: principal }
    {
        reward-share: uint,
        total-earned: uint,
        last-claim: uint
    }
)

;; Reviewer qualifications
(define-map qualified-reviewers
    { reviewer: principal, field: (string-ascii 50) }
    {
        qualification-level: uint, ;; 1-5 scale
        papers-reviewed: uint,
        average-review-quality: uint
    }
)

;; Public Functions

;; Register as a researcher
(define-public (register-researcher (name (string-ascii 100)) (affiliation (string-ascii 200)) (field (string-ascii 50)))
    (begin
        (map-set researchers
            { researcher: tx-sender }
            {
                name: name,
                affiliation: affiliation,
                field: field,
                papers-submitted: u0,
                citations-received: u0,
                citations-made: u0,
                total-rewards: u0,
                reputation-score: u100, ;; Starting reputation
                joined-timestamp: burn-block-height
            }
        )
        (ok true)
    )
)

;; Submit a research paper
(define-public (submit-paper 
    (title (string-ascii 200))
    (authors (list 10 principal))
    (abstract (string-ascii 1000))
    (doi (string-ascii 100))
    (journal (string-ascii 100))
    (publication-year uint)
    (field (string-ascii 50)))
    (let ((paper-id (var-get next-paper-id)))
        ;; Ensure submitter is registered
        (unwrap! (map-get? researchers { researcher: tx-sender }) err-unauthorized)
        
        ;; Create paper entry
        (map-set research-papers
            { paper-id: paper-id }
            {
                title: title,
                authors: authors,
                abstract: abstract,
                doi: doi,
                journal: journal,
                publication-year: publication-year,
                field: field,
                submitter: tx-sender,
                verified: false,
                quality-score: quality-low,
                citation-count: u0,
                total-rewards-earned: u0,
                submission-timestamp: burn-block-height,
                verification-timestamp: none
            }
        )
        
        ;; Update researcher stats
        (update-researcher-stats tx-sender "papers-submitted" u1)
        
        (var-set next-paper-id (+ paper-id u1))
        (ok paper-id)
    )
)

;; Submit paper review for verification
(define-public (submit-review 
    (paper-id uint)
    (quality-assessment (string-ascii 10))
    (review-comments (string-ascii 1000))
    (approved bool))
    (let (
        (paper (unwrap! (map-get? research-papers { paper-id: paper-id }) err-not-found))
        (review-id (var-get next-review-id))
    )
        ;; Ensure reviewer is registered
        (unwrap! (map-get? researchers { researcher: tx-sender }) err-unauthorized)
        
        ;; Ensure paper is not already verified
        (asserts! (not (get verified paper)) err-already-verified)
        
        ;; Ensure reviewer is not the submitter
        (asserts! (not (is-eq tx-sender (get submitter paper))) err-unauthorized)
        
        ;; Create review entry
        (map-set paper-reviews
            { review-id: review-id }
            {
                paper-id: paper-id,
                reviewer: tx-sender,
                quality-assessment: quality-assessment,
                review-comments: review-comments,
                approved: approved,
                timestamp: burn-block-height,
                reward-claimed: false
            }
        )
        
        ;; If approved, verify the paper
        (if approved
            (begin
                (map-set research-papers
                    { paper-id: paper-id }
                    (merge paper {
                        verified: true,
                        quality-score: quality-assessment,
                        verification-timestamp: (some burn-block-height)
                    })
                )
                
                ;; Distribute reviewer reward
                (unwrap! (stx-transfer? reviewer-reward (as-contract tx-sender) tx-sender) err-transfer-failed)
                (map-set paper-reviews
                    { review-id: review-id }
                    (merge (unwrap! (map-get? paper-reviews { review-id: review-id }) err-not-found) 
                        { reward-claimed: true })
                )
                
                ;; Update platform treasury
                (var-set platform-treasury (+ (var-get platform-treasury) reviewer-reward))
            )
            true
        )
        
        (var-set next-review-id (+ review-id u1))
        (ok review-id)
    )
)

;; Cite a research paper
(define-public (cite-paper 
    (citing-paper-id uint)
    (cited-paper-id uint)
    (citation-context (string-ascii 500)))
    (let (
        (citing-paper (unwrap! (map-get? research-papers { paper-id: citing-paper-id }) err-not-found))
        (cited-paper (unwrap! (map-get? research-papers { paper-id: cited-paper-id }) err-not-found))
        (citation-id (var-get next-citation-id))
    )
        ;; Ensure both papers exist and citing paper is verified
        (asserts! (get verified citing-paper) err-paper-not-verified)
        (asserts! (get verified cited-paper) err-paper-not-verified)
        
        ;; Prevent self-citation
        (asserts! (not (is-eq citing-paper-id cited-paper-id)) err-self-citation)
        
        ;; Check if already cited by this researcher
        (asserts! (is-none (map-get? paper-citations { paper-id: cited-paper-id, citer: tx-sender })) err-already-cited)
        
        ;; Ensure citer is among the authors of citing paper
        (asserts! (is-some (index-of (get authors citing-paper) tx-sender)) err-unauthorized)
        
        ;; Create citation entry
        (map-set citations
            { citation-id: citation-id }
            {
                citing-paper-id: citing-paper-id,
                cited-paper-id: cited-paper-id,
                citer: tx-sender,
                citation-context: citation-context,
                timestamp: burn-block-height,
                reward-distributed: false
            }
        )
        
        ;; Create quick lookup mapping
        (map-set paper-citations
            { paper-id: cited-paper-id, citer: tx-sender }
            { citation-id: citation-id }
        )
        
        ;; Update citation count for cited paper
        (map-set research-papers
            { paper-id: cited-paper-id }
            (merge cited-paper { citation-count: (+ (get citation-count cited-paper) u1) })
        )
        
        ;; Update researcher stats
        (update-researcher-stats tx-sender "citations-made" u1)
        (update-researcher-stats (get submitter cited-paper) "citations-received" u1)
        
        ;; Distribute citation rewards if threshold is met
        (let ((reward-result 
            (if (>= (+ (get citation-count cited-paper) u1) (var-get citation-threshold))
                (distribute-citation-rewards cited-paper-id citation-id)
                (ok u0)
            )))
            (unwrap! reward-result err-transfer-failed)
        )
        
        (var-set next-citation-id (+ citation-id u1))
        (ok citation-id)
    )
)

;; Distribute citation rewards
(define-private (distribute-citation-rewards (paper-id uint) (citation-id uint))
    (let (
        (paper (unwrap! (map-get? research-papers { paper-id: paper-id }) err-not-found))
        (citation (unwrap! (map-get? citations { citation-id: citation-id }) err-not-found))
        (quality-multiplier (get-quality-multiplier (get quality-score paper)))
        (total-reward (* base-citation-reward quality-multiplier))
        (platform-fee (/ (* total-reward platform-fee-percentage) u100))
        (net-reward (- total-reward platform-fee))
        (authors (get authors paper))
        (author-count (len authors))
        (reward-per-author (/ net-reward author-count))
    )
        ;; Ensure reward hasn't been distributed
        (asserts! (not (get reward-distributed citation)) err-already-cited)
        
        ;; Distribute rewards to all authors
        (unwrap! (distribute-rewards-to-authors authors reward-per-author) err-transfer-failed)
        
        ;; Update citation as rewarded
        (map-set citations
            { citation-id: citation-id }
            (merge citation { reward-distributed: true })
        )
        
        ;; Update paper total rewards
        (map-set research-papers
            { paper-id: paper-id }
            (merge paper { total-rewards-earned: (+ (get total-rewards-earned paper) net-reward) })
        )
        
        ;; Update platform treasury
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) total-reward))
        
        (ok net-reward)
    )
)

;; Helper function to distribute rewards to a list of authors
(define-private (distribute-rewards-to-authors (authors (list 10 principal)) (amount-per-author uint))
    (begin
        ;; Use fold with a tuple that includes both the amount and accumulator
        (try! (fold distribute-single-author-reward authors (ok { amount: amount-per-author, success: true })))
        (ok true)
    )
)

;; Distribute reward to a single author (for use with fold)
(define-private (distribute-single-author-reward (author principal) (acc (response { amount: uint, success: bool } uint)))
    (match acc
        success-data (begin
            (let ((reward-amount (get amount success-data)))
                ;; Transfer reward to author
                (match (as-contract (stx-transfer? reward-amount tx-sender author))
                    transfer-success (begin
                        ;; Update researcher total rewards
                        (update-researcher-stats author "total-rewards" reward-amount)
                        (ok { amount: reward-amount, success: true })
                    )
                    transfer-error (err transfer-error)
                )
            )
        )
        error (err error)
    )
)

;; Get quality multiplier based on quality score
(define-private (get-quality-multiplier (quality (string-ascii 10)))
    (if (is-eq quality quality-high)
        quality-multiplier-high
        (if (is-eq quality quality-medium)
            quality-multiplier-medium
            u1 ;; Low quality gets base multiplier
        )
    )
)

;; Update researcher statistics
(define-private (update-researcher-stats (researcher principal) (stat (string-ascii 20)) (increment uint))
    (match (map-get? researchers { researcher: researcher })
        current-stats (begin
            (if (is-eq stat "papers-submitted")
                (map-set researchers
                    { researcher: researcher }
                    (merge current-stats { papers-submitted: (+ (get papers-submitted current-stats) increment) })
                )
                (if (is-eq stat "citations-received")
                    (map-set researchers
                        { researcher: researcher }
                        (merge current-stats { 
                            citations-received: (+ (get citations-received current-stats) increment),
                            reputation-score: (+ (get reputation-score current-stats) (* increment u10)) ;; +10 rep per citation
                        })
                    )
                    (if (is-eq stat "citations-made")
                        (map-set researchers
                            { researcher: researcher }
                            (merge current-stats { 
                                citations-made: (+ (get citations-made current-stats) increment),
                                reputation-score: (+ (get reputation-score current-stats) (* increment u2)) ;; +2 rep per citation made
                            })
                        )
                        (if (is-eq stat "total-rewards")
                            (map-set researchers
                                { researcher: researcher }
                                (merge current-stats { total-rewards: (+ (get total-rewards current-stats) increment) })
                            )
                            false
                        )
                    )
                )
            )
            true
        )
        false
    )
)

;; Claim accumulated rewards (for future implementation with escrow)
(define-public (claim-rewards)
    (let (
        (researcher-stats (unwrap! (map-get? researchers { researcher: tx-sender }) err-not-found))
        (pending-rewards u0) ;; Placeholder for future escrow implementation
    )
        (asserts! (> pending-rewards u0) err-insufficient-funds)
        ;; Implementation would transfer from escrow contract
        (ok pending-rewards)
    )
)

;; Read-only functions

;; Get paper details
(define-read-only (get-paper (paper-id uint))
    (map-get? research-papers { paper-id: paper-id })
)

;; Get citation details
(define-read-only (get-citation (citation-id uint))
    (map-get? citations { citation-id: citation-id })
)

;; Get researcher profile
(define-read-only (get-researcher (researcher principal))
    (map-get? researchers { researcher: researcher })
)

;; Get paper review
(define-read-only (get-review (review-id uint))
    (map-get? paper-reviews { review-id: review-id })
)

;; Get paper citations by a specific researcher
(define-read-only (get-paper-citation-by-researcher (paper-id uint) (citer principal))
    (match (map-get? paper-citations { paper-id: paper-id, citer: citer })
        citation-map (map-get? citations { citation-id: (get citation-id citation-map) })
        none
    )
)

;; Check if paper has been cited by researcher
(define-read-only (has-cited-paper (paper-id uint) (citer principal))
    (is-some (map-get? paper-citations { paper-id: paper-id, citer: citer }))
)

;; Get total counts
(define-read-only (get-total-papers)
    (- (var-get next-paper-id) u1)
)

(define-read-only (get-total-citations)
    (- (var-get next-citation-id) u1)
)

(define-read-only (get-total-reviews)
    (- (var-get next-review-id) u1)
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-papers: (- (var-get next-paper-id) u1),
        total-citations: (- (var-get next-citation-id) u1),
        total-rewards-distributed: (var-get total-rewards-distributed),
        platform-treasury: (var-get platform-treasury),
        citation-threshold: (var-get citation-threshold)
    }
)

;; Get researcher leaderboard (top by reputation)
(define-read-only (get-researcher-reputation (researcher principal))
    (match (map-get? researchers { researcher: researcher })
        stats (get reputation-score stats)
        u0
    )
)

;; Administrative functions (contract owner only)

;; Update citation threshold
(define-public (set-citation-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set citation-threshold new-threshold)
        (ok true)
    )
)

;; Add platform funding
(define-public (fund-platform (amount uint))
    (begin
        (unwrap! (stx-transfer? amount tx-sender (as-contract tx-sender)) err-transfer-failed)
        (var-set platform-treasury (+ (var-get platform-treasury) amount))
        (ok true)
    )
)

;; Withdraw platform funds (owner only)
(define-public (withdraw-platform-funds (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= amount (var-get platform-treasury)) err-insufficient-funds)
        (unwrap! (as-contract (stx-transfer? amount tx-sender contract-owner)) err-transfer-failed)
        (var-set platform-treasury (- (var-get platform-treasury) amount))
        (ok amount)
    )
)

;; Emergency pause functions (owner only)
(define-public (emergency-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        ;; Implementation would set a pause flag and modify function access
        (ok true)
    )
)
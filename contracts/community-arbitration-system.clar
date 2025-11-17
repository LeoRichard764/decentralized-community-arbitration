;; Community Arbitration System
;; Manages community arbitrator training and certification programs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-not-certified (err u105))
(define-constant err-case-closed (err u106))
(define-constant err-invalid-status (err u107))

;; Data Variables
(define-data-var arbitrator-nonce uint u0)
(define-data-var case-nonce uint u0)
(define-data-var session-nonce uint u0)
(define-data-var training-hours-required uint u40)

;; Data Maps
(define-map arbitrators
    principal
    {
        name: (string-ascii 100),
        certification-date: uint,
        training-hours: uint,
        cases-handled: uint,
        success-rate: uint,
        active: bool,
        specializations: (string-ascii 200)
    }
)

(define-map dispute-cases
    uint
    {
        complainant: principal,
        respondent: principal,
        arbitrator: (optional principal),
        case-type: (string-ascii 50),
        description-hash: (string-ascii 64),
        status: (string-ascii 20),
        filed-at: uint,
        assigned-at: (optional uint),
        resolved-at: (optional uint),
        outcome: (optional (string-ascii 500))
    }
)

(define-map mediation-sessions
    uint
    {
        case-id: uint,
        session-number: uint,
        held-at: uint,
        duration-minutes: uint,
        attendees: (list 10 principal),
        notes-hash: (string-ascii 64),
        progress-score: uint
    }
)

(define-map training-records
    {arbitrator: principal, course-id: uint}
    {
        completed-at: uint,
        hours: uint,
        score: uint
    }
)

(define-map case-feedback
    {case-id: uint, party: principal}
    {
        rating: uint,
        submitted-at: uint,
        feedback-hash: (string-ascii 64)
    }
)

(define-map compliance-tracking
    {case-id: uint}
    {
        agreement-hash: (string-ascii 64),
        compliance-status: (string-ascii 20),
        last-checked: uint,
        violations: uint
    }
)

(define-map education-participation
    {participant: principal, program-id: uint}
    {
        enrolled-at: uint,
        completed: bool,
        completion-date: (optional uint)
    }
)

;; Read-only functions
(define-read-only (get-arbitrator (arbitrator-address principal))
    (map-get? arbitrators arbitrator-address)
)

(define-read-only (get-case (case-id uint))
    (map-get? dispute-cases case-id)
)

(define-read-only (get-session (session-id uint))
    (map-get? mediation-sessions session-id)
)

(define-read-only (get-training-record (arbitrator principal) (course-id uint))
    (map-get? training-records {arbitrator: arbitrator, course-id: course-id})
)

(define-read-only (get-case-feedback (case-id uint) (party principal))
    (map-get? case-feedback {case-id: case-id, party: party})
)

(define-read-only (get-compliance-status (case-id uint))
    (map-get? compliance-tracking {case-id: case-id})
)

(define-read-only (get-education-record (participant principal) (program-id uint))
    (map-get? education-participation {participant: participant, program-id: program-id})
)

(define-read-only (get-case-nonce)
    (ok (var-get case-nonce))
)

(define-read-only (get-arbitrator-nonce)
    (ok (var-get arbitrator-nonce))
)

(define-read-only (get-session-nonce)
    (ok (var-get session-nonce))
)

(define-read-only (is-certified-arbitrator (arbitrator principal))
    (match (map-get? arbitrators arbitrator)
        arb-data (and (get active arb-data) (>= (get training-hours arb-data) (var-get training-hours-required)))
        false
    )
)

;; Public functions

;; Register as trainee arbitrator
(define-public (register-arbitrator (name (string-ascii 100)) (specializations (string-ascii 200)))
    (let
        (
            (caller tx-sender)
        )
        (asserts! (is-none (map-get? arbitrators caller)) err-already-exists)
        (asserts! (> (len name) u0) err-invalid-input)
        
        (map-set arbitrators caller {
            name: name,
            certification-date: u0,
            training-hours: u0,
            cases-handled: u0,
            success-rate: u0,
            active: false,
            specializations: specializations
        })
        (var-set arbitrator-nonce (+ (var-get arbitrator-nonce) u1))
        (ok true)
    )
)

;; Complete training course
(define-public (complete-training (course-id uint) (hours uint) (score uint))
    (let
        (
            (caller tx-sender)
            (arb-data (unwrap! (map-get? arbitrators caller) err-not-found))
        )
        (asserts! (> hours u0) err-invalid-input)
        (asserts! (<= score u100) err-invalid-input)
        
        (map-set training-records
            {arbitrator: caller, course-id: course-id}
            {
                completed-at: stacks-block-height,
                hours: hours,
                score: score
            }
        )
        
        (let
            ((new-hours (+ (get training-hours arb-data) hours)))
            (map-set arbitrators caller
                (merge arb-data {
                    training-hours: new-hours,
                    active: (>= new-hours (var-get training-hours-required)),
                    certification-date: (if (>= new-hours (var-get training-hours-required)) stacks-block-height (get certification-date arb-data))
                })
            )
        )
        (ok true)
    )
)

;; File a dispute case
(define-public (file-dispute
    (respondent principal)
    (case-type (string-ascii 50))
    (description-hash (string-ascii 64)))
    (let
        (
            (caller tx-sender)
            (case-id (var-get case-nonce))
        )
        (asserts! (not (is-eq caller respondent)) err-invalid-input)
        (asserts! (> (len case-type) u0) err-invalid-input)
        (asserts! (> (len description-hash) u0) err-invalid-input)
        
        (map-set dispute-cases case-id {
            complainant: caller,
            respondent: respondent,
            arbitrator: none,
            case-type: case-type,
            description-hash: description-hash,
            status: "filed",
            filed-at: stacks-block-height,
            assigned-at: none,
            resolved-at: none,
            outcome: none
        })
        
        (var-set case-nonce (+ case-id u1))
        (ok case-id)
    )
)

;; Assign arbitrator to case
(define-public (assign-arbitrator (case-id uint) (arbitrator principal))
    (let
        (
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
            (arb-data (unwrap! (map-get? arbitrators arbitrator) err-not-found))
        )
        (asserts! (is-eq (get status case-data) "filed") err-invalid-status)
        (asserts! (get active arb-data) err-not-certified)
        (asserts! (>= (get training-hours arb-data) (var-get training-hours-required)) err-not-certified)
        
        (map-set dispute-cases case-id
            (merge case-data {
                arbitrator: (some arbitrator),
                status: "assigned",
                assigned-at: (some stacks-block-height)
            })
        )
        (ok true)
    )
)

;; Accept case as arbitrator
(define-public (accept-case (case-id uint))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
        )
        (asserts! (is-eq (some caller) (get arbitrator case-data)) err-unauthorized)
        (asserts! (is-eq (get status case-data) "assigned") err-invalid-status)
        
        (map-set dispute-cases case-id
            (merge case-data {status: "active"})
        )
        (ok true)
    )
)

;; Record mediation session
(define-public (record-session
    (case-id uint)
    (session-number uint)
    (duration-minutes uint)
    (attendees (list 10 principal))
    (notes-hash (string-ascii 64))
    (progress-score uint))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
            (session-id (var-get session-nonce))
        )
        (asserts! (is-eq (some caller) (get arbitrator case-data)) err-unauthorized)
        (asserts! (is-eq (get status case-data) "active") err-invalid-status)
        (asserts! (<= progress-score u100) err-invalid-input)
        
        (map-set mediation-sessions session-id {
            case-id: case-id,
            session-number: session-number,
            held-at: stacks-block-height,
            duration-minutes: duration-minutes,
            attendees: attendees,
            notes-hash: notes-hash,
            progress-score: progress-score
        })
        
        (var-set session-nonce (+ session-id u1))
        (ok session-id)
    )
)

;; Resolve case
(define-public (resolve-case (case-id uint) (outcome (string-ascii 500)))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
            (arb-data (unwrap! (map-get? arbitrators caller) err-not-found))
        )
        (asserts! (is-eq (some caller) (get arbitrator case-data)) err-unauthorized)
        (asserts! (is-eq (get status case-data) "active") err-invalid-status)
        (asserts! (> (len outcome) u0) err-invalid-input)
        
        (map-set dispute-cases case-id
            (merge case-data {
                status: "resolved",
                resolved-at: (some stacks-block-height),
                outcome: (some outcome)
            })
        )
        
        (map-set arbitrators caller
            (merge arb-data {cases-handled: (+ (get cases-handled arb-data) u1)})
        )
        
        (ok true)
    )
)

;; Submit case feedback
(define-public (submit-feedback (case-id uint) (rating uint) (feedback-hash (string-ascii 64)))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
        )
        (asserts! (or (is-eq caller (get complainant case-data)) (is-eq caller (get respondent case-data))) err-unauthorized)
        (asserts! (is-eq (get status case-data) "resolved") err-invalid-status)
        (asserts! (<= rating u5) err-invalid-input)
        (asserts! (>= rating u1) err-invalid-input)
        
        (map-set case-feedback
            {case-id: case-id, party: caller}
            {
                rating: rating,
                submitted-at: stacks-block-height,
                feedback-hash: feedback-hash
            }
        )
        (ok true)
    )
)

;; Create compliance agreement
(define-public (create-compliance-agreement (case-id uint) (agreement-hash (string-ascii 64)))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
        )
        (asserts! (is-eq (some caller) (get arbitrator case-data)) err-unauthorized)
        (asserts! (is-eq (get status case-data) "resolved") err-invalid-status)
        
        (map-set compliance-tracking
            {case-id: case-id}
            {
                agreement-hash: agreement-hash,
                compliance-status: "pending",
                last-checked: stacks-block-height,
                violations: u0
            }
        )
        (ok true)
    )
)

;; Update compliance status
(define-public (update-compliance (case-id uint) (status (string-ascii 20)) (violations uint))
    (let
        (
            (caller tx-sender)
            (case-data (unwrap! (map-get? dispute-cases case-id) err-not-found))
            (compliance-data (unwrap! (map-get? compliance-tracking {case-id: case-id}) err-not-found))
        )
        (asserts! (is-eq (some caller) (get arbitrator case-data)) err-unauthorized)
        
        (map-set compliance-tracking
            {case-id: case-id}
            (merge compliance-data {
                compliance-status: status,
                last-checked: stacks-block-height,
                violations: violations
            })
        )
        (ok true)
    )
)

;; Enroll in education program
(define-public (enroll-in-program (program-id uint))
    (let
        (
            (caller tx-sender)
        )
        (asserts! (is-none (map-get? education-participation {participant: caller, program-id: program-id})) err-already-exists)
        
        (map-set education-participation
            {participant: caller, program-id: program-id}
            {
                enrolled-at: stacks-block-height,
                completed: false,
                completion-date: none
            }
        )
        (ok true)
    )
)

;; Complete education program
(define-public (complete-program (program-id uint))
    (let
        (
            (caller tx-sender)
            (program-data (unwrap! (map-get? education-participation {participant: caller, program-id: program-id}) err-not-found))
        )
        (asserts! (not (get completed program-data)) err-already-exists)
        
        (map-set education-participation
            {participant: caller, program-id: program-id}
            (merge program-data {
                completed: true,
                completion-date: (some stacks-block-height)
            })
        )
        (ok true)
    )
)

;; Update training hours requirement (owner only)
(define-public (update-training-requirement (new-hours uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-hours u0) err-invalid-input)
        (var-set training-hours-required new-hours)
        (ok true)
    )
)


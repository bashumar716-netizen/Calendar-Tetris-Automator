;; focus-mode-smuggler
;; Marks deep work as 'doctor appointment' to avoid invites

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-duration (err u203))
(define-constant err-invalid-time (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-slot-conflict (err u206))
(define-constant err-invalid-priority (err u207))

;; Focus session limits
(define-constant min-focus-duration u30)
(define-constant max-focus-duration u480)
(define-constant max-concurrent-sessions u5)

;; Disguise labels for focus time
(define-constant disguise-doctor "Doctor Appointment")
(define-constant disguise-personal "Personal Time")
(define-constant disguise-offsite "Offsite Meeting")

;; Data Variables
(define-data-var next-focus-id uint u1)
(define-data-var total-focus-sessions uint u0)
(define-data-var focus-mode-enabled bool true)
(define-data-var total-protected-hours uint u0)

;; Data Maps
(define-map focus-sessions
    { focus-id: uint }
    {
        owner: principal,
        start-time: uint,
        end-time: uint,
        duration: uint,
        disguise-label: (string-ascii 30),
        priority: uint,
        is-protected: bool,
        created-at: uint
    }
)

(define-map user-focus-preferences
    { user: principal }
    {
        default-disguise: (string-ascii 30),
        auto-protect: bool,
        default-priority: uint,
        daily-focus-goal: uint
    }
)

(define-map user-focus-list
    { user: principal }
    { focus-ids: (list 100 uint) }
)

(define-map focus-statistics
    { user: principal }
    {
        total-sessions: uint,
        total-hours: uint,
        current-streak: uint,
        last-session-day: uint
    }
)

(define-map daily-focus-time
    { user: principal, day: uint }
    { minutes: uint }
)

;; Private Functions

(define-private (is-valid-focus-duration (duration uint))
    (and 
        (>= duration min-focus-duration)
        (<= duration max-focus-duration)
    )
)

(define-private (is-valid-time-range (start uint) (end uint))
    (< start end)
)

(define-private (is-valid-priority (priority uint))
    (and (>= priority u1) (<= priority u5))
)

(define-private (calculate-day (timestamp uint))
    (/ timestamp u86400)
)

(define-private (calculate-hours (minutes uint))
    (/ minutes u60)
)

(define-private (add-focus-to-user-list (user principal) (focus-id uint))
    (let
        (
            (current-list (default-to { focus-ids: (list) }
                (map-get? user-focus-list { user: user })))
            (updated-list (unwrap-panic (as-max-len? 
                (append (get focus-ids current-list) focus-id) u100)))
        )
        (map-set user-focus-list
            { user: user }
            { focus-ids: updated-list }
        )
    )
)

(define-private (update-daily-focus-time (user principal) (day uint) (minutes uint))
    (let
        (
            (current-time (default-to { minutes: u0 }
                (map-get? daily-focus-time { user: user, day: day })))
        )
        (map-set daily-focus-time
            { user: user, day: day }
            { minutes: (+ (get minutes current-time) minutes) }
        )
    )
)

(define-private (update-user-statistics (user principal) (duration uint) (day uint))
    (let
        (
            (current-stats (default-to 
                { total-sessions: u0, total-hours: u0, current-streak: u0, last-session-day: u0 }
                (map-get? focus-statistics { user: user })))
            (hours (calculate-hours duration))
            (new-streak (if (is-eq (+ (get last-session-day current-stats) u1) day)
                (+ (get current-streak current-stats) u1)
                u1))
        )
        (map-set focus-statistics
            { user: user }
            {
                total-sessions: (+ (get total-sessions current-stats) u1),
                total-hours: (+ (get total-hours current-stats) hours),
                current-streak: new-streak,
                last-session-day: day
            }
        )
    )
)

;; Read-only Functions

(define-read-only (get-focus-session (focus-id uint))
    (map-get? focus-sessions { focus-id: focus-id })
)

(define-read-only (get-user-preferences (user principal))
    (default-to
        {
            default-disguise: disguise-doctor,
            auto-protect: true,
            default-priority: u3,
            daily-focus-goal: u240
        }
        (map-get? user-focus-preferences { user: user })
    )
)

(define-read-only (get-user-focus-sessions (user principal))
    (default-to (list)
        (get focus-ids (map-get? user-focus-list { user: user }))
    )
)

(define-read-only (get-user-statistics (user principal))
    (default-to
        { total-sessions: u0, total-hours: u0, current-streak: u0, last-session-day: u0 }
        (map-get? focus-statistics { user: user })
    )
)

(define-read-only (get-daily-focus-minutes (user principal) (day uint))
    (default-to u0
        (get minutes (map-get? daily-focus-time { user: user, day: day }))
    )
)

(define-read-only (get-next-focus-id)
    (var-get next-focus-id)
)

(define-read-only (get-total-sessions)
    (var-get total-focus-sessions)
)

(define-read-only (is-focus-mode-enabled)
    (var-get focus-mode-enabled)
)

(define-read-only (get-total-protected-hours)
    (var-get total-protected-hours)
)

;; Public Functions

(define-public (initialize-preferences
    (disguise (string-ascii 30))
    (auto-protect bool)
    (priority uint)
    (daily-goal uint))
    (begin
        (asserts! (is-valid-priority priority) err-invalid-priority)
        (ok (map-set user-focus-preferences
            { user: tx-sender }
            {
                default-disguise: disguise,
                auto-protect: auto-protect,
                default-priority: priority,
                daily-focus-goal: daily-goal
            }
        ))
    )
)

(define-public (create-focus-session
    (start-time uint)
    (duration uint)
    (disguise (string-ascii 30))
    (priority uint))
    (let
        (
            (focus-id (var-get next-focus-id))
            (end-time (+ start-time (* duration u60)))
            (day (calculate-day start-time))
            (preferences (get-user-preferences tx-sender))
        )
        (asserts! (is-valid-focus-duration duration) err-invalid-duration)
        (asserts! (is-valid-time-range start-time end-time) err-invalid-time)
        (asserts! (is-valid-priority priority) err-invalid-priority)
        (asserts! (var-get focus-mode-enabled) err-unauthorized)
        
        (map-set focus-sessions
            { focus-id: focus-id }
            {
                owner: tx-sender,
                start-time: start-time,
                end-time: end-time,
                duration: duration,
                disguise-label: disguise,
                priority: priority,
                is-protected: (get auto-protect preferences),
                created-at: stacks-block-height
            }
        )
        
        (var-set next-focus-id (+ focus-id u1))
        (var-set total-focus-sessions (+ (var-get total-focus-sessions) u1))
        (var-set total-protected-hours (+ (var-get total-protected-hours) (calculate-hours duration)))
        (add-focus-to-user-list tx-sender focus-id)
        (update-daily-focus-time tx-sender day duration)
        (update-user-statistics tx-sender duration day)
        
        (ok focus-id)
    )
)

(define-public (toggle-protection (focus-id uint))
    (let
        (
            (session (unwrap! (map-get? focus-sessions { focus-id: focus-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner session)) err-unauthorized)
        (ok (map-set focus-sessions
            { focus-id: focus-id }
            (merge session { is-protected: (not (get is-protected session)) })
        ))
    )
)

(define-public (update-disguise (focus-id uint) (new-disguise (string-ascii 30)))
    (let
        (
            (session (unwrap! (map-get? focus-sessions { focus-id: focus-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner session)) err-unauthorized)
        (ok (map-set focus-sessions
            { focus-id: focus-id }
            (merge session { disguise-label: new-disguise })
        ))
    )
)

(define-public (update-priority (focus-id uint) (new-priority uint))
    (let
        (
            (session (unwrap! (map-get? focus-sessions { focus-id: focus-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner session)) err-unauthorized)
        (asserts! (is-valid-priority new-priority) err-invalid-priority)
        (ok (map-set focus-sessions
            { focus-id: focus-id }
            (merge session { priority: new-priority })
        ))
    )
)

(define-public (set-focus-mode-status (enabled bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (var-set focus-mode-enabled enabled))
    )
)


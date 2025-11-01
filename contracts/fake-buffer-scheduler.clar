;; fake-buffer-scheduler
;; Auto-inserts 'commute time' buffers for remote workers to create realistic spacing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-duration (err u103))
(define-constant err-invalid-time (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-buffer-overlap (err u106))

;; Buffer duration in minutes
(define-constant min-buffer-duration u5)
(define-constant max-buffer-duration u60)
(define-constant default-buffer-duration u15)

;; Data Variables
(define-data-var next-buffer-id uint u1)
(define-data-var total-buffers-created uint u0)
(define-data-var global-buffer-enabled bool true)

;; Data Maps
(define-map buffers
    { buffer-id: uint }
    {
        owner: principal,
        start-time: uint,
        end-time: uint,
        duration: uint,
        buffer-type: (string-ascii 20),
        is-active: bool,
        created-at: uint
    }
)

(define-map user-buffer-settings
    { user: principal }
    {
        default-duration: uint,
        auto-insert: bool,
        max-daily-buffers: uint,
        buffer-label: (string-ascii 30)
    }
)

(define-map daily-buffer-count
    { user: principal, day: uint }
    { count: uint }
)

(define-map user-buffer-list
    { user: principal }
    { buffer-ids: (list 100 uint) }
)

;; Private Functions

(define-private (is-valid-duration (duration uint))
    (and 
        (>= duration min-buffer-duration)
        (<= duration max-buffer-duration)
    )
)

(define-private (is-valid-time-range (start uint) (end uint))
    (< start end)
)

(define-private (calculate-day (timestamp uint))
    (/ timestamp u86400)
)

(define-private (increment-daily-count (user principal) (day uint))
    (let
        (
            (current-count (default-to { count: u0 }
                (map-get? daily-buffer-count { user: user, day: day })))
        )
        (map-set daily-buffer-count
            { user: user, day: day }
            { count: (+ (get count current-count) u1) }
        )
    )
)

(define-private (get-daily-count (user principal) (day uint))
    (default-to u0
        (get count (map-get? daily-buffer-count { user: user, day: day }))
    )
)

(define-private (add-buffer-to-user-list (user principal) (buffer-id uint))
    (let
        (
            (current-list (default-to { buffer-ids: (list) }
                (map-get? user-buffer-list { user: user })))
            (updated-list (unwrap-panic (as-max-len? 
                (append (get buffer-ids current-list) buffer-id) u100)))
        )
        (map-set user-buffer-list
            { user: user }
            { buffer-ids: updated-list }
        )
    )
)

;; Read-only Functions

(define-read-only (get-buffer (buffer-id uint))
    (map-get? buffers { buffer-id: buffer-id })
)

(define-read-only (get-user-settings (user principal))
    (default-to
        {
            default-duration: default-buffer-duration,
            auto-insert: true,
            max-daily-buffers: u10,
            buffer-label: "Commute Time"
        }
        (map-get? user-buffer-settings { user: user })
    )
)

(define-read-only (get-user-buffers (user principal))
    (default-to (list)
        (get buffer-ids (map-get? user-buffer-list { user: user }))
    )
)

(define-read-only (get-next-buffer-id)
    (var-get next-buffer-id)
)

(define-read-only (get-total-buffers)
    (var-get total-buffers-created)
)

(define-read-only (is-buffer-system-enabled)
    (var-get global-buffer-enabled)
)

(define-read-only (get-daily-buffer-count-for-user (user principal) (day uint))
    (get-daily-count user day)
)

;; Public Functions

(define-public (initialize-user-settings 
    (duration uint) 
    (auto-insert bool) 
    (max-daily uint)
    (label (string-ascii 30)))
    (begin
        (asserts! (is-valid-duration duration) err-invalid-duration)
        (ok (map-set user-buffer-settings
            { user: tx-sender }
            {
                default-duration: duration,
                auto-insert: auto-insert,
                max-daily-buffers: max-daily,
                buffer-label: label
            }
        ))
    )
)

(define-public (create-buffer 
    (start-time uint) 
    (duration uint)
    (buffer-type (string-ascii 20)))
    (let
        (
            (buffer-id (var-get next-buffer-id))
            (end-time (+ start-time (* duration u60)))
            (day (calculate-day start-time))
            (settings (get-user-settings tx-sender))
            (daily-count (get-daily-count tx-sender day))
        )
        (asserts! (is-valid-duration duration) err-invalid-duration)
        (asserts! (is-valid-time-range start-time end-time) err-invalid-time)
        (asserts! (< daily-count (get max-daily-buffers settings)) err-buffer-overlap)
        (asserts! (var-get global-buffer-enabled) err-unauthorized)
        
        (map-set buffers
            { buffer-id: buffer-id }
            {
                owner: tx-sender,
                start-time: start-time,
                end-time: end-time,
                duration: duration,
                buffer-type: buffer-type,
                is-active: true,
                created-at: stacks-block-height
            }
        )
        
        (var-set next-buffer-id (+ buffer-id u1))
        (var-set total-buffers-created (+ (var-get total-buffers-created) u1))
        (increment-daily-count tx-sender day)
        (add-buffer-to-user-list tx-sender buffer-id)
        
        (ok buffer-id)
    )
)

(define-public (deactivate-buffer (buffer-id uint))
    (let
        (
            (buffer (unwrap! (map-get? buffers { buffer-id: buffer-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner buffer)) err-unauthorized)
        (ok (map-set buffers
            { buffer-id: buffer-id }
            (merge buffer { is-active: false })
        ))
    )
)

(define-public (update-buffer-duration (buffer-id uint) (new-duration uint))
    (let
        (
            (buffer (unwrap! (map-get? buffers { buffer-id: buffer-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get owner buffer)) err-unauthorized)
        (asserts! (is-valid-duration new-duration) err-invalid-duration)
        (ok (map-set buffers
            { buffer-id: buffer-id }
            (merge buffer { 
                duration: new-duration,
                end-time: (+ (get start-time buffer) (* new-duration u60))
            })
        ))
    )
)

(define-public (toggle-auto-insert)
    (let
        (
            (settings (get-user-settings tx-sender))
        )
        (ok (map-set user-buffer-settings
            { user: tx-sender }
            (merge settings { auto-insert: (not (get auto-insert settings)) })
        ))
    )
)

(define-public (set-global-buffer-status (enabled bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (var-set global-buffer-enabled enabled))
    )
)


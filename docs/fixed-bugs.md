# Bugs found and fixed

Severity: H high · M medium · L low. "Verified" = covered by the automated tests in
`testing-report.md`; "device" = fixed in code, needs a real phone to confirm.

## Backend
| ID | Sev | Problem | Fix | Verified |
|---|---|---|---|---|
| B1 | M | OTP tests depended on the shell's `OTP_PROVIDER`; the service skipped delivery in test mode and returned the code (`devOtp`) in the API response. | Always delegate to the provider; the code is never returned; explicit test config. | ✔ |
| B2 | M | OTP rows created even when email was disabled or delivery failed; no per-address cooldown. | 503 before any row; failed delivery invalidates the row; silent per-address cooldown + hourly cap; no login codes for unknown addresses; SMS rejected. | ✔ |
| B3 | H | Socket payloads were not validated (any shape, `SYSTEM` messages could be forged). | DTOs for every event, `SYSTEM` rejected on socket and REST, max one attachment. | ✔ |
| B4 | M | No socket rate limiting. | Per-socket budgets per event class; flooders disconnected. | ✔ |
| B5 | H | Expired token on reconnect was silently accepted/dropped inconsistently. | Handshake middleware → `connect_error: unauthorized`. | ✔ |
| B6 | M | Calls: no busy detection; other devices kept ringing after one answered. | Busy → error ack; `call:handled-elsewhere`. | ✔ |
| B8 | H | Avatars could be uploaded but never downloaded. | `GET /users/:id/avatar` (signed, block-aware); upload verified; old avatar deleted. | ✔ |
| B9 | H | Account deletion needed no password and left data behind. | Password required; sessions, vault rows/blobs, uploads, avatar, notifications removed. | ✔ |
| B10 | L | Delete-for-everyone kept blobs and unread counts. | Blobs removed, unread decremented, idempotent. | ✔ |
| B11 | M | Read via REST did not notify the sender; no read sync between own devices. | In-process event bus; `message:read` + `conversation:read-sync`. | ✔ |
| B12 | M | Messages received while offline never became "delivered". | `message:delivered-all`. | ✔ |
| B13 | L | Empty conversations sorted first. | `nulls last`. | ✔ |
| B14 | L | Malformed ids caused 500 errors. | `ParseUUIDPipe` everywhere. | ✔ |
| B15 | L | Blocking/reporting an unknown user caused 500. | 404; reported message must belong to the reported user. | ✔ |
| B16 | L | No "mark all notifications read" / unread count. | New endpoints. | ✔ |
| B23 | L | `/health` did not check the database. | `SELECT 1`, 503 when unreachable. | ✔ |
| B24 | H | Gateway listeners captured a temporary instance created by `forwardRef`, so events coming from REST/services (read receipts, revocations…) silently went nowhere. | Listeners bound in `onModuleInit`. | ✔ |
| B25 | M | A placeholder TURN server (`turn:localhost`) was offered to every call. | TURN only when URL and secret are configured. | ✔ |
| B26 | L | SMTP misconfiguration → 500; SMTP authentication was mandatory. | 503 + safe log; optional auth; `SMTP_REQUIRE_TLS`. | ✔ |
| B27 | L | Media `complete` not idempotent; duplicate vault item → 500. | Idempotent; 409. | ✔ |
| B28 | M | Socket error acknowledgements hid the reason, so the app retried hopeless sends via REST. | Acks include `status` for 4xx errors. | ✔ |
| B29 | L | New-message notifications had no sender name. | "Message from <name>", never message text. | ✔ |
| B30 | M | Resetting the password with a recovery code left the account with **no** recovery code. | Optional `newRecoveryCode` stored atomically; the app shows the new code. | ✔ |
| B31 | L | No way to sign out all other devices at once. | `DELETE /auth/sessions`. | ✔ |

## Mobile app (Flutter + Android)
| ID | Sev | Problem | Fix | Verified |
|---|---|---|---|---|
| K2 | M | The socket service called the notification platform channel directly → crash in tests (and a tight coupling). | `AlertSink` interface: Android implementation unchanged, tests record alerts instead. | ✔ |
| M2 | H | Socket kept a stale token; no handling of `connect_error`; no re-sync after reconnect/resume. | Token read per connection attempt, refresh on `unauthorized`, re-sync of lists/threads. | ✔ |
| M3 | L | Every token refresh reconnected the socket (presence flapping). | No forced reconnect. | ✔ |
| M5 | M | A chat kept using the peer's old key after a key change. | Conversation detail + key-change handling with old-key fallback for history. | ✔ |
| M7 | H | A new phone could never read chats (keys unrecoverable). | *Link chat keys* (encrypted envelope + one-time code) or *Start new keys*. | ✔ |
| M9 | H | ICE candidates applied before the remote description; signalling events processed concurrently. | Serial signalling queue + candidate buffer. | device |
| M12 | M | Camera/mic not released; permission errors unhandled; camera stayed on if hung up while starting. | Tracks stopped, friendly errors, cancellation checks. | device |
| M13 | L | No speakerphone control. | Speaker toggle. | device |
| K3 | H | Nothing received in the background. | Optional foreground service + cached engine; notification channels; taps open the right screen. | device |
| M14 | M | Unread badge increased for the chat you were reading; media captions leaked into previews. | Active-chat tracking; neutral previews. | ✔ / device |
| M15 | L | Downloads accepted unencrypted blobs when the key was missing. | Refused. | ✔ |
| M16 | M | The router was rebuilt on every auth change → navigation reset after editing the profile. | One router with `refreshListenable`. | device |
| M17 | M | Media encryption copied bytes into `List<int>` (8 bytes per byte) → out-of-memory on videos. | `Uint8List`/`BytesBuilder`. | ✔ |
| M18 | M | Opening the app offline looked like being signed out. | Cached profile; only 401/403 sign out. | device |
| M19 | L | Chat list stuck on an error after starting offline. | Refresh on reconnect. | device |
| M20 | M | No way to send documents/files. | Encrypted FILE messages, Android document picker/saver, "Open with…" through a restricted FileProvider. | ✔ / device |
| M21 | L | No profile photos shown; edit profile had no validation and no "remove photo". | `UserAvatar`, validation matching the server, remove photo. | device |
| M22 | L | User search sent a request per keystroke and older answers could overwrite newer ones; blocking had no confirmation. | Debounce + stale-response guard + confirmation. | device |
| M23 | L | Vault restore dialog showed "4?8" and raw exception text. | Fixed text, friendly errors. | device |
| M24 | L | Call history started the camera before showing the call screen, ignored errors, showed raw seconds. | Same flow as chats, outcome labels, durations, refresh after calls. | device |
| M25 | L | Sessions screen revoked without confirmation or error handling. | Confirmation, errors, pull-to-refresh, sign out all others. | device |
| M26 | M | The activity could show over the lock screen (`showWhenLocked`/`turnScreenOn`). | Removed for privacy; call alerts use a full-screen notification intent instead. | device |
| M27 | L | Read receipts were sent while the app was in the background. | Only while the chat is visible. | device |
| M28 | M | Password recovery offered email even when the server had no email provider; errors showed raw exceptions; no password confirmation. | Uses `/auth/options`, validation, confirmation field, replacement code. | ✔ (flow) / device (UI) |
| M29 | M | Only video calls existed (the brief requires audio and video calls). | Voice calls: `video:false` flag end to end, microphone-only media, earpiece default, voice layout; buttons in chats and call history. | ✔ (signalling) / device (media) |
| M31 | M | **Found by the two-client test (intermittent):** when the server closed a socket (e.g. a revoked session), socket_io_client closed the already-closed WebSocket without handling the error → uncaught `WebSocketConnectionClosed`. | Custom connector through the library's `setWebSocketConnector` hook whose sockets tolerate a second close. | ✔ |
| M30 | L | Email-code sign-in accepted a username and sent it as a "phone" code request; sign-up had no password confirmation; hints mentioned email when it was disabled. | Email-only validation, accurate hints, "Repeat password". | device |

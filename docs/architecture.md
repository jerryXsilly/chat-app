# Vela architecture

```
 Android phone A                      Windows PC (or any server)                Android phone B
┌──────────────────┐   HTTPS/HTTP   ┌──────────────────────────────┐   HTTP   ┌──────────────────┐
│ Flutter app      │  REST /api/v1  │ NestJS backend (Node.js)      │  REST    │ Flutter app      │
│  • E2EE (X25519, │ ─────────────► │  • Auth, users, conversations │ ◄─────── │                  │
│    AES-256-GCM)  │  Socket.IO     │  • Messages (ciphertext only) │ Socket.IO│                  │
│  • Vault (local) │ ◄────────────► │  • Calls signalling, history  │ ◄──────► │                  │
│  • WebRTC        │   /realtime    │  • Notifications (in-app)     │          │  • WebRTC        │
└────────┬─────────┘                │  • Media/vault blob links     │          └────────┬─────────┘
         │                          ├──────────────┬───────────────┤                   │
         │                          │ Database     │ Object store  │                   │
         │                          │ PGlite (local│ local folder  │                   │
         │                          │ mode) or     │ (local mode)  │                   │
         │                          │ PostgreSQL   │ or S3/MinIO   │                   │
         │                          └──────────────┴───────────────┘                   │
         └──────────── WebRTC media (peer-to-peer, DTLS-SRTP; optional TURN relay) ────┘
```

## Repository layout
| Path | What |
|---|---|
| `apps/backend` | NestJS 11 + Prisma 6 server |
| `apps/backend/scripts/local.cjs` | free local mode: embedded PostgreSQL (PGlite) + local file storage + generated secrets |
| `apps/backend/prisma` | schema and **additive** SQL migrations |
| `apps/backend/test` | e2e tests (`*.e2e-spec.ts`) and the local integration script `local.cjs` |
| `apps/mobile` | Flutter app (Android; iOS code paths exist but are not built or tested) |
| `apps/mobile/android/app/src/main/kotlin/app/vela/vela_mobile` | Android platform code: notifications, background service, file picker/saver |
| `infra` | optional Docker Compose for PostgreSQL/MinIO/coturn (production-style setup) |
| `scripts/linux/*.sh` | Linux setup, server launch (`Start-Vela.sh` / `-LAN` / `-Tunnel`), stop, health, APK build, tests & `tools.sh` |
| `scripts/windows/Start-Vela.ps1/.cmd` | one-click Windows start script |
| `scripts/windows/tools.ps1` | puts a portable toolchain folder on PATH for the session (`VELA_TOOLS_ROOT`, default `C:\dev-tools`; missing folders are skipped) |
| `docs/ai/` | AI study, handover, progress, scratchpad, setup & verification documents (`INITIAL_PROMPT.md`, `START_HERE.md`, ...) |

## Backend
- **Modules:** `auth` (signup/login/refresh/logout, recovery codes, optional email OTP, sessions),
  `users` (profile, avatar, search, chat-key publishing/linking, account deletion), `privacy`
  (settings, blocks, reports), `conversations`, `messages`, `media`, `calls`, `notifications`, `vault`,
  `realtime` (Socket.IO gateway), `health`.
- **Storage drivers:** `STORAGE_DRIVER=local` stores objects under `<VELA_DATA>/objects` and hands out
  short-lived signed `/api/v1/objects/<token>` links (JWT with a per-process random key). Otherwise
  S3-compatible storage (MinIO, Garage, any S3) with pre-signed URLs.
- **Database:** Prisma/PostgreSQL. Local mode runs PGlite (PostgreSQL compiled to WebAssembly) inside
  the Node process and exposes it through `pglite-socket` on a random loopback port. Migrations are
  applied in order inside transactions and recorded in `_vela_migration`.
- **Startup housekeeping (local mode):** everybody is marked offline; calls left `RINGING/CONNECTED` by
  a crash are closed as `FAILED`.
- **Event bus:** services publish to an in-process `realtime-events` bus (`message:new`, read receipts,
  deletes, key changes, calls); the gateway forwards them to the `user:<id>` rooms. Session revocation
  uses a separate `session-events` emitter that disconnects the affected sockets immediately.
- **Validation and limits:** global `ValidationPipe` (`whitelist` + `forbidNonWhitelisted`), DTOs for
  every socket event, global throttle 120 req/min/IP plus stricter limits on auth routes, per-socket
  event budgets.

## Mobile app
- **State:** Riverpod 2 (`AsyncNotifier`s per feature), go_router 14 (single router, redirect driven by
  the auth state through a `refreshListenable`).
- **Networking:** Dio with automatic refresh-token rotation; `SocketService` (Socket.IO client) reads a
  fresh access token on every connection attempt, reconnects with back-off, and re-syncs
  conversations/threads after every reconnect or app resume.
- **Encryption:** `E2eeService` (chat keys), `MediaRepository` (attachments), `VaultCryptoService` /
  `VaultStorageService` (vault). Keys are stored with `flutter_secure_storage`
  (Android: EncryptedSharedPreferences backed by the Android Keystore).
- **Android platform layer** (`VelaPlatform.kt`):
  - a cached Flutter engine so the Dart side (socket) can keep running while the activity is closed;
  - `VelaConnectionService` — optional foreground service (`remoteMessaging`) that keeps the connection
    alive in the background ("Stay connected in the background");
  - notification channels for messages, calls and the background service; notifications are only
    shown when the app is not visible, never contain message text, and use `VISIBILITY_PRIVATE`;
  - Storage Access Framework pickers/savers and a restricted `FileProvider` (only `cache/vela_shared/`).

## Message flow (text)
1. Sender loads the peer's public X25519 key (`GET /conversations/:id`).
2. Shared secret = X25519(own private, peer public) → HKDF-SHA256 (salt `vela-e2ee-salt-v1`,
   info `vela-direct-message-v1`) → AES-256-GCM key; random 96-bit nonce.
3. `message:send` (socket, acknowledged) with ciphertext, nonce and the sender's public key
   (`ephemeralPubKey` field). Falls back to `POST /messages` with the same `clientMsgId` if the socket
   is unavailable; the server de-duplicates on `(senderId, clientMsgId)`.
4. Server stores only ciphertext, emits `message:new` to both users' rooms and an in-app notification
   ("Message from <name>" — never the text).
5. Recipient's devices decrypt, emit `message:delivered`, and `message:read` while the chat is open
   and the app is visible (if read receipts are enabled).

## Media and file flow
1. Client generates a random 256-bit file key, encrypts the bytes with AES-256-GCM
   (`nonce | ciphertext | mac`), and wraps the file key with the conversation key.
2. `POST /media/presign-upload` → upload the **encrypted** blob → `POST /media/:id/complete`
   (server verifies the stored size).
3. The message (type `IMAGE`/`VIDEO`/`FILE`) carries the attachment id and the wrapped key. For files
   the encrypted text holds `{name, mime, size, caption}` so the server never sees file names.
4. Download: signed link → decrypt → temporary file under the app cache (purged on sign-out/start).
   Downloads without a wrapped key are refused.

## Calls
Socket signalling: `call:initiate → call:incoming → call:accept/reject → call:offer/answer/
ice-candidate → call:end`. `call:initiate` carries `video: false` for voice calls (microphone only,
earpiece by default); the flag is relayed to the callee so both sides open only the microphone. The server enforces busy state, block rules and privacy (`allowCallsFrom`),
rings all of the callee's devices and tells the others `call:handled-elsewhere`. Calls not answered
within 45 seconds (or cancelled by the caller while ringing) become `MISSED` (history + notification). Media goes peer-to-peer (DTLS-SRTP); ICE servers come from
`GET /calls/ice-servers` (STUN by default; TURN with time-limited HMAC credentials when configured).

## Multi-device
- Each device has its own session (refresh token) — list/revoke in *Devices & active sessions*.
- Chat keys are shared between a user's devices with *Link chat keys*: the old device encrypts its
  identity key with AES-256-GCM using a random one-time 256-bit code as the key (AAD bound to the
  account) and uploads only the envelope; the code is shown on the old device and typed/pasted on the
  new one, so the server never has it.
- *Start new keys* publishes a new identity key (password required). Peers receive
  `peer:key-changed`; messages encrypted to the old key stay readable on devices that still have it.

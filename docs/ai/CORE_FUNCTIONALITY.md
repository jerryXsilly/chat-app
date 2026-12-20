# Vela core functionality reference

This is a per-feature technical reference for **Vela**, a private 1:1 messenger. The NestJS backend is in `apps/backend` and the Flutter Android app is in `apps/mobile`.

It was written for the handover of 2026-12-20, from a read-only inspection of the source code. Nothing in this document was observed on a phone or an emulator.

- All paths are relative to `<PROJECT_ROOT>` (the root folder containing `README.md`, `apps/`, `docs/`, `scripts/`).
- All REST paths are relative to the API prefix **`/api/v1`**. The prefix comes from `API_PREFIX` in `apps/backend/src/main.ts`.
- Text in double quotes, such as "Create Account", is copied from the Dart source, so you can search the code for it.
- Line numbers refer to the code as of 2026-12-20.

Related documents:
- [INITIAL_PROMPT.md](INITIAL_PROMPT.md)
- [START_HERE.md](START_HERE.md)
- [AI_CONTEXT.md](AI_CONTEXT.md)
- [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md)
- [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md)
- [FREE_INFRASTRUCTURE.md](FREE_INFRASTRUCTURE.md)
- [DATA_MIGRATION.md](DATA_MIGRATION.md)
- [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md)
- [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md)
- Technical reference docs: [api-spec.md](../api-spec.md), [architecture.md](../architecture.md), [security-model.md](../security-model.md), [limitations.md](../limitations.md), [testing-report.md](../testing-report.md)

## Verification status

| Check (run on 2026-12-20) | Result |
|---|---|
| `npm run build` (backend) | OK |
| `npm test` (backend unit tests, 8 suites) | 41 of 41 passed |
| `npm run test:e2e` (`test/security.e2e-spec.ts`) | 4 of 4 passed |
| `node test/local.cjs` (same as `npm run test:local`): real HTTP, Socket.IO, PGlite and local storage | passed |
| `flutter analyze` | no issues |
| `flutter test` (3 tests, including the two-client integration test) | 3 of 3 passed, in three runs |
| `flutter build apk --debug` | OK (debug APK of about 243 MB) |

**Never verified:**
- installing or running the APK;
- any screen on a real device or emulator;
- WebRTC audio and video;
- Android notifications and the foreground service;
- biometrics, file and photo pickers, saving to the gallery, runtime permissions;
- iOS, which was never built.

No release build exists.

Status words used below:
- **Implemented**: the code path exists end to end (server and app UI).
- **Automated tests**: named tests exercise the server side, the app services, or both. See "How to test" in each feature.
- **NOT device-verified**: this applies to every feature. UI behaviour is described from the code only.

## Feature index

Screens are under `apps/mobile/lib/features/`. Backend modules are under `apps/backend/src/modules/`.

| # | Feature | Main screens | Main backend module | Status |
|---|---|---|---|---|
| 1 | [Registration](#1-registration-signup) | `auth/presentation/welcome_screen.dart`, `signup_screen.dart` | `auth` | Implemented · automated tests · NOT device-verified |
| 2 | [Authentication and sessions](#2-authentication-and-sessions) | `auth/presentation/login_screen.dart`, `settings/presentation/sessions_screen.dart` | `auth` | Implemented · automated tests · NOT device-verified |
| 3 | [Recovery codes](#3-recovery-codes) | `auth/presentation/recovery_screen.dart`, `account_code.dart`, `settings/presentation/settings_screen.dart` | `auth` | Implemented · automated tests · NOT device-verified |
| 4 | [Optional email OTP](#4-optional-email-otp) | `login_screen.dart`, `signup_screen.dart`, `recovery_screen.dart` | `auth` (`auth/otp/*`) | Implemented · unit tests with mocked delivery · real SMTP NOT tested · NOT device-verified |
| 5 | [Messaging](#5-messaging) | `chat/presentation/chats_list_screen.dart`, `chat_thread_screen.dart`, `users/presentation/user_search_screen.dart` | `conversations`, `messages`, `realtime`, `users` | Implemented · automated tests · NOT device-verified |
| 6 | [Attachments](#6-attachments) | `chat_thread_screen.dart`, `media/presentation/media_viewer_screen.dart` | `media` + `src/storage.ts` | Implemented · automated tests (no picker or FileProvider tests) · NOT device-verified |
| 7 | [Device linking](#7-device-linking-chat-keys) | `settings/presentation/link_device.dart` | `users` | Implemented · automated tests · NOT device-verified |
| 8 | [Calls](#8-calls) | `calls/presentation/video_call_screen.dart`, `calls_history_screen.dart` | `calls`, `realtime` | Signalling implemented and tested · WebRTC media NOT tested · NOT device-verified |
| 9 | [Notifications](#9-notifications) | `chat/presentation/inbox.dart`, Android `VelaPlatform.kt` | `notifications`, `realtime` | Server side tested · Android notifications NOT tested · NOT device-verified |
| 10 | [Privacy, blocking and reporting](#10-privacy-blocking-and-reporting) | `settings/presentation/privacy_settings_screen.dart`, `blocked_users_screen.dart` | `privacy` | Implemented · automated tests · NOT device-verified |
| 11 | [Account deletion](#11-account-deletion) | `settings_screen.dart` | `users` | Implemented · automated tests · NOT device-verified |
| 12 | [Vault and backup](#12-vault-and-backup) | `vault/presentation/vault_tab_screen.dart`, `vault_settings_screen.dart` | `vault` | Crypto and backup tested · biometrics, pickers and UI NOT tested · NOT device-verified |
| 13 | [Profile and avatar](#13-profile-and-avatar) | `settings/presentation/edit_profile_screen.dart` | `users` | Implemented · automated tests (server) · NOT device-verified |

## 0. Shared building blocks

The features below rely on these mechanisms. They are described once here.

### 0.1 HTTP API conventions
- **Base URL.** Locally the base URL is `http://<host>:3000/api/v1`. `HOST` defaults to `127.0.0.1` and `PORT` to `3000` (`apps/backend/src/main.ts`).
- **Authentication header.** Every route needs `Authorization: Bearer <accessToken>`, except these:
  - `/health`
  - `/auth/options`, `/auth/otp/*`, `/auth/signup`, `/auth/login`, `/auth/refresh`, `/auth/recovery/confirm`
  - the signed `/objects/:token` links

  The guard is `JwtAuthGuard` with `JwtStrategy` (`apps/backend/src/modules/auth/strategies/jwt.strategy.ts`). It answers 401 with one of:
  - 'Invalid access token'
  - 'Session has been revoked'
  - 'Account is not active'
- **Validation.** A global `ValidationPipe` uses `whitelist`, `forbidNonWhitelisted` and `transform`. Unknown body properties give a 400. Ids in paths are checked with `ParseUUIDPipe`.
- **Error format.** There is no custom exception filter, so errors use the NestJS default body `{statusCode, message, error}`. The app displays `message` (the first entry if it is a list) through `ApiClient.parseError()`.
- **Rate limiting.** The global limit is 120 requests per 60 s per client IP (`ThrottlerModule` in `apps/backend/src/app.module.ts`). Stricter limits on individual routes are listed in each feature. `GET /health` is not throttled. The `/objects/:token` transfer links are throttled like every other route.
- **Other.** `helmet` sets security headers. CORS origins come from `CORS_ORIGIN`.

### 0.2 Tokens on the phone
`ApiClient` (`apps/mobile/lib/core/network/api_client.dart`):
- uses dio with a 12 s connect timeout and a 20 s receive timeout;
- adds the bearer token to each request;
- on a 401, calls `POST /auth/refresh` once (shared by concurrent requests) and retries the request.

The refresh-and-retry is skipped for:
- the auth-flow paths;
- `/users/me/identity-key/*`;
- `DELETE /users/me`, where a 401 means "wrong password".

A 401 or 403 answer to the refresh call ends the session. `onExpired` makes `AuthController` clear the tokens, stop the socket and stop the background service. Network errors never sign the user out.

Tokens are stored by `SecureTokenStorage` (`apps/mobile/lib/core/storage/secure_token_storage.dart`) under the keys `vela_access_token`, `vela_refresh_token`, `vela_session_id` and `vela_cached_me`. On Android this uses EncryptedSharedPreferences.

### 0.3 Realtime socket
**Server side**, in `apps/backend/src/modules/realtime/realtime.gateway.ts`:
- **Namespace.** Socket.IO namespace `/realtime`.
- **Handshake.** The access token travels in `auth.token`, or in an `Authorization: Bearer` header. The server checks three things: the JWT, that the session is not revoked, and that the account is `ACTIVE`. If any check fails, the client gets `connect_error` with the message `unauthorized` and the data `{code:'unauthorized'}`.
- **Rooms.** Each socket joins the room `user:<userId>`. An event sent "to a user" reaches all of that user's connected devices.
- **Acknowledgements.** Every client event is acknowledged with one of:
  - `{ok:true, ...}`
  - `{ok:false, error:'Invalid payload'}` when DTO validation fails
  - `{ok:false, error, status}` for 4xx-type errors
  - `{ok:false, error:'Request failed'}` for anything else

Per-socket event budgets (`LIMITS` in `realtime.gateway.ts`):

| Bucket | Events | Max per window |
|---|---|---|
| `send` | `message:send` | 30 / 10 s |
| `receipt` | `message:delivered` | 300 / 10 s |
| `read` | `message:read` | 60 / 10 s |
| `typing` | `typing:start`, `typing:stop` | 30 / 10 s |
| `callControl` | `call:accept`, `call:reject`, `call:end` | 20 / 10 s |
| `callInitiate` | `call:initiate` | 6 / 60 s |
| `signal` | `call:offer`, `call:answer` | 40 / 10 s |
| `ice` | `call:ice-candidate` | 400 / 10 s |
| `sync` | `message:delivered-all` | 10 / 60 s |

Over the limit, the ack is `{ok:false, error:'Too many requests. Slow down.'}`. Above five times the limit, the socket is disconnected.

**App side**, `SocketService` in `apps/mobile/lib/core/network/socket_service.dart`:
- uses the websocket transport only;
- reconnects automatically, with a delay from 1 s up to a maximum of 10 s;
- uses a fresh token for every connection attempt (`ApiClient.freshAccessToken()`);
- after `io server disconnect` or `connect_error`, applies its own back-off of min(30, 2^attempt) seconds;
- `emitWithAck` gives up after 8 s and returns null;
- emits `message:delivered-all` on every connect.

A custom connector (`quiet_close_web_socket.dart`) swallows a `WebSocketConnectionClosed` error that occurs when the server closes a revoked socket.

### 0.4 Session revocation bus
`apps/backend/src/modules/auth/session-events.ts` exports an in-process EventEmitter called `sessions`, and a function `revoke({userId, sessionId?, except?})`.

The gateway listens for revocations. For every matching socket, it emits `session:revoked` and then disconnects the socket. The app reacts in `SocketService` by stopping the socket and calling `onRevoked`, which signs the user out locally.

### 0.5 Object storage and signed links
All object storage goes through `apps/backend/src/storage.ts`. Object keys must match this pattern, or the server answers 400 'Invalid object key':

```text
^(avatars|chat-media|vault-blobs)\/[\w-]+\/[\w-]+(?:\.[\w-]+)+$
```

**Local mode** (`STORAGE_DRIVER=local`, set by `apps/backend/scripts/local.cjs`):
- **Where files live.** Files are stored under `<VELA_DATA>/objects`.
- **Link format.** Links are relative paths `/objects/<JWT>`. They are signed with a random key that is created at process start, so every link becomes invalid when the server restarts. The app turns them into full URLs with `AppConfig.transferUrl()`. The real route is `/api/v1/objects/:token`.
- **Upload checks (`PUT`).** The request must meet all of these, or the server answers 400 'Invalid upload headers':
  - `content-length` is between 1 byte and 250 MB;
  - `content-length` equals the size written in the link, or is at most 5,000,000 bytes if the link has no size;
  - `content-type` equals the type written in the link.
- **Upload write.** The file is written to a temporary file and then hard-linked into place. Existing files are never overwritten.
- **Download (`GET`).** Answers `application/octet-stream` with `Cache-Control: private, no-store`.
- **Bad or expired links** get 403 'Invalid or expired transfer link'.

**Any other `STORAGE_DRIVER`:** S3-compatible storage with AWS pre-signed URLs. Settings are `S3_ENDPOINT`, `S3_BUCKET` (default `vela-media`), `S3_REGION` and `S3_FORCE_PATH_STYLE`. No automated test exercises this path.

## 1. Registration (signup)

### Purpose
Create an account with a username, a display name and a password only. No phone number or email is needed.

During signup the phone generates a one-time account recovery code (see [3. Recovery codes](#3-recovery-codes)). A verified email can be added at signup, but only if the server has an email provider (see [4. Optional email OTP](#4-optional-email-otp)).

### User interaction
1. On the "Welcome" screen, tap "Server" next to "Server: <origin>" if the address must change.
   - The dialog "Connect to Vela" asks for the "Server address".
   - Hints shown: "Wi-Fi: http://<PC address>:3000", "USB (adb reverse): http://127.0.0.1:3000", "Emulator: http://10.0.2.2:3000".
   - Tap "Connect". On success the app shows "Connected to Vela".
2. Tap "Create Account". The "Create Account" screen opens on the step "Set up your profile", with the text "Create a username and password. No phone number or email required."
3. Optional, only when the server offers email codes: tap "Add a verified email instead".
   - Enter the "Email address" and tap "Send Verification Code".
   - Type the "6-digit OTP" and tap "Verify Code".
   - The profile step then shows "Email verified".
4. Fill in "Display Name", "Username (lowercase, underscores)" (shown with an "@" prefix), "Password (8+ chars)" and "Repeat password". Tap "Finish & Enter Vela".
5. The dialog "Save your account recovery code" shows a new code.
   - "Cancel" stops here, and no account is created.
   - "I saved the code" continues.
6. The account is created. The router opens the main shell with the tabs "Chats", "Calls", "Vault" and "Settings".

### Screens
| Screen | File |
|---|---|
| Welcome screen and server dialog | `apps/mobile/lib/features/auth/presentation/welcome_screen.dart` |
| Create Account (3 steps: contact, code, profile) | `apps/mobile/lib/features/auth/presentation/signup_screen.dart` |
| Recovery-code dialog (`showNewAccountCode`) | `apps/mobile/lib/features/auth/presentation/account_code.dart` |
| Redirect after sign-in (signed in on an auth route goes to `/`) | `apps/mobile/lib/app/router.dart` |

### Controllers / services / repositories
- `SignupScreen._completeSignup()`:
  1. validates the input;
  2. calls `showNewAccountCode()`;
  3. calls `AuthController.signup()`.
- `AuthController.signup()` (`auth/presentation/auth_controller.dart`):
  1. calls `AuthRepository.signup()`, which sends `POST /auth/signup` and stores the tokens with `SecureTokenStorage.saveSession()`;
  2. calls `_bootstrapRealtimeAndKeys()`.
- `_bootstrapRealtimeAndKeys()`:
  1. `E2eeService.bindAccount()` creates the X25519 identity key pair on first use;
  2. the public key is published with `AuthRepository.updateProfile(publicIdentityKey: ...)`, which sends `PATCH /users/me`;
  3. `SocketService.connect()`;
  4. `BackgroundConnection.applySavedPreference()`.
- `AppConfig.setServer()` (`apps/mobile/lib/core/config/app_config.dart`) validates the server address, checks it, and stores it under the secure-storage key `vela_host`.
- Backend: `AuthController.signup` calls `AuthService.signup()` (`apps/backend/src/modules/auth/auth.service.ts`, lines 247-308).

### REST endpoints
| Method | Path | Auth | Throttle | Request | Response |
|---|---|---|---|---|---|
| GET | `/health` | none | not throttled | – | `{status:'ok', service:'vela-backend', database:'ok', timestamp}`; 503 if the database is unreachable |
| GET | `/auth/options` | none | global | – | `{usernamePassword:true, recoveryCode:true, emailOtp, console}` |
| POST | `/auth/signup` | none | 5 / 60 s | `username, displayName, password, deviceName, platform, recoveryCode?, verificationToken?` (the DTO also accepts `email?, phoneE164?, publicIdentityKey?`) | 201 `{user, sessionId, accessToken, refreshToken, expiresInSeconds}` |
| PATCH | `/users/me` | Bearer | global | `{publicIdentityKey}` | updated profile |

`SignupDto` rules (`apps/backend/src/modules/auth/dto/auth.dto.ts`):

| Field | Rule |
|---|---|
| `username` | `^[a-z0-9_]{3,30}$` |
| `displayName` | 1-80 characters |
| `password` | 8-128 characters |
| `deviceName` | 1-120 characters |
| `platform` | `IOS`, `ANDROID` or `WEB` |
| `recoveryCode` | `^[A-Za-z0-9_-]{43}$` |

The app sends the device name "Android Device", "iPhone" or "Web Client". The `user` object in the response is `{id, email, phoneE164, isVerified, createdAt, profile, privacySettings}`.

### Database models and fields
- **`User`** (table `users`):
  - `passwordHash`: scrypt;
  - `recoveryHash`: HMAC of the recovery code;
  - `email`: only set from a verified email token;
  - `isVerified`;
  - `status = ACTIVE`.
- **`UserProfile`** (`user_profiles`):
  - `username`: unique, stored lowercase;
  - `displayName`;
  - `publicIdentityKey`: set right after signup by the app.
- **`UserPrivacySettings`**: created with these defaults:
  - last seen and online visibility: `EVERYONE`;
  - read receipts: on;
  - `allowCallsFrom`: `EVERYONE`;
  - notifications: on;
  - `vaultBackupEnabled`: `false`.
- **`DeviceSession`** (`device_sessions`): `deviceName`, `platform`, `refreshTokenHash`, `ipHash`, `lastActiveAt`.

### Socket events
None during signup. Right after signup the app connects the `/realtime` socket (see [0.3](#03-realtime-socket)).

### Data flow
1. The app calls `GET /auth/options` to decide whether to show the email option.
2. The app generates the recovery code locally with `newAccountCode()`: 32 random bytes, base64url without padding, which gives 43 characters.
3. The app sends `POST /auth/signup`. The server then:
   1. redeems the verification token, if one was sent; without a token, a recovery code is required;
   2. hashes the password with scrypt and the recovery code with HMAC-SHA256 (key `OTP_HMAC_SECRET`);
   3. creates `User`, `UserProfile`, `UserPrivacySettings` and `DeviceSession` in one transaction;
   4. issues the tokens.
4. The app stores the tokens, binds the E2EE identity to the account id, publishes the public key with `PATCH /users/me`, and connects the socket.

### Error handling
| Status | Message | Cause |
|---|---|---|
| 400 | 'Use an account recovery code or verify your contact' | No verified token and no recovery code, or email/phone sent without a token |
| 400 | DTO messages, for example 'Username must be 3-30 lowercase alphanumeric characters or underscores' | Validation |
| 401 | 'Invalid or expired verification token' | Email token wrong, expired or already used |
| 409 | 'Email, phone number, or username is already registered' | Unique constraint violated |
| 429 | Throttler error | More than 5 signups per minute from one IP |

Checks done in the app before calling the server:
- 'Enter a display name (up to 80 characters).'
- 'Usernames have 3–30 lowercase letters, numbers or _.'
- 'Choose a password of 8–128 characters.'
- 'The passwords do not match.'

Server-address errors:
- 'Enter an HTTPS address or a local development address.'
- 'Could not reach a Vela server at that address. Check that the PC server is running, the phone is on the same Wi-Fi, and the firewall allows port 3000.'

### Security
- **Password hashing.** scrypt with a 16-byte random salt and a 64-byte key, stored as `scrypt$<salt>$<hex>`. Passwords are compared in constant time (`apps/backend/src/common/crypto/password.util.ts`).
- **Recovery code.** Generated on the phone. The server stores only an HMAC of it.
- **IP address.** Stored only as an HMAC (`ipHash`).
- **Server address.** `http://` addresses are accepted only in debug builds (`kDebugMode`). Release builds require `https://`. The address must answer `GET /api/v1/health` with `service: 'vela-backend'`.

### Files involved
| File | Role |
|---|---|
| `apps/backend/src/modules/auth/auth.controller.ts` | Routes and throttles |
| `apps/backend/src/modules/auth/auth.service.ts` | `signup()`, `issueSessionTokens()`, `sanitizeUser()` |
| `apps/backend/src/modules/auth/dto/auth.dto.ts` | `SignupDto` |
| `apps/backend/src/common/crypto/password.util.ts` | scrypt, HMAC, constant-time compare |
| `apps/mobile/lib/features/auth/presentation/signup_screen.dart` | UI |
| `apps/mobile/lib/features/auth/presentation/account_code.dart` | Code generation and dialog |
| `apps/mobile/lib/features/auth/presentation/auth_controller.dart` | Sign-in bootstrap |
| `apps/mobile/lib/features/auth/data/auth_repository.dart` | HTTP calls |
| `apps/mobile/lib/core/config/app_config.dart` | Server address |

### How to test
Automated tests:
- `apps/backend/test/local.cjs`: the stage that logs "Two free signups, session checks, user search and direct conversation creation passed."
- `apps/mobile/test/two_clients_test.dart`: 'Two clients: messaging, receipts, media, files, keys, sessions, recovery and reconnect'. It signs up alice, bob and carol.
- `apps/mobile/test/widget_test.dart`: 'WelcomeScreen renders core branding and auth actions'.

Commands (as recorded in [testing-report.md](../testing-report.md); see [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md)):

```powershell
cd "<PROJECT_ROOT>"; . .\scripts\windows\tools.ps1
cd apps\backend; npm.cmd run build; node test\local.cjs
cd ..\mobile; flutter test
```

Manual steps (NOT TESTED on a device):
1. Start the server with `Start-Vela.cmd`.
2. In the app, set the server address and tap "Connect". Expected: "Connected to Vela".
3. Create an account. Expected: the recovery-code dialog appears, then the "Chats" tab.
4. Create a second account with the same username. Expected: 'Email, phone number, or username is already registered'.

### Limitations / unverified
- **Burned email token (BUG?).** If an email was verified and the username then turns out to be taken (409), the verification token is already redeemed. The token is claimed before the user row is created (`auth.service.ts`, lines 239 and 248). The user must request a new email code.
- **No phone signup.** There is no SMS or phone signup (`PHONE` OTP is rejected).
- **No device verification.** None of the screens were run on a device.

# AI_CONTEXT.md — Vela master knowledge document

> **Purpose:** lets a new developer or AI assistant understand the whole Vela project with no chat history.
> **The code is the source of truth.** If this file disagrees with the code, trust the code, correct this file
> and note the change in [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md).
>
> **Snapshot:** 2026-12-21 (organized workspace + Linux verification). Every path is relative to `<PROJECT_ROOT>` (the root folder containing `README.md`, `apps/`, `docs/`, `scripts/`).

| Status word | Meaning in this file |
|---|---|
| **Implemented** | the code exists in this repository |
| **Tested** | an automated test exercised it and passed (see [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md)) |
| **UNVERIFIED** | never executed on a phone/emulator, or never run at all — do not assume it works |

Other handover documents in `docs/ai/`: [INITIAL_PROMPT.md](INITIAL_PROMPT.md) (starter prompt), [START_HERE.md](START_HERE.md) (entry point),
[PROJECT_PROGRESS.md](PROJECT_PROGRESS.md), [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md), [AGENTS.md](AGENTS.md), [CLAUDE.md](CLAUDE.md),
[CORE_FUNCTIONALITY.md](CORE_FUNCTIONALITY.md), [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md), [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md),
[TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md), [FREE_INFRASTRUCTURE.md](FREE_INFRASTRUCTURE.md),
[DATA_MIGRATION.md](DATA_MIGRATION.md), [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md),
[HANDOVER_INVENTORY.md](HANDOVER_INVENTORY.md), and [README.md](../../README.md). Older detailed references in `docs/`:
[architecture.md](../architecture.md), [security-model.md](../security-model.md),
[api-spec.md](../api-spec.md), [deployment.md](../deployment.md),
[zero-cost-guide.md](../zero-cost-guide.md), [limitations.md](../limitations.md),
[testing-report.md](../testing-report.md), [fixed-bugs.md](../fixed-bugs.md).

## Contents
1. [Overview, vision and principles](#1-overview-vision-and-principles)
2. [Features and user journeys](#2-features-and-user-journeys)
3. [Status at a glance](#3-status-at-a-glance)
4. [Exact versions](#4-exact-versions)
5. [Architecture](#5-architecture)
6. [Design decisions](#6-design-decisions)
7. [Folder structure and key files](#7-folder-structure-and-key-files)
8. [Backend and app communication](#8-backend-and-app-communication)
9. [Database](#9-database)
10. [Authentication and sessions](#10-authentication-and-sessions)
11. [Messaging and realtime](#11-messaging-and-realtime)
12. [End-to-end encryption](#12-end-to-end-encryption)
13. [Media and attachments](#13-media-and-attachments)
14. [Voice and video calls](#14-voice-and-video-calls)
15. [Notifications and background](#15-notifications-and-background)
16. [Secure vault](#16-secure-vault)
17. [Configuration](#17-configuration)
18. [Free infrastructure summary](#18-free-infrastructure-summary)
19. [Known limitations](#19-known-limitations)
20. [Dependencies and compatibility](#20-dependencies-and-compatibility)
21. [Invariants: things that MUST be preserved](#21-invariants-things-that-must-be-preserved)
22. [Glossary](#22-glossary)

---

## 1. Overview, vision and principles

**Vela** is a private messenger for **one-to-one** conversations. It has two parts:

| Part | Folder | Technology | Identifiers |
|---|---|---|---|
| Phone app | `apps/mobile` | Flutter (Dart); only Android has ever been built | pub package `vela_mobile`, Android id `app.vela.vela_mobile`, label "Vela" |
| Server | `apps/backend` | NestJS 11 (TypeScript), Prisma 6, Socket.IO 4 | npm package `@vela/backend`; `GET /api/v1/health` answers `service: "vela-backend"` |

**Vision.** A messenger that one non-expert can run for a small circle of people on an ordinary Windows PC —
free of charge, without phone numbers, SMS, cloud accounts or credit cards — while the server never sees what
people write or share.

**Target users.**
- *People chatting:* want private 1:1 chats, calls and a private photo vault without giving out a phone number.
- *The operator:* owns the PC that runs the server, starts it with `scripts/linux/Start-Vela-LAN.sh` (or `scripts/windows/Start-Vela.cmd` on Windows) and keeps
  all server data in one folder (`<VELA_DATA>`).
- *Developers / AI assistants:* continue the project from this documentation.

**Principles and where they show up in code**

| Principle | Concrete rule |
|---|---|
| Privacy by design | Message text, attachments, file names and vault contents are encrypted on the phone; the server stores ciphertext only. Notification texts never contain message content (`'Open Vela to read this encrypted message.'` in `apps/backend/src/modules/realtime/realtime.gateway.ts`). |
| Zero cost | No paid service is required. Email codes, S3 storage, TURN and PostgreSQL are optional and off by default. Details: [FREE_INFRASTRUCTURE.md](FREE_INFRASTRUCTURE.md). |
| Local-first | Default server = `apps/backend/scripts/local.cjs`: embedded PostgreSQL (PGlite) + plain files under `<VELA_DATA>` (default `apps/backend/.vela`). The vault lives on the phone; its cloud backup is opt-in. |
| No phone number | Accounts are username + password + one-time recovery code. The server rejects phone OTPs (`'Only email codes are available.'`, `apps/backend/src/modules/auth/auth.service.ts`). |
| Honest verification | The debug APK installed and launched on one Android phone. Interactive device tests remain **UNVERIFIED**. |

---

## 2. Features and user journeys

### 2.1 Feature list (all Implemented; device behaviour UNVERIFIED)
| Area | What exists | Where in the app |
|---|---|---|
| Accounts | sign up with username + password + recovery code; optional verified email if the server enables email codes; sign in with username (or email) + password, or with an email one-time code | Welcome → **Create Account** / **Sign In** |
| Recovery | reset the password with username + recovery code (or an email code); every reset issues a new recovery code | Sign In → **Forgot password?** |
| Profile | display name, username, bio, profile photo (JPEG/PNG/WebP, ≤ 5 MB, **not** end-to-end encrypted) | Settings → profile → **Edit profile** |
| Find people | search by username or display name (max 25 results, exact username first) | Chats → **New chat** → **Find people** |
| 1:1 chat | E2EE text, replies, copy, delete for me / for everyone, typing indicator, delivered/read ticks, online/last seen, search in the loaded messages, block, report | Chats → a conversation |
| Attachments | E2EE photo (camera/gallery), video (gallery, max 5 min when picking), any file; ≤ 64 MB each; "Open with…" / "Save to device" | chat → attachment sheet |
| Calls | 1:1 voice and video (WebRTC peer-to-peer, STUN; TURN optional), mute, camera off, switch camera, speaker; call history | chat app bar **Voice call** / **Video call**; **Calls** tab |
| Notifications | in-app inbox (latest 50) + Android notifications while the app process is alive | Chats → bell icon (**Notifications**) |
| Background | Android foreground service keeps the socket alive; **on by default**, can be switched off | Settings → **Stay connected in the background** |
| Devices | session list, sign out one / all other devices, link chat keys to another phone | Settings → **Devices & active sessions**, **Link chat keys** |
| Privacy | read receipts, online status, last seen, message/call notification switches, blocked users | Settings → **Privacy & read receipts**, **Blocked users** |
| Vault | PIN/password vault for photos and videos, biometric unlock, auto-lock, albums, encrypted cloud backup and restore with a recovery key | **Vault** tab; Settings → **Vault security** |
| Account | change password, replace recovery code, delete account | Settings |
| Server choice | enter the PC address; validated against `/api/v1/health` | Welcome → **Server** (only while signed out) |
| Appearance | System / Light / Dark (kept in memory only, not persisted) | Settings → Appearance |

**Not implemented** (do not assume they exist): group chats, editing messages, reactions, voice notes, push
notifications via FCM/APNs, iOS build, web/desktop clients, a moderation UI for reports, identity-key
verification ("safety numbers").

### 2.2 User journeys
**J1 — Sign up**
1. Operator starts the server: `scripts/linux/Start-Vela.sh` / `-LAN` (or `scripts/windows/Start-Vela.cmd` on Windows).
2. App: Welcome → **Server** → enter the address (USB: `http://127.0.0.1:3000` after `adb reverse tcp:3000 tcp:3000`;
   Wi-Fi: `http://<PC_LAN_IP>:3000`; emulator: `http://10.0.2.2:3000`) → **Connect**. The app calls
   `GET <origin>/api/v1/health` and requires `service: "vela-backend"`.
3. **Create Account**: display name, username (`^[a-z0-9_]{3,30}$`), password (8–128 chars) twice. "Add a
   verified email instead" appears only when `GET /auth/options` reports `emailOtp: true`.
4. The app generates a 43-character recovery code on the phone and shows **Save your account recovery code** →
   **I saved the code** → **Finish & Enter Vela**.
5. `POST /auth/signup` with `recoveryCode`; the server stores only an HMAC of the code and returns tokens.
6. The app creates its X25519 chat key, publishes the public key (`PATCH /users/me {publicIdentityKey}`),
   connects the socket and starts the background service (if enabled).

**J2 — Sign in**
1. **Sign In** → username (a leading `@` is ignored) or email, plus password → `POST /auth/login`
   (device name `Android Device`, platform `ANDROID`).
2. Tokens are stored in Android encrypted shared preferences. If the account already has a published chat key
   that this phone does not hold, a **Link chat keys** banner appears (J6).
3. With email codes enabled the screen also offers **One-Time Code** (`otp/request` → `otp/verify` → `login`
   with `verificationToken`).

**J3 — Start a chat**
1. Chats → **New chat** → **Find people** → type (search is debounced 350 ms) → `GET /users/search?q=`.
2. Tap a person → `POST /conversations/direct {targetUserId}` (returns the existing conversation if there is
   one) → chat screen `/chat/<conversationId>`.

**J4 — Send text and attachments**
1. Typing emits `typing:start` / `typing:stop`; the peer sees "typing…".
2. **Send** → text encrypted with the conversation key → socket `message:send` (acknowledged). If the socket
   fails without a definite rejection, the app retries via `POST /messages` with the same `clientMsgId`.
3. Server stores ciphertext, creates receipts, increments unread, emits `message:new` to both users and stores
   an inbox notification (`notification:new`).
4. Recipient decrypts, emits `message:delivered`; while the chat is visible it marks it read → the sender
   sees ticks.
5. Attachment: pick → encrypt → `POST /media/presign-upload` → `PUT` blob → `POST /media/:id/complete` → send a
   message of type IMAGE / VIDEO / FILE with `attachmentIds: [id]` ([media flow](../architecture.md#media-and-file-flow)).

**J5 — Voice or video call**
1. Chat app bar **Voice call** or **Video call** → socket `call:initiate {conversationId, video}`.
2. Callee receives `call:incoming` (plus a full-screen Android notification when Vela is in the background) →
   **Answer** → `call:accept`.
3. Caller sends the SDP offer, callee answers, ICE candidates are relayed by the server; audio/video flows
   peer-to-peer. Unanswered after 45 s → missed.
4. **End call** → `call:end`; the call appears in the **Calls** tab.

**J6 — Link a second device**
1. Sign in on phone B. It has no chat key → **Link chat keys** banner.
2. Phone A: Settings → **Link chat keys** → shows a private linking code and uploads an encrypted envelope
   (`POST /users/me/chat-link`).
3. Phone B: Settings → **Link chat keys** → enter the code → **Link** (`GET /users/me/chat-link`, decrypt,
   compare with the published public key).
4. No device has the key any more? **Start new keys** (password) — older messages become unreadable, other
   sessions are signed out, contacts see a key-change notice.

**J7 — Account recovery (forgot password)**
1. Sign In → **Forgot password?** → username + saved recovery code + new password (or an email code when enabled).
2. The app generates a replacement code and sends it as `newRecoveryCode` → `POST /auth/recovery/confirm`.
3. Server verifies the old code, stores the new password and the new code hash in one guarded update and
   revokes **all** sessions.
4. The app shows **Your new recovery code**; the old code never works again. Recovery does not touch chat keys.

**J8 — Vault, backup and restore**
1. **Vault** tab → **Create Encrypted Vault** → 4–8 digit PIN or ≥ 8 character password → **Save Recovery Key**
   → **I Saved My Recovery Key**.
2. **Import Media** → photo/video encrypted into app storage. The vault locks when Vela leaves the foreground
   and after inactivity (default 30 s).
3. Backup: Settings → **Vault security** → **Encrypted Cloud Backup** → **Back up now**.
4. Restore on a new phone: Vault tab → **Restore an encrypted backup** → vault recovery key + new PIN.

**J9 — Delete account**
1. Settings → **Delete account** → **Delete account permanently?** → password → `DELETE /users/me`.
2. Server revokes all sessions, anonymises the profile (`deleted_<8 hex>`, "Deleted User"), clears email,
   recovery hash, chat-link envelope and vault backup envelope, soft-deletes vault rows, marks the user's
   uploads DELETED, deletes the user's inbox notifications and removes the stored files (avatar, vault blobs,
   own attachments). The user row stays with status `DELETED`; peers keep the old messages (ciphertext) but
   cannot send new ones (`'This account no longer exists'`).

---

## 3. Status at a glance

| Area | Implemented | Automated tests (2026-12-21 Ubuntu + 2026-12-20 Win) | On a device |
|---|---|---|---|
| Backend build + unit tests | yes | `npm run build` OK; Jest **41/41** (8 suites) | n/a |
| Backend e2e security tests | yes | **4/4** (`test/security.e2e-spec.ts`, mocked Prisma) | n/a |
| Backend full local integration | yes | `node test/local.cjs` **passed** (real PGlite in memory, then restart persistence on disk) | n/a |
| Flutter static analysis | yes | `flutter analyze`: no issues | n/a |
| Flutter tests | yes | **3/3** passed (`two_clients_test.dart`, `vault_crypto_test.dart`, `widget_test.dart`) | n/a |
| Android debug APK | yes | `flutter build apk --debug` OK (`app-debug.apk` ~200 MB / 209,339,402 B clean build; fallback `Android/Vela-Android-debug.apk` 209,410,562 B preserved) | Installed & cold-launched (`+6s342ms`) on a Redmi Note 10 Pro (Android 13) with `adb reverse tcp:3000 tcp:3000` |
| UI, calls media, notifications, foreground service, biometrics, pickers, gallery, permissions | yes | not testable automatically | **UNVERIFIED** |
| iOS | folder only | never built | **UNVERIFIED** |
| Release APK/AAB, PostgreSQL + S3 server mode, SMTP, TURN | code/config exists | never run | **UNVERIFIED** |

Full evidence, history and remaining work: [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md); every command and the manual device checklist: [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md).

---

## 4. Exact versions

**Current workstation toolchain (Ubuntu 26.04.1 LTS, 2026-12-21)** (user-local under `~/.local/vela-tools` via `scripts/linux/tools.sh`) & original PC (Windows 11 Pro, `C:\dev-tools` default — see [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md) & [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md)):

| Tool | Version (this Linux PC / original Windows PC) |
|---|---|
| OS / shell | Ubuntu 26.04.1 LTS (`x86_64`, bash) / Windows 11 Pro, PowerShell 5.1 |
| Node.js / npm | 22.23.1 / 10.9.8 (NVM) · original: 22.24.0 / 10.9.9 |
| Git | 2.53.0 · original: 2.56.0.windows.4 |
| Flutter / Dart / DevTools | 3.50.3 (revision 493b58a7f9, 2026-12-10) / 3.14.3 / 2.61.0 |
| JDK | OpenJDK 17.0.21.1 LTS |
| Android SDK | platforms android-34, 35, 36; build-tools 36.0.0; NDK 28.2.13676358; CMake 3.22.1; cmdline-tools latest (24.0.0); platform-tools 37.0.3 (adb 1.0.41) |

**Android build** (`apps/mobile/android`)

| Item | Value | Source |
|---|---|---|
| Android Gradle Plugin | 9.3.1 | `settings.gradle.kts` |
| Kotlin Gradle plugin | 2.4.20 | `settings.gradle.kts` |
| Gradle wrapper | 9.5.0 (`-all`) | `gradle/wrapper/gradle-wrapper.properties` |
| compileSdk / targetSdk / minSdk / NDK | `flutter.*` defaults = 36 / 36 / 24 / 28.2.13676358 | `app/build.gradle.kts` + Flutter 3.50.3 tool defaults |
| Java / Kotlin JVM target | 17 / 17 | `app/build.gradle.kts` |
| Gradle properties | `-Xmx2560m` (Kotlin `-Xmx1024m`, `workers.max=2`), `android.useAndroidX=true`, `android.newDsl=false`, `android.builtInKotlin=false` | `gradle.properties` |

**Backend packages** (resolved in `apps/backend/package-lock.json`)

| Package | Version | Package | Version |
|---|---|---|---|
| @nestjs/common, core, platform-express, platform-socket.io, websockets, testing | 11.2.13 | @nestjs/cli | 11.0.24 |
| @nestjs/config | 4.0.4 | @nestjs/jwt | 11.0.2 |
| @nestjs/passport | 11.0.5 | @nestjs/throttler | 6.8.0 |
| prisma / @prisma/client | 6.19.3 | @electric-sql/pglite | 0.6.3 |
| @electric-sql/pglite-socket | 0.3.4 | socket.io / socket.io-client (dev) | 4.8.4 |
| @aws-sdk/client-s3, s3-request-presigner | 3.1190.0 | class-validator / class-transformer | 0.14.4 / 0.5.1 |
| helmet | 8.3.1 | nodemailer | 10.6.8 |
| passport / passport-jwt | 0.7.0 / 4.0.1 | typescript | 5.9.3 |
| jest / ts-jest | 29.7.0 / 29.4.15 | supertest | 7.3.2 |
| uuid | 11.1.1 | rxjs / reflect-metadata | 7.8.2 / 0.2.2 |

**App packages** (resolved in `apps/mobile/pubspec.lock`; SDK constraint in `pubspec.yaml`: `>=3.4.0 <4.0.0`,
the lock file requires Dart `>=3.13.0` and Flutter `>=3.47.0`)

| Package | Version | Package | Version |
|---|---|---|---|
| flutter_riverpod / riverpod | 2.6.1 | go_router | 14.8.1 |
| dio | 5.11.1 | socket_io_client / socket_io_common | 3.1.6 / 3.1.1 |
| web_socket | 1.0.1 | cryptography | 2.9.0 |
| flutter_secure_storage | 9.2.4 | flutter_webrtc | 1.8.0 |
| local_auth (local_auth_android) | 2.3.0 (1.0.56) | image_picker | 1.2.4 |
| video_player | 2.14.1 | gal | 2.3.3 |
| path_provider | 2.1.7 | uuid | 4.7.0 |
| intl | 0.20.3 | material_ui / cupertino_icons | 1.14.0 / 1.0.9 |
| flutter_lints (dev) | 5.0.0 | | |

**Optional infrastructure images** (`infra/docker-compose.yml`; not used by any verified test — **UNVERIFIED**):
`postgres:16-alpine`, `redis:7-alpine` (not used by the code), `minio/minio:latest`, `coturn/coturn:4.6-alpine`.

---

## 5. Architecture

One phone app talks to **one server origin** (for example `http://<PC_LAN_IP>:3000`):

| Channel | Path | Used for |
|---|---|---|
| REST (JSON) | `<origin>/api/v1/...` | accounts, profiles, history, uploads/downloads setup, vault, settings |
| Socket.IO | namespace `/realtime` on the same host and port (WebSocket transport only) | live messages, receipts, typing, presence, call signalling, session revocation |
| Object transfer | local mode: `<origin>/api/v1/objects/<signed token>`; S3 mode: presigned bucket URLs | encrypted blobs (attachments, vault backup, avatars) |
| WebRTC | peer-to-peer between the two phones; ICE via STUN (default) and optional TURN | call audio/video (never passes through the Vela server) |

```mermaid
flowchart LR
  subgraph PHONE ["Android phone - Flutter app (apps/mobile)"]
    UI["Screens: Riverpod + go_router"]
    E2EE["E2eeService and vault crypto"]
    API["ApiClient (Dio)"]
    SOCK["SocketService (socket_io_client)"]
    RTC["CallController (flutter_webrtc)"]
    NATIVE["Kotlin: VelaPlatform, VelaConnectionService, VelaFileProvider"]
    SEC[("flutter_secure_storage")]
  end
  subgraph SERVER ["Vela backend - NestJS (apps/backend)"]
    REST["REST controllers /api/v1"]
    GW["RealtimeGateway, namespace /realtime"]
    MODS["Auth, Users, Privacy, Conversations, Messages, Media, Calls, Vault, Notifications"]
    OBJ["ObjectsController /api/v1/objects/:token"]
    PRISMA["PrismaService"]
  end
  DB[("PGlite via pglite-socket (local) or PostgreSQL")]
  FILES[("VELA_DATA/objects (local) or S3-compatible bucket")]
  ICESRV["STUN by default, optional TURN (coturn)"]
  SMTP["Optional SMTP server for email codes"]
  PEER["Other phone"]
  UI --> E2EE
  UI --> API
  UI --> SOCK
  UI --> RTC
  E2EE --> SEC
  API -->|"HTTP(S) JSON, Bearer token"| REST
  API -->|"PUT/GET encrypted blobs (local mode)"| OBJ
  API -->|"PUT/GET presigned URLs (S3 mode)"| FILES
  SOCK -->|"Socket.IO over WebSocket"| GW
  REST --> MODS
  GW --> MODS
  MODS --> PRISMA
  PRISMA --> DB
  OBJ --> FILES
  MODS -->|"sign links, check size, delete"| FILES
  MODS -.->|"optional"| SMTP
  RTC <-->|"SRTP audio/video, peer-to-peer"| PEER
  RTC -.->|"ICE"| ICESRV
  NATIVE -.->|"keeps process and socket alive"| SOCK
```

**Process model (important for scaling and debugging)**
- The backend is **one Node.js process**. Socket rooms (`user:<userId>`), the per-user socket registry used
  for presence, ringing timers and the in-process event emitters (`session-events.ts`, `realtime-events.ts`)
  live in memory. There is no Redis adapter, so **running several backend instances is not supported**.
- Local mode (`scripts/local.cjs`) starts PGlite in the same process, exposes it to Prisma through
  `pglite-socket` on `127.0.0.1` with a random port and `connection_limit=1`, then `require('../dist/main').bootstrap()`.
  Server mode uses an external PostgreSQL via `DATABASE_URL` (**UNVERIFIED**, see [deployment.md](../deployment.md)).
- On Android, `MainActivity` (a `FlutterFragmentActivity`) uses a cached Flutter engine with id `vela_main`
  that is not destroyed with the activity; `VelaConnectionService` (foreground service type `remoteMessaging`)
  keeps the process — and with it the Dart socket — alive in the background.

---

## 6. Design decisions

ADR-style summary. Status of every decision: **accepted** (in force on 2026-12-20). Do not reopen without a
concrete reason (see [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md) "Decisions in force").

| # | Decision | Why | Consequences / trade-offs |
|---|---|---|---|
| D1 | **Local mode = PGlite + plain files** (`scripts/local.cjs`) | zero cost, no Docker or PostgreSQL install, one folder holds everything | single process, one DB connection; data folder `<VELA_DATA>` must be backed up and migrated as a unit ([DATA_MIGRATION.md](DATA_MIGRATION.md)) |
| D2 | **Same Prisma schema and SQL migrations for PGlite and PostgreSQL**; local mode applies migrations itself (table `_vela_migration`) | one code path; no Prisma CLI needed at runtime | migrations must be plain additive SQL that PGlite accepts; server mode uses `prisma migrate deploy` (**UNVERIFIED**) |
| D3 | **No phone numbers / SMS** | SMS costs money and leaks identity | `OtpChannel.PHONE` and `users.phone_e164` remain in the schema for compatibility only |
| D4 | **Recovery code** instead of contact verification | account recovery without email or phone | 43-char base64url code generated on the phone, shown once, stored as HMAC; rotated on every use |
| D5 | **Email OTP optional, default `off`** | zero cost; own SMTP server only | `console` driver is development-only and refused when `NODE_ENV=production` |
| D6 | **Socket.IO + REST fallback with idempotent `clientMsgId`** | live delivery with acknowledgements; retries never duplicate | unique key `(senderId, clientMsgId)` in `messages` is load-bearing |
| D7 | **No push service (FCM/APNs)** | needs Google/Apple accounts; zero-cost rule | messages arrive only while the process lives; Android foreground service + in-app inbox instead |
| D8 | **E2EE = static X25519 identity per account + HKDF-SHA256 + AES-256-GCM** | simple, robust with multi-device via key linking | no forward secrecy, no per-message ratchet, peer keys not pinned ([security model](../security-model.md#3-end-to-end-encrypted-chats)) |
| D9 | **Server never sees plaintext** (messages, attachments, file names, vault) | privacy | server sees metadata: who talks to whom, when, sizes, attachment category; profile photos are not encrypted |
| D10 | **Short-lived signed object links** | the server API never streams plaintext and links leak little | local links are JWTs signed with a random per-process key (invalid after restart); upload links 300–900 s, downloads 300 s |
| D11 | **Release build still debug-signed** | no keystore exists yet; keys must never enter the repository | not distributable; see [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md) |
| D12 | **`scripts/windows/tools.ps1` & `scripts/linux/tools.sh` portable tools folders** (`VELA_TOOLS_ROOT`) | works without admin installs; missing folders are skipped | any normal installation on PATH also works |
| D13 | **Vault is local-first** with its own key hierarchy and recovery key | vault must survive chat-key resets and work offline | independent from the chat identity key; backup only when the user turns it on |
| D14 | **Custom WebSocket connector** (`quiet_close_web_socket.dart`) instead of patching `socket_io_client` | an asynchronous close error could not be caught (M31) | patches inside the pub cache would be lost on reinstall |
| D15 | **Background connection on by default** (Android) | otherwise nothing arrives when the app is in the background | permanent "Vela is running" notification; user can switch it off |

---

## 7. Folder structure and key files

```text
<PROJECT_ROOT>/
├── README.md, package.json, .gitignore   project overview, monorepo scripts, ignore rules
├── Android/                              local fallback APK (excluded from Git)
├── backups/                              local transfer archives and backup APK (excluded from Git)
├── scripts/
│   ├── linux/                            `tools.sh`, `Setup-Vela.sh`, `Start-Vela.sh`, `Start-Vela-LAN.sh`,
│   │                                     `Start-Vela-Tunnel.sh`, `Stop-Vela.sh`, `Stop-Vela-Tunnel.sh`,
│   │                                     `Check-Vela-Health.sh`, `Build-Vela-APK.sh`, `Test-Vela.sh`
│   ├── windows/                          `tools.ps1`, `Start-Vela.cmd`, `Start-Vela.ps1`, `Export-VelaHandover.ps1`
│   └── dev/                              `vela-progress.cjs`
├── docs/
│   ├── ai/                               all AI onboarding, rules, context, progress, setup, verification,
│   │                                     runbook & starter prompt (`INITIAL_PROMPT.md`, `START_HERE.md`, ...)
│   └── *.md                              technical references (architecture, security, API, deployment, ...)
├── infra/
│   ├── docker-compose.yml                optional PostgreSQL 16, Redis 7 (unused), MinIO, coturn
│   ├── coturn/turnserver.conf            TURN example (use-auth-secret, 3478/5349, relay 49152-65535)
│   └── env/backend.env.example           production environment template
└── apps/
    ├── backend/                          NestJS server
    │   ├── src/                          main.ts, app.module.ts, storage.ts, common/, prisma/, modules/
    │   ├── prisma/                       schema.prisma, migrations/
    │   ├── scripts/local.cjs             local mode launcher (PGlite + files + secrets)
    │   ├── test/                         local.cjs (integration), security.e2e-spec.ts, jest-e2e.json
    │   ├── .env.example, .env.local.example   templates (real .env files are never archived)
    │   └── .vela/                        LOCAL SERVER DATA - not in archive, never delete
    └── mobile/                           Flutter app
        ├── lib/                          main.dart, app/, core/, features/
        ├── test/                         two_clients_test.dart, vault_crypto_test.dart, widget_test.dart
        ├── integration/                  empty folder
        ├── android/                      Gradle files, AndroidManifest.xml, Kotlin in app/src/main/kotlin/app/vela/vela_mobile/
        ├── ios/                          generated Flutter iOS project (never built)
        └── pubspec.yaml, pubspec.lock
```

`apps/backend/src/modules/` contains `auth, calls, conversations, health, media, messages, notifications,
privacy, realtime, users, vault`. `apps/mobile/lib/core/` contains `config, crypto, network, platform, storage,
theme, widgets`; `apps/mobile/lib/features/` contains `auth, calls, chat, home, media, settings, users, vault`
(each split into `data/` and/or `presentation/`).

**Backend key files** (`apps/backend/...`)

| File | Responsibility |
|---|---|
| `src/main.ts` | `bootstrap()`: production secret checks, `helmet()`, CORS, global prefix `api/v1`, `ValidationPipe` (whitelist, forbid unknown fields, transform), listen on `HOST`/`PORT` |
| `src/app.module.ts` | wires all modules; global `ThrottlerGuard` (120 requests / 60 s per client) |
| `src/storage.ts` | object-key rules, signed transfer links, local `ObjectsController`, S3 presigning, size checks, deletion |
| `scripts/local.cjs` | local mode: `secrets.json`, PGlite, migrations, `pglite-socket`, housekeeping, starts `dist/main` |
| `prisma/schema.prisma`, `prisma/migrations/` | data model (16 models) and 3 SQL migrations |
| `src/modules/auth/auth.service.ts` | sign-up, login, refresh rotation, OTP, recovery, password change, sessions |
| `src/modules/auth/strategies/jwt.strategy.ts` | access-token check + live session/account check on **every** request |
| `src/modules/auth/session-events.ts` | in-process `revoke` event → sockets get `session:revoked` and are disconnected |
| `src/modules/users/users.service.ts` | profile, avatar, search, chat-link envelope, identity-key reset, account deletion |
| `src/modules/conversations/conversations.service.ts` | conversation list, direct conversation, history paging, mark read |
| `src/modules/messages/messages.service.ts`, `message-view.ts` | send (dedupe, block and attachment checks), receipts, delete; per-viewer message shape |
| `src/modules/realtime/realtime.gateway.ts` | Socket.IO auth, rooms, presence, every socket event, call signalling, per-socket rate limits |
| `src/modules/realtime/realtime-events.ts` | in-process bus: `conversation:read`, `messages:delivered`, `identity:changed` |
| `src/modules/calls/calls.service.ts` | ICE servers and TURN credentials, call state machine, call history |
| `src/modules/media/media.service.ts` | chat attachment presign / complete / download |
| `src/modules/vault/vault.service.ts` | vault backup envelope, backed-up items, album endpoints |
| `src/modules/notifications/notifications.service.ts` | in-app inbox rows (no push delivery) |
| `src/modules/health/health.controller.ts` | `GET /api/v1/health` with a `SELECT 1` database check |
| `src/common/crypto/password.util.ts` | scrypt password hashing, 6-digit OTP generation, HMAC-SHA256 helpers |
| `test/local.cjs` | full integration test against a real in-memory PGlite, plus a restart-persistence check |

**App key files** (`apps/mobile/...`)

| File | Responsibility |
|---|---|
| `lib/main.dart` | `AppConfig.initialize()` then `ProviderScope(VelaApp)` |
| `lib/app/app.dart`, `lib/app/router.dart` | themes, notification-tap routing, incoming-call navigation; all routes and auth redirects |
| `lib/core/config/app_config.dart` | server address (`vela_host`), `--dart-define=VELA_API_URL`, `transferUrl()` |
| `lib/core/network/api_client.dart` | Dio client, Bearer header, refresh-once-and-retry, error parsing |
| `lib/core/network/socket_service.dart` | Socket.IO client, reconnect/backoff, acks, Android alert bridge |
| `lib/core/network/quiet_close_web_socket.dart` | WebSocket connector that swallows the close error (M31) |
| `lib/core/crypto/e2ee_service.dart` | chat E2EE, attachment key wrapping, device linking, chat-key reset |
| `lib/core/storage/secure_token_storage.dart` | token and cached-profile storage keys |
| `lib/core/platform/background_connection.dart`, `device_files.dart` | method channels to Kotlin (background service, file pick/save/open) |
| `lib/features/auth/...` | welcome, login, signup, recovery screens; `AuthController`; `AuthRepository`; `account_code.dart` |
| `lib/features/chat/...` | conversation list and thread controllers/screens; `inbox.dart` |
| `lib/features/media/data/media_repository.dart` | encrypted upload/download of attachments, temporary decrypted files |
| `lib/features/calls/presentation/call_controller.dart` | WebRTC call state machine |
| `lib/features/vault/data/` | `vault_crypto_service.dart`, `vault_storage_service.dart`, `vault_models.dart` |
| `lib/features/settings/presentation/` | settings, sessions, privacy, blocked users, edit profile, `link_device.dart` |
| `android/app/src/main/kotlin/app/vela/vela_mobile/` | `MainActivity.kt`, `VelaPlatform.kt`, `VelaConnectionService.kt`, `VelaFileProvider.kt` |
| `android/app/src/main/AndroidManifest.xml` | permissions, foreground service, file provider, `allowBackup="false"` |

---

## 8. Backend and app communication

### 8.1 REST conventions
| Topic | Rule (source) |
|---|---|
| Base URL | `<origin>/api/v1`. Prefix from `API_PREFIX` (default `api/v1`, `src/main.ts`); the app always appends `/api/v1` (`app_config.dart`), so **do not change the prefix**. No other API versioning exists. |
| Auth header | `Authorization: Bearer <accessToken>` (JWT `{sub, sid, type: "access"}`, 15 min). `jwt.strategy.ts` also checks on every request that the session is not revoked and the account is `ACTIVE`. |
| Validation | global `ValidationPipe` with `whitelist` + `forbidNonWhitelisted` + `transform`: unknown JSON fields → 400. DTOs live in each module's `dto/` folder. |
| Error format | NestJS default (no custom filter): `{"statusCode": 400, "message": "text" or ["text", ...], "error": "Bad Request"}`. The app's `ApiClient.parseError` shows `message` (or its first element) and maps 429, 5xx and network errors to friendly text. |
| Rate limits | global 120 requests / 60 s per client IP (`app.module.ts`); 5/min: `otp/request`, `signup`, `recovery/confirm`, `recovery/rotate`, `DELETE users/me`, `users/me/identity-key/reset`; 10/min: `otp/verify`, `login`; `GET health` is exempt. |
| CORS | `CORS_ORIGIN` (comma list); default: no cross-origin access (the Android app does not need CORS). |
| App timeouts | connect 12 s, receive 20 s (`api_client.dart`); server check when entering an address: 5 s. |

**Endpoint overview** (full shapes: [api-spec.md](../api-spec.md), per feature: [CORE_FUNCTIONALITY.md](CORE_FUNCTIONALITY.md)).
All routes except `auth/options`, `otp/*`, `signup`, `login`, `refresh`, `recovery/confirm`, `health` and
`objects/:token` require the Bearer token.

| Group | Routes (relative to `/api/v1`) |
|---|---|
| auth | `GET auth/options`; `POST auth/otp/request`, `auth/otp/verify`, `auth/signup`, `auth/login`, `auth/refresh`, `auth/logout`, `auth/recovery/confirm`, `auth/recovery/rotate`, `auth/password/change`; `GET auth/sessions`; `DELETE auth/sessions` (all others); `DELETE auth/sessions/:id` |
| users | `GET`/`PATCH users/me`; `DELETE users/me` (body `{password}`); `POST users/me/avatar-upload-url`; `POST`/`GET users/me/chat-link`; `POST users/me/identity-key/reset`; `GET users/search?q=`; `GET users/:id`; `GET users/:id/avatar` |
| privacy | `GET`/`PATCH privacy`; `GET blocks`; `POST`/`DELETE blocks/:userId`; `POST reports` |
| conversations | `GET conversations`; `POST conversations/direct`; `GET conversations/:id`; `GET conversations/:id/messages?cursor=&limit=`; `POST conversations/:id/read` |
| messages | `POST messages` (REST fallback for sending); `DELETE messages/:id?scope=me` or `scope=everyone` |
| media | `POST media/presign-upload`; `POST media/:id/complete`; `GET media/:id/presign-download` |
| calls | `GET calls/ice-servers`; `GET calls/history` (latest 50) |
| vault | `GET vault/sync`; `POST vault/recovery`; `POST vault/albums`; `PATCH`/`DELETE vault/albums/:id`; `POST vault/items/presign-upload`; `POST vault/items`; `GET vault/items/:id/presign-download`; `DELETE vault/items/:id` |
| notifications | `POST notifications/push-token`; `GET notifications` (latest 50); `GET notifications/unread-count`; `POST notifications/read-all`; `POST notifications/:id/read` |
| objects (local mode only) | `PUT`/`GET objects/:token` |
| health | `GET health` → `{status: "ok", service: "vela-backend", database: "ok", timestamp}` or 503 `{status: "degraded", ..., database: "unreachable"}` |

### 8.2 Tokens and refresh (client side)
- Storage keys (`secure_token_storage.dart`): `vela_access_token`, `vela_refresh_token`, `vela_session_id`,
  `vela_cached_me` (Android encrypted shared preferences).
- On a 401 the `ApiClient` refreshes **once** (one shared in-flight refresh for parallel requests) and retries.
  Auth-flow paths never trigger a refresh (`/auth/refresh`, `/auth/login`, `/auth/otp/`, `/auth/password`,
  `/auth/recovery`, `/users/me/identity-key`, `DELETE /users/me`).
- The refresh is treated as rejected only on 401/403 → storage cleared → back to Welcome. Network errors keep
  the tokens (offline start uses the cached profile).
- Socket handshakes use `freshAccessToken()`, which refreshes when less than 60 s of validity remain.

```mermaid
sequenceDiagram
  autonumber
  participant App as App (ApiClient)
  participant Auth as Backend auth routes
  participant DB as Database
  App->>Auth: POST /auth/login {identifier, password, deviceName, platform}
  Auth->>DB: verify scrypt hash, create DeviceSession
  Auth->>DB: store HMAC(R1) as refreshTokenHash (compare-and-set)
  Auth-->>App: accessToken A1 (15 min), refreshToken R1 (30 days), user, sessionId
  App->>Auth: GET /conversations with Bearer A1
  Auth-->>App: 401 after A1 expired
  App->>Auth: POST /auth/refresh {refreshToken: R1}
  Auth->>DB: session active, user ACTIVE, HMAC(R1) equals stored hash
  Auth->>DB: update hash to HMAC(R2) only where hash is still HMAC(R1)
  Auth-->>App: accessToken A2, refreshToken R2
  App->>Auth: retry GET /conversations with Bearer A2
  Note over App,Auth: Reuse detection
  App->>Auth: POST /auth/refresh {refreshToken: R1} replayed later
  Auth->>DB: HMAC(R1) differs from stored hash, set revokedAt
  Auth-->>App: 401 Refresh token reuse detected (session revoked)
  Note over Auth: revoke event, sockets of the session get session:revoked
```

Exact server strings: `'Refresh token reuse detected; session revoked'` (hash mismatch) and
`'Session token no longer current'` (lost the compare-and-set race), both in `auth.service.ts`.

### 8.3 Socket.IO conventions
| Topic | Rule (source) |
|---|---|
| URL | `<scheme>://<host>[:port]/realtime` derived from the API base URL; transports `['websocket']`, `forceNew`, auto-connect off (`socket_service.dart`) |
| Auth | handshake `auth: {token: <access token>}` (or `Authorization: Bearer` header). Middleware verifies the JWT type `access` and that the session is live; failure → `connect_error` with message `unauthorized` and `data.code = "unauthorized"` → the app refreshes and reconnects |
| Rooms | every socket joins `user:<userId>`; all events are sent to user rooms (all devices of a user) |
| Acks | every client → server event returns `{ok: true, ...}` or `{ok: false, error, status?}`. `status` < 500 means a definite rejection (do not retry); generic errors: `'Unauthorized'`, `'Too many requests. Slow down.'`, `'Invalid payload'`, `'Request failed'`. App ack timeout: 8 s |
| Rate limits | per socket, `[max events, window]`: send 30/10 s, receipt 300/10 s, read 60/10 s, typing 30/10 s, callControl 20/10 s, callInitiate 6/60 s, signal 40/10 s, ice 400/10 s, sync 10/60 s. More than 5× the limit in one window → socket disconnected |
| Reconnect | library reconnection delay 1–10 s; after a server-side disconnect or rejected handshake the app backs off `min(30, 2^min(attempt, 5))` seconds; on every connect the app emits `message:delivered-all` and resyncs open chats |
| Revocation | `session:revoked` then disconnect for revoked sessions (logout elsewhere, password change/reset, key reset, account deletion) |

### 8.4 Signed object links (`apps/backend/src/storage.ts`)
- Object keys must match `^(avatars|chat-media|vault-blobs)\/[\w-]+\/[\w-]+(?:\.[\w-]+)+$`.
- **Local mode** (`STORAGE_DRIVER=local`): upload/download URLs are `/objects/<JWT>`; the JWT grant holds
  `{key, method, size?, mime?}` and is signed with a random key created at process start (links die on restart).
  The app turns them into absolute URLs with `AppConfig.transferUrl()`.
  - `PUT`: method must match, `Content-Length` 1 … 250 MiB, equal to the granted size (or ≤ 5,000,000 bytes if
    no size was granted), `Content-Type` equal to the granted MIME; written to a `.part` file, then hard-linked
    into place (an existing object is never overwritten).
  - `GET`: streamed as `application/octet-stream` with `Cache-Control: private, no-store`.
  - Bad/expired token → 403 `'Invalid or expired transfer link'`; in S3 mode the route returns 404.
- **S3 mode** (any other `STORAGE_DRIVER`): AWS SDK presigned URLs against `S3_ENDPOINT` / `S3_BUCKET`
  (**UNVERIFIED**; the backend does not create the bucket).
- Lifetimes: avatar upload 300 s; attachment and vault uploads 900 s; downloads 300 s. Files are stored on disk
  at `<VELA_DATA>/objects/<key>`.

---

## 9. Database

PostgreSQL dialect via Prisma (`apps/backend/prisma/schema.prisma`, `provider = "postgresql"`, URL from
`DATABASE_URL`). Local mode feeds the same schema to PGlite. All ids are UUIDs.

**Enums:** `AccountStatus` (ACTIVE, SUSPENDED, DELETED) · `OtpChannel` (EMAIL, PHONE) · `OtpPurpose` (SIGNUP,
LOGIN, RECOVERY, VERIFY_CONTACT) · `DevicePlatform` (IOS, ANDROID, WEB) · `ConversationType` (DIRECT) ·
`MessageType` (TEXT, IMAGE, VIDEO, SYSTEM, FILE) · `MediaStatus` (PENDING, READY, DELETED) · `CallStatus`
(RINGING, CONNECTED, REJECTED, MISSED, ENDED, FAILED) · `VaultMediaType` (IMAGE, VIDEO) · `VisibilityScope`
(EVERYONE, CONTACTS, NOBODY) · `NotificationType` (NEW_MESSAGE, MISSED_CALL, INCOMING_CALL, SECURITY_ALERT).

| Model → table | Purpose | Key fields | Relations (on delete) |
|---|---|---|---|
| `User` → `users` | account | `email?` unique, `phoneE164?` unique (unused), `passwordHash` (scrypt), `recoveryHash?` (HMAC), `chatEnvelope?` (device-link envelope), `vaultRecovery?` (vault backup envelope), `isVerified`, `status` | parent of all user-owned rows |
| `UserProfile` → `user_profiles` | public profile and chat key | PK `userId`, `username` unique (≤ 40), `displayName`, `bio?`, `avatarObjectKey?`, `publicIdentityKey?`, `signedPreKey?` (unused), `isOnline`, `lastSeenAt?` | User (cascade) |
| `OtpVerification` → `otp_verifications` | email one-time codes | `identifier`, `channel`, `purpose`, `codeHash`, `attempts`, `expiresAt`, `redeemedAt?`, `consumedAt?` | none |
| `DeviceSession` → `device_sessions` | one row per signed-in device | `deviceName`, `platform`, `refreshTokenHash`, `fcmToken?`/`voipToken?` (stored, unused), `ipHash?`, `lastActiveAt`, `revokedAt?` | User (cascade) |
| `Conversation` → `conversations` | a 1:1 conversation | `type` (DIRECT), `directPairKey?` unique (`<smaller id>:<larger id>`), `lastMessageId?` (plain column, no FK), `lastMessageAt?` | parent of participants, messages, calls |
| `ConversationParticipant` → `conversation_participants` | membership + per-user state | PK (`conversationId`, `userId`), `unreadCount`, `lastReadMessageId?`, `mutedUntil?`, `archivedAt?` (both unused by the app) | Conversation (cascade), User (cascade) |
| `Message` → `messages` | encrypted message | `clientMsgId`, `type`, `ciphertext`, `nonce?`, `ephemeralPubKey?`, `replyToId?`, `deletedForEveryoneAt?`; **unique (`senderId`, `clientMsgId`)** | Conversation (cascade), sender User (cascade), replyTo Message (set null) |
| `MessageReceipt` → `message_receipts` | per-recipient delivered/read/deleted-for-me | PK (`messageId`, `userId`), `deliveredAt?`, `readAt?`, `deletedAt?` | Message (cascade), User (cascade) |
| `MediaAttachment` → `media_attachments` | encrypted attachment metadata | `objectKey`, `thumbObjectKey?` (never used by the app), `mimeType`, `sizeBytes` (BigInt), `width?`, `height?`, `durationMs?`, `mediaKeyEncrypted?`, `sha256?`, `status` | Message (set null), uploader User (cascade) |
| `CallHistory` → `call_history` | call record (no voice/video flag) | `callerId`, `calleeId`, `status`, `startedAt`, `connectedAt?`, `endedAt?`, `durationSeconds` | Conversation (cascade), caller/callee User (cascade) |
| `VaultAlbum` → `vault_albums` | server album rows (API exists; the app keeps albums inside its encrypted catalog instead) | `encryptedNameBlob`, `nonce`, `sortOrder`, `deletedAt?` | User (cascade) |
| `VaultItem` → `vault_items` | backed-up vault item; `id` = the phone's item id | `albumId?`, `mediaType`, `blobObjectKey`, `encryptedMetaBlob`, `metaNonce`, `blobSizeBytes` (BigInt), `deletedAt?` (soft delete) | User (cascade), VaultAlbum (set null) |
| `UserPrivacySettings` → `user_privacy_settings` | privacy switches | PK `userId`; `lastSeenVisibility`, `onlineVisibility`, `allowCallsFrom` (default EVERYONE); `readReceiptsEnabled`, `notifyMessages`, `notifyCalls` (default true); `vaultBackupEnabled` (default false, unused by the app) | User (cascade) |
| `BlockedUser` → `blocked_users` | blocks | PK (`blockerId`, `blockedId`), `createdAt` | both Users (cascade) |
| `UserReport` → `user_reports` | abuse reports (no moderation UI) | `reporterId`, `reportedUserId`, `messageId?` (no FK), `reason` (≤ 120), `details?` (≤ 1000) | both Users (cascade) |
| `Notification` → `notifications` | in-app inbox | `type`, `title` (≤ 120), `bodyPreview` (≤ 240), `payloadJson`, `deliveredAt?`, `readAt?` | User (cascade) |

```mermaid
erDiagram
  User ||--o| UserProfile : "has"
  User ||--o| UserPrivacySettings : "has"
  User ||--o{ DeviceSession : "signs in on"
  User ||--o{ ConversationParticipant : "is member"
  Conversation ||--o{ ConversationParticipant : "has members"
  Conversation ||--o{ Message : "contains"
  User ||--o{ Message : "sends"
  Message |o--o{ Message : "reply to"
  Message ||--o{ MessageReceipt : "has receipts"
  User ||--o{ MessageReceipt : "receives"
  Message |o--o{ MediaAttachment : "carries"
  User ||--o{ MediaAttachment : "uploads"
  Conversation ||--o{ CallHistory : "has calls"
  User ||--o{ CallHistory : "caller or callee"
  User ||--o{ VaultAlbum : "owns"
  User ||--o{ VaultItem : "owns"
  VaultAlbum |o--o{ VaultItem : "groups"
  User ||--o{ BlockedUser : "blocker or blocked"
  User ||--o{ UserReport : "reporter or reported"
  User ||--o{ Notification : "inbox"
  User {
    uuid id PK
    string email UK
    string phoneE164 UK
    string passwordHash
    string recoveryHash
    string chatEnvelope
    string vaultRecovery
    boolean isVerified
    AccountStatus status
  }
  UserProfile {
    uuid userId PK, FK
    string username UK
    string displayName
    string avatarObjectKey
    string publicIdentityKey
    boolean isOnline
    datetime lastSeenAt
  }
  UserPrivacySettings {
    uuid userId PK, FK
    VisibilityScope lastSeenVisibility
    VisibilityScope onlineVisibility
    VisibilityScope allowCallsFrom
    boolean readReceiptsEnabled
    boolean notifyMessages
    boolean notifyCalls
    boolean vaultBackupEnabled
  }
  OtpVerification {
    uuid id PK
    string identifier
    OtpChannel channel
    OtpPurpose purpose
    string codeHash
    int attempts
    datetime expiresAt
    datetime redeemedAt
    datetime consumedAt
  }
  DeviceSession {
    uuid id PK
    uuid userId FK
    string deviceName
    DevicePlatform platform
    string refreshTokenHash
    datetime lastActiveAt
    datetime revokedAt
  }
  Conversation {
    uuid id PK
    ConversationType type
    string directPairKey UK
    uuid lastMessageId
    datetime lastMessageAt
  }
  ConversationParticipant {
    uuid conversationId PK, FK
    uuid userId PK, FK
    int unreadCount
    uuid lastReadMessageId
  }
  Message {
    uuid id PK
    uuid conversationId FK
    uuid senderId FK
    string clientMsgId "unique together with senderId"
    MessageType type
    string ciphertext
    string nonce
    string ephemeralPubKey
    uuid replyToId FK
    datetime deletedForEveryoneAt
  }
  MessageReceipt {
    uuid messageId PK, FK
    uuid userId PK, FK
    datetime deliveredAt
    datetime readAt
    datetime deletedAt
  }
  MediaAttachment {
    uuid id PK
    uuid messageId FK
    uuid uploaderId FK
    string objectKey
    string mimeType
    bigint sizeBytes
    string mediaKeyEncrypted
    string sha256
    MediaStatus status
  }
  CallHistory {
    uuid id PK
    uuid conversationId FK
    uuid callerId FK
    uuid calleeId FK
    CallStatus status
    datetime connectedAt
    int durationSeconds
  }
  VaultAlbum {
    uuid id PK
    uuid userId FK
    string encryptedNameBlob
    datetime deletedAt
  }
  VaultItem {
    uuid id PK
    uuid userId FK
    uuid albumId FK
    VaultMediaType mediaType
    string blobObjectKey
    string encryptedMetaBlob
    bigint blobSizeBytes
    datetime deletedAt
  }
  BlockedUser {
    uuid blockerId PK, FK
    uuid blockedId PK, FK
  }
  UserReport {
    uuid id PK
    uuid reporterId FK
    uuid reportedUserId FK
    uuid messageId
    string reason
  }
  Notification {
    uuid id PK
    uuid userId FK
    NotificationType type
    string title
    string bodyPreview
    json payloadJson
    datetime readAt
  }
```

**Migrations and policy**
| Folder (`apps/backend/prisma/migrations/`) | Content |
|---|---|
| `20261220000000_initial/` | all tables, enums and indexes (MessageType without FILE, users without `chat_envelope`) |
| `20261220000100_chat_link/` | `ALTER TABLE "users" ADD COLUMN "chat_envelope" TEXT;` |
| `20261221000000_file_messages/` | `ALTER TYPE "MessageType" ADD VALUE IF NOT EXISTS 'FILE';` (folder name carries the next day's date) |
| `migration_lock.toml` | `provider = "postgresql"` |

- **Additive only**: new folder with a later timestamp than `20261221000000`; no `DROP`, no destructive
  changes; never `prisma migrate reset` / `prisma db push` against real data.
- **Local mode** applies migrations itself: `scripts/local.cjs` creates `_vela_migration (name text PRIMARY KEY)`,
  runs every not-yet-applied folder's `migration.sql` in name order, each inside a transaction.
- **Server mode**: `npx prisma migrate deploy` per [deployment.md](../deployment.md) (**UNVERIFIED**).
  Prisma tracks applied migrations in its own table, not in `_vela_migration`; moving a local database to
  PostgreSQL is not automated — see [DATA_MIGRATION.md](DATA_MIGRATION.md).
- On every local start, housekeeping SQL resets `user_profiles.is_online` and marks `RINGING`/`CONNECTED` calls
  as `FAILED` (a restart ends all calls).

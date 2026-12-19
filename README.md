# Vela — Private Messaging, Video Calling & Encrypted Vault

Vela is a cross-platform mobile messaging platform (**Flutter** for Android & iOS) backed by a modular **NestJS + PostgreSQL + Socket.IO + WebRTC + S3** architecture.

## Implemented Capabilities
- **Phase 1 — Auth & Accounts:** Email/Phone + 6-digit OTP verification, signup, password & OTP login, rotating refresh tokens per `DeviceSession`, password recovery (revokes all sessions), user search, profile editing, avatar pre-signed upload, account deletion.
- **Phase 2 — Private Real-Time Messaging:** 1:1 chats, Socket.IO `/realtime` gateway, X25519 + HKDF + AES-256-GCM client-side E2EE, sent/delivered/read receipts, typing indicators, online & last-seen presence, reply, delete for me/everyone, local decrypted search, block & report.
- **Phase 3 — Media Sharing:** Pre-signed S3/MinIO uploads & downloads with client-side AES-256-GCM encryption, camera/gallery selection, pre-send preview, upload/download progress bars, fullscreen photo viewer, in-app video player, and Save to Gallery.
- **Phase 4 — 1:1 WebRTC Video Calling:** `flutter_webrtc` + Socket.IO signaling (`call:initiate`, `call:accept`, `call:reject`, `call:offer`, `call:answer`, `call:ice-candidate`, `call:end`), ephemeral HMAC STUN/TURN (`coturn`) credentials, mute/camera/flip controls, reconnection state, duration timer, and missed-call history/notifications.
- **Phase 5 — Zero-Knowledge Secure Vault:** Local AES-256-GCM per-item encryption, 256-bit Vault Master Key wrapped via PBKDF2-HMAC-SHA256 (210k iterations) + iOS Keychain / Android Keystore (`local_auth` biometrics), 256-bit offline Recovery Key, private albums, import/move/export, `.nomedia` isolation, immediate background auto-lock & configurable inactivity timer, optional zero-knowledge encrypted cloud backup.
- **Phase 6 & 7 — Notifications, Privacy & Security:** FCM/APNs token registry, privacy settings (`lastSeen`, `online`, `readReceipts`, `allowCallsFrom`, notification toggles), Helmet, strict DTO whitelisting, rate limiting, and automated unit + e2e security tests.

## Quick Start (Backend)
1. Copy `infra/env/backend.env.example` to `apps/backend/.env` and set secrets/credentials (S3/MinIO, TURN, FCM/APNs).
2. Start PostgreSQL, Redis, MinIO, and coturn:
   ```bash
   docker compose -f infra/docker-compose.yml up -d
   ```
3. Install, generate Prisma client, migrate, and run backend:
   ```bash
   cd apps/backend
   npm install
   npx prisma generate
   npx prisma migrate dev
   npm run start:dev
   ```
4. Run automated backend tests:
   ```bash
   npm --prefix apps/backend run build
   npm --prefix apps/backend test
   npm --prefix apps/backend run test:e2e
   ```

## Quick Start (Flutter Mobile)
1. Ensure Flutter SDK (`>=3.4.0`) is installed.
2. Fetch packages & run tests:
   ```bash
   cd apps/mobile
   flutter pub get
   flutter analyze
   flutter test
   ```
3. Run on Android/iOS emulator/device:
   ```bash
   flutter run --dart-define=VELA_API_URL=http://10.0.2.2:3000/api/v1
   ```

# Vela Security & Privacy Model

## 1. Transport & API Security
- TLS 1.2/1.3 enforced in production for HTTPS and WSS (Socket.IO).
- Strict DTO validation (`class-validator` with `whitelist: true` and `forbidNonWhitelisted: true`).
- Per-endpoint rate limiting (`@nestjs/throttler`) especially on OTP requests, OTP verification, login, and password recovery.
- Helmet security headers and strict CORS policy.
- Sensitive fields (`passwordHash`, `refreshTokenHash`, `codeHash`, raw tokens, private keys) are never logged or returned in API responses.

## 2. Authentication & Session Integrity
- Passwords hashed with **Argon2id** (via `argon2` or Node crypto `scrypt` fallback if native addon unavailable—we use `scrypt` with high cost or `argon2` consistently).
- OTP codes are 6-digit CSPRNG codes stored only as HMAC-SHA256 hashes with 5-minute TTL and max 5 verification attempts.
- Short-lived JWT access tokens (15m) + rotating opaque/JWT refresh tokens stored as SHA-256 hashes in `device_sessions`.
- Refresh token reuse or session revocation immediately invalidates compromised sessions.

## 3. End-to-End Encrypted Messaging (Phase 2)
- Each user generates an **X25519** identity keypair on device; the private key stays in iOS Keychain / Android Keystore (`flutter_secure_storage`).
- Public keys are published on `user_profiles` so peers can derive shared secrets and encrypt payloads client-side with AES-256-GCM before sending.

## 4. Secure Vault Zero-Knowledge Architecture (Phase 5)
- **Vault Master Key (VMK):** 256-bit random key generated on device.
- **Biometrics:** VMK stored in hardware-backed iOS Keychain / Android Keystore gated by `local_auth`.
- **PIN / Password:** Key Encryption Key (KEK) derived via **PBKDF2-HMAC-SHA256 / Argon2id** + 128-bit random salt wraps VMK using **AES-256-GCM**.
- **Recovery Key:** Independent 256-bit recovery key wraps VMK offline.
- **Media Storage:** Encrypted per-file with random 256-bit File Key + AES-256-GCM + 96-bit nonce inside private app sandbox (`vault_blobs/`), excluded from OS gallery media scanners and OS cloud backups (`android:allowBackup="false"`, `NSURLIsExcludedFromBackupKey`).
- **Auto-Lock:** Immediate lock + memory/temp cleanup on backgrounding and configurable inactivity timeout.

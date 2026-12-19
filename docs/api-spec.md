# Vela API Specification (`/api/v1`)

## Authentication & Sessions (`/auth`)
- `POST /auth/otp/request` — Request OTP via `EMAIL` or `PHONE` for `SIGNUP | LOGIN | RECOVERY`. Rate-limited.
- `POST /auth/otp/verify` — Verify OTP and receive short-lived `verificationToken`.
- `POST /auth/signup` — Register account with verified identifier, password, username, displayName, and device info. Returns `{ user, tokens, session }`.
- `POST /auth/login` — Authenticate via email/phone + password (or OTP verification token) and create a `DeviceSession`.
- `POST /auth/refresh` — Rotate refresh token and issue new access/refresh JWT pair.
- `POST /auth/logout` — Revoke current `DeviceSession`.
- `POST /auth/recovery/confirm` — Reset account password using verified recovery OTP token; revokes all active sessions.
- `GET /auth/sessions` — List active device sessions for current user.
- `DELETE /auth/sessions/:id` — Revoke a specific device session.

## Users & Discovery (`/users`)
- `GET /users/me` — Fetch current user, profile, and privacy settings.
- `PATCH /users/me` — Update displayName, username, bio, publicIdentityKey, signedPreKey, avatarObjectKey.
- `POST /users/me/avatar-upload-url` — Get pre-signed upload URL for avatar image.
- `GET /users/search?q=` — Find registered users by username or display name (excludes blocked users).
- `GET /users/:id` — Fetch public profile respecting privacy settings and block rules.
- `DELETE /users/me` — Permanently delete account and scrub sessions/tokens.

## Privacy & Safety (`/privacy`, `/blocks`, `/reports`)
- `GET /privacy` / `PATCH /privacy` — Read/update visibility, read receipts, call permissions, notification & vault backup flags.
- `GET /blocks` / `POST /blocks/:userId` / `DELETE /blocks/:userId` — Manage blocked users.
- `POST /reports` — Report abuse/spam user or message.

## Conversations & Messages (`/conversations`, `/messages`) — *Phase 2*
- `GET /conversations` — List 1:1 conversations with latest message preview and unread counts.
- `POST /conversations/direct` — Get or create 1:1 conversation with `targetUserId`.
- `GET /conversations/:id/messages?cursor=&limit=` — Paginated message history.
- `POST /messages/:id/read` — Mark message/conversation read.
- `DELETE /messages/:id?scope=me|everyone` — Delete message for self or everyone.

## Media (`/media`) — *Phase 3*
- `POST /media/presign-upload` — Pre-signed S3/MinIO PUT URL for encrypted media + thumbnail.
- `POST /media/:id/complete` — Mark upload ready after verification.
- `GET /media/:id/presign-download` — Short-lived authorized download URL.

## Video Calls (`/calls`) — *Phase 4*
- `GET /calls/ice-servers` — Time-limited HMAC STUN/TURN credentials.
- `GET /calls/history` — Recent & missed call history.

## Secure Vault Backup (`/vault`) — *Phase 5*
- `GET /vault/sync` — List opaque encrypted albums & item pointers.
- `POST /vault/albums` / `PATCH /vault/albums/:id` / `DELETE /vault/albums/:id`
- `POST /vault/items/presign-upload` / `POST /vault/items` / `GET /vault/items/:id/presign-download` / `DELETE /vault/items/:id`

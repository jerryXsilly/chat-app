# Vela API (`/api/v1`)

All routes except `health`, `auth/options|otp/*|signup|login|refresh|recovery/confirm` and the signed
`objects/:token` links need `Authorization: Bearer <access token>`. Bodies are validated strictly
(unknown properties → 400). Ids are UUIDs (invalid → 400).

## Health and storage
| Method & path | Purpose |
|---|---|
| `GET /health` | `{status:'ok', service:'vela-backend', database:'ok', timestamp}`; 503 when the database is unreachable (not rate-limited) |
| `PUT /objects/:token` · `GET /objects/:token` | local storage mode only: signed, short-lived upload/download links |

## Auth (`/auth`)
| Method & path | Purpose |
|---|---|
| `GET /auth/options` | which sign-in options this server offers (`usernamePassword`, `recoveryCode`, `emailOtp`, `console`) |
| `POST /auth/otp/request` · `POST /auth/otp/verify` | optional email codes (`SIGNUP`/`LOGIN`/`RECOVERY`); 503 when disabled |
| `POST /auth/signup` | `{username, displayName, password, recoveryCode?, verificationToken?, deviceName, platform}` |
| `POST /auth/login` | `{identifier (username or verified email), password \| verificationToken, deviceName, platform}` |
| `POST /auth/refresh` | rotate the refresh token |
| `POST /auth/logout` | end this session |
| `POST /auth/recovery/confirm` | `{username, recoveryCode}` or `{verificationToken}` + `newPassword`, optional `newRecoveryCode`; ends all sessions |
| `POST /auth/recovery/rotate` | replace the recovery code (`currentPassword`, `recoveryCode`) |
| `POST /auth/password/change` | change password; ends other sessions |
| `GET /auth/sessions` | active sessions (`isCurrent` marks this one) |
| `DELETE /auth/sessions` | sign out all **other** sessions → `{revoked: n}` |
| `DELETE /auth/sessions/:id` | sign out one session |

## Users (`/users`)
| Method & path | Purpose |
|---|---|
| `GET /users/me` · `PATCH /users/me` | own account; update `username`, `displayName`, `bio`, `avatarObjectKey` (`''` removes), `publicIdentityKey` |
| `POST /users/me/avatar-upload-url` | upload link for a JPEG/PNG/WebP avatar ≤ 5 MB |
| `DELETE /users/me` | delete the account (`{password}`) |
| `POST /users/me/chat-link` · `GET /users/me/chat-link` | store (`{envelope}`) / fetch the encrypted device-link envelope |
| `POST /users/me/identity-key/reset` | publish a new chat key (`{password, publicIdentityKey}`) |
| `GET /users/search?q=` | search by username/display name (1–60 chars, max 25 results, blocked users excluded) |
| `GET /users/:id` · `GET /users/:id/avatar` | public profile (privacy-aware) · signed avatar link |

## Privacy and safety
| Method & path | Purpose |
|---|---|
| `GET /privacy` · `PATCH /privacy` | last seen / online visibility, read receipts, who may call, notification toggles |
| `GET /blocks` · `POST /blocks/:userId` · `DELETE /blocks/:userId` | block list |
| `POST /reports` | report a user (optionally a message) |

## Conversations and messages
| Method & path | Purpose |
|---|---|
| `GET /conversations` | list with last message, unread count, peer |
| `POST /conversations/direct` | open/create a 1:1 conversation (`{targetUserId}`) |
| `GET /conversations/:id` | detail: peer (incl. public key), unread count, `blocked`, `blockedByMe` |
| `GET /conversations/:id/messages?cursor=&limit=` | history, newest first |
| `POST /conversations/:id/read` | mark everything read (emits read receipts + read sync) |
| `POST /messages` | send (REST fallback for the socket; same payload as `message:send`) |
| `DELETE /messages/:id?scope=me\|everyone` | delete |

## Media, calls, notifications, vault
| Method & path | Purpose |
|---|---|
| `POST /media/presign-upload` · `POST /media/:id/complete` · `GET /media/:id/presign-download` | encrypted attachments (≤ 64 MB in the app) |
| `GET /calls/ice-servers` | STUN, plus TURN with time-limited HMAC credentials when configured |
| `GET /calls/history` | last 50 calls with direction, status, duration, peer |
| `GET /notifications` · `GET /notifications/unread-count` · `POST /notifications/read-all` · `POST /notifications/:id/read` | in-app notification history |
| `POST /notifications/push-token` | stores a push token (no push provider is used by default) |
| `GET /vault/sync` · `POST /vault/recovery` · `POST/PATCH/DELETE /vault/albums[/:id]` · `POST /vault/items/presign-upload` · `POST /vault/items` · `GET /vault/items/:id/presign-download` · `DELETE /vault/items/:id` | encrypted vault backup |

## Socket.IO (`/realtime`, auth token in the handshake)
Client → server (all acknowledged with `{ok:true,…}` or `{ok:false,error,status?}`):
`message:send`, `message:delivered`, `message:delivered-all`, `message:read`, `typing:start`,
`typing:stop`, `call:initiate`, `call:accept`, `call:reject`, `call:offer`, `call:answer`,
`call:ice-candidate`, `call:end`.

`call:initiate` takes `{conversationId, video?}` — `video:false` starts a voice call (omitted = video);
`call:incoming` carries the same `video` flag.

Server → client: `message:new`, `message:delivered`, `message:read`, `message:deleted`,
`conversation:read-sync` (your other devices read a chat), `typing:update`, `presence:update`,
`peer:key-changed`, `notification:new`, `call:incoming`, `call:accepted`, `call:rejected`, `call:offer`,
`call:answer`, `call:ice-candidate`, `call:ended`, `call:missed`, `call:handled-elsewhere`,
`session:revoked`. An expired/invalid token fails the handshake with `connect_error: unauthorized`.

# Deployment and configurable providers

Vela runs in two modes. Nothing is deployed automatically — every step below is optional and manual.

| | **Local mode** (default, free) | **Server mode** (optional) |
|---|---|---|
| Start | `scripts/linux/Start-Vela.sh` or `scripts/windows/Start-Vela.cmd` (`node scripts/local.cjs`) | `node dist/main` with environment variables |
| Database | PGlite (embedded PostgreSQL) in `apps/backend/.vela/db` | PostgreSQL 14+ (`DATABASE_URL`) |
| Files | `apps/backend/.vela/objects` via signed `/objects/…` links | S3-compatible storage (MinIO, Garage, …) |
| Secrets | generated once into `.vela/secrets.json` | you provide them (environment) |
| `NODE_ENV` | development (refuses `production`) | `production` |

## Local mode settings
Optional overrides go into **`apps/backend/.env.local`** (see `apps/backend/.env.local.example`).
`local.cjs` loads it before starting.

| Variable | Default | Meaning |
|---|---|---|
| `HOST` | `127.0.0.1` | `0.0.0.0` (`scripts/linux/Start-Vela-LAN.sh` or `scripts/windows/Start-Vela.cmd -Lan`) accepts phones on LAN/hotspot |
| `PORT` | `3000` | API port |
| `VELA_DATA` | `apps/backend/.vela` | data folder (database, objects, secrets) |
| `OTP_PROVIDER` | `off` | `off`, `console` (development: codes printed in the server window), `smtp` |
| `STUN_URL` | `stun:stun.l.google.com:19302` | public STUN server (free, no account); empty = none |
| `TURN_URL`, `TURN_SHARED_SECRET` | empty | enable a TURN relay (see below) |

## Optional: email codes (free with your own mailbox or relay)
```
OTP_PROVIDER=smtp
SMTP_HOST=smtp.example.org
SMTP_PORT=587
SMTP_USER=you@example.org
SMTP_PASS=app-password
SMTP_FROM=you@example.org
SMTP_REQUIRE_TLS=true
```
`SMTP_PORT=465` means implicit TLS. Use an app password, never your main password.
`SMTP_REQUIRE_TLS=false` is only for a relay on the same machine/LAN.
Any SMTP server works: most email accounts offer SMTP with an app password (the provider's sending
limits and terms apply), or a self-hosted mail server. For testing without sending real mail, run the
open-source [Mailpit](https://github.com/axllent/mailpit) and set `SMTP_HOST=127.0.0.1`,
`SMTP_PORT=1025`, `SMTP_REQUIRE_TLS=false`. When email is not configured, the app hides email options;
username + password + recovery code always work.

## Optional: TURN relay for calls across networks (coturn, open source)
Calls on the same Wi-Fi connect directly. Across different networks (mobile data, other homes) most
calls need a relay:
1. Run coturn on a machine with a **public IP** (or forward UDP/TCP 3478 and UDP 49152–65535 from your
   router). `infra/coturn/turnserver.conf` is a starting point; set `static-auth-secret` to a long
   random value and `realm` to your domain.
2. In `.env.local` (or the server environment):
   `TURN_URL=turn:<public-ip-or-domain>:3478` and `TURN_SHARED_SECRET=<same secret>`.
3. The server hands out credentials that expire after `TURN_CREDENTIAL_TTL_SECONDS` (default 3600).

Some internet providers use carrier-grade NAT, which makes port forwarding impossible; then a TURN
server needs a public host (VPS), which is usually not free.

## Server mode (self-hosted production)
1. **PostgreSQL + MinIO + coturn** — `infra/docker-compose.yml` starts all three (Redis in that file is
   not used by the current backend). Change every default password first.
2. **Environment** — start from `infra/env/backend.env.example`:
   - generate secrets: `node -e "console.log(require('crypto').randomBytes(48).toString('hex'))"` for
     `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET`, `OTP_HMAC_SECRET` (the server refuses short/placeholder values);
   - `DATABASE_URL`, `S3_ENDPOINT`, `S3_BUCKET`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `S3_REGION`,
     `S3_FORCE_PATH_STYLE=true` (MinIO); do **not** set `STORAGE_DRIVER=local`.
3. **Build and migrate**
   ```bash
   cd apps/backend
   npm ci && npx prisma generate && npm run build
   npx prisma migrate deploy      # applies the additive migrations in prisma/migrations
   NODE_ENV=production node dist/main
   ```
4. **HTTPS** — put a reverse proxy with WebSocket support in front of `127.0.0.1:3000`, for example the
   open-source [Caddy](https://caddyserver.com) (automatic free Let's Encrypt certificates):
   ```
   chat.example.org {
     reverse_proxy 127.0.0.1:3000
   }
   ```
   This needs a domain name pointing at the server and port 443 reachable from the internet.
5. **Release app** — release builds accept only `https://` servers:
   ```powershell
   flutter build apk --release --dart-define=VELA_API_URL=https://chat.example.org/api/v1
   ```
   The release build is currently signed with the debug key (`android/app/build.gradle.kts`). Create
   your own key with `keytool` (free, part of the JDK) and configure `signingConfigs` before sharing
   release APKs; keep the key safe, updates must be signed with the same key.

### Moving from local mode to PostgreSQL
Not automated. The local database is regular PostgreSQL data inside PGlite; exporting it requires a
dump tool for PGlite and is untested. Start server mode with a fresh database, or keep using local mode.

## Push notifications (not included)
Vela does not use a push service. `POST /notifications/push-token` only stores tokens for a future
integration. Options, each requiring extra work:
- **UnifiedPush** with a self-hosted [ntfy](https://ntfy.sh) server (open source, free to self-host);
- **Firebase Cloud Messaging** (free of charge, but needs a Google account, a Firebase project and
  `google-services.json`).
Without push, Android delivers messages while the app runs or while *Stay connected in the
background* keeps it alive.

# AI Scratchpad — Vela (concise working memory)

_Updated 2026-12-21 for the GitHub source snapshot (M10). Keep this file short and current; update it after every
milestone and before ending a session. Long-form knowledge belongs in [AI_CONTEXT.md](AI_CONTEXT.md); history and
evidence in [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md)._

## Current state
- The Git checkout contains source, tests, lockfiles, setup scripts and documentation. Build the APK from source. Keep the local APK, backups, logs and server data outside Git.
- Feature-complete for the planned scope: E2EE 1:1 chat + attachments, voice/video calls (WebRTC), vault with
  encrypted backup, recovery codes, optional email OTP, device linking, sessions, privacy, account deletion.
- **Ubuntu 26.04.1 LTS workstation setup & verification complete (2026-12-21):**
  - User-local tools in `~/.local/vela-tools` (`java` 17.0.21.1, `flutter` 3.50.3 / Dart 3.14.3, `android` SDK 34/35/36 + platform-tools 37.0.3 + NDK 28.2.13676358 + CMake 3.22.1) + NVM Node `v22.23.1` / npm `10.9.8`.
  - All automated checks green after final edits: `npm run build`, `OTP_PROVIDER=off npm test` (**41/41**), `npm run test:e2e` (**4/4**), `node test/local.cjs`, `flutter analyze` (clean), `flutter test` (**3/3**), and clean `./scripts/linux/Build-Vela-APK.sh` -> `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` (`209,339,402` bytes, SHA-256 `58856edb98abb526f510c0190eb2e2aa0f6565382f5ebf544b6d22ffe83989b7`). Fallback `Android/Vela-Android-debug.apk` preserved untouched.
  - Linux scripts organized under `scripts/linux/` (`tools.sh`, `Setup-Vela.sh`, `Start-Vela.sh`, `Start-Vela-LAN.sh`, `Start-Vela-Tunnel.sh`, `Stop-Vela-Tunnel.sh`, `Stop-Vela.sh`, `Build-Vela-APK.sh`, `Test-Vela.sh`, `Check-Vela-Health.sh`), Windows scripts under `scripts/windows/`, dev utilities under `scripts/dev/`, archives/duplicate APK under `backups/`, and all AI/handover docs consolidated under `docs/ai/` (incl. [INITIAL_PROMPT.md](INITIAL_PROMPT.md) and [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md)). `cloudflared 2026.12.2` installed user-locally in `~/.local/vela-tools/bin/` at owner's request.
  - Live session tested cleanly over Quick Tunnel + mobile hotspot + USB; all managed Vela backend and Quick Tunnel processes are now **stopped** (port `3000` free). `.vela/` local database and generated secrets preserved on disk.
- **Physical phone (Redmi Note 10 Pro `M2101K6P`, Android 13):** fresh `app-debug.apk` installed (`adb install -r` -> `Success`) and cold-launched cleanly (`app.vela.vela_mobile/.MainActivity`, Displayed `+6s342ms`) with `adb reverse tcp:3000 tcp:3000` active. Interactive UI flows (2-phone chat, calling, media, vault, notifications) remain **unverified** until executed on physical device(s).

## Priorities (in order)
1. P0 — interactive testing with two phones (or phone + emulator) through the manual checklist in
   [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md); log results in PROJECT_PROGRESS.md.
2. P0 — fix what the device run finds; re-run the full regression.
3. P1 — release readiness (own signing key outside the project, HTTPS endpoint, release APK test, lint config).
4. P1 — TURN (coturn) for calls across networks.
5. P2 — identity-key verification (no peer-key pinning today); moderation view for reports.
Full list: [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md).

## Last known-good configuration (Ubuntu Linux PC, 2026-12-21; original Win11 PC 2026-12-20)
| Item | Value |
|---|---|
| OS / shell | Ubuntu 26.04.1 LTS (`x86_64`, bash) · original: Windows 11 Pro, PowerShell 5.1 |
| Node / npm | 22.23.1 / 10.9.8 (NVM) · original: 22.24.0 / 10.9.9 (Node ≥ 22 needed: `process.loadEnvFile`) |
| Flutter / Dart | 3.50.3 (rev 493b58a7f9) / 3.14.3 |
| JDK | OpenJDK 17.0.21.1 |
| Android | SDK platforms 34/35/36, build-tools 36.0.0, NDK 28.2.13676358, CMake 3.22.1, AGP 9.3.1, Kotlin 2.4.20, Gradle 9.5.0, minSdk 24 |
| Key libs | NestJS 11.2.13, Prisma 6.19.3, PGlite 0.6.3, socket.io 4.8.4 / socket_io_client 3.1.6, flutter_webrtc 1.8.0, cryptography 2.9.0 |
| Local server defaults | `HOST=127.0.0.1` (`Start-Vela.sh`) or `0.0.0.0` (`Start-Vela-LAN.sh`), `PORT=3000`, `VELA_DATA=apps/backend/.vela`, `OTP_PROVIDER=off`, `STORAGE_DRIVER=local`, STUN only (no TURN) |
| App server default | emulator `http://10.0.2.2:3000/api/v1`; USB `http://127.0.0.1:3000` after `adb reverse tcp:3000 tcp:3000`; Wi-Fi `http://<PC_LAN_IP>:3000` |
| Tools on PATH | Linux: `source ./scripts/linux/tools.sh` (`~/.local/vela-tools` + NVM) · Windows: `. .\scripts\windows\tools.ps1` (`$env:VELA_TOOLS_ROOT`, default `C:\dev-tools`) |

## Decisions in force (don't reopen without a concrete reason)
- Zero cost: no paid SMS/OTP/email/push/hosting, no mandatory accounts, cards or trials. New providers must be
  optional, configurable, and default to off/local.
- Identity = username + password + one-time recovery code (43-char base64url, HMAC-stored, rotated on use).
  Email OTP optional (`off` | `console` dev-only | `smtp`).
- Local mode = PGlite + files in `<VELA_DATA>`; production = PostgreSQL + S3-compatible storage via env vars.
- Migrations are additive only; local mode applies them itself (table `_vela_migration`), never `prisma migrate reset`.
- E2EE and vault formats/constants are frozen (list: AI_CONTEXT.md "Things that MUST be preserved").
- No FCM/APNs. Android background reachability = opt-in foreground service.
- `socket_io_client` close-error workaround = custom connector (`quiet_close_web_socket.dart`), not a package patch.
- Release stays debug-signed until the owner creates a key; keys never go into the project or archive.

## Unresolved problems / open questions
- Interactive on-device flows (2-account chat, calls media, biometrics, pickers, notifications) remain unverified until manually exercised on two devices. The Redmi Note 10 Pro confirmed `200 OK` reachability to both `http://127.0.0.1:3000` via USB `adb reverse` and `http://<PC-LAN-IP>:3000` over its mobile hotspot. Check VPN routing when using a second device.
- Initial `ufw` check saw `systemd` unit `active`, while `/etc/ufw/ufw.conf` shows `ENABLED=no` (not blocking port `3000` from hotspot); if `ufw` is enabled later, allow the private subnet on port `3000`.
- Unknown device-only bugs (UI, WebRTC media, notifications, foreground service, biometrics, pickers, gallery).
- No TURN → cross-network calls may fail. No HTTPS → release APK cannot reach a local server.
- Peer identity keys not pinned (trust-on-server). Reports have no moderation UI.
- iOS never built (needs macOS + Xcode; App Store distribution needs a paid Apple account → optional only).

## Task dependencies
- Release APK test ← HTTPS endpoint ← reverse proxy + certificate (needs a domain/tunnel) ← public reachability.
- Cross-network calls ← TURN server ← publicly reachable host.
- Push when app is killed ← FCM (Google account) / APNs (paid Apple program) → optional, breaks zero-cost on iOS.
- Device QA ← two Android devices (or one + emulator) + USB/LAN setup (SETUP_NEW_COMPUTER.md).

## Common mistakes (avoid)
- Changing backend TypeScript without `npm run build` — `scripts/local.cjs` loads `dist/main`.
- Deleting/overwriting `apps/backend/.vela` (or any `VELA_DATA`), copying it while the server runs, or separating
  `secrets.json` from `db/` + `objects/` (see [DATA_MIGRATION.md](DATA_MIGRATION.md)).
- Inline `# comments` on value lines in `.env.local` (Node's env-file parser) — put comments on their own lines.
- Using `prisma migrate dev/reset` or `db push` against real data.
- Forgetting `adb reverse tcp:3000 tcp:3000` after re-plugging USB; expecting a release build to accept `http://`.
- Assuming `C:\dev-tools`, this user name or this folder layout exists on another PC.
- Editing generated files (`GeneratedPluginRegistrant.*`, `android/local.properties`, `ios/Flutter/Generated.xcconfig`).
- Patching packages inside `node_modules`/pub cache (lost on reinstall).
- Following Prisma's "Update available 6.19.3 -> 8.x" banner (printed by `prisma generate`) — a major upgrade is a
  breaking change; keep the locked versions unless you plan, test and document an upgrade.
- In Windows PowerShell 5.1: `&&` does not exist — use `;` and check `$LASTEXITCODE`. On a fresh PC the default
  execution policy blocks `tools.ps1` and `npm.ps1`: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`,
  `Unblock-File` the extracted archive, or call `npm.cmd`; `Start-Vela.cmd` already bypasses the policy.
- Reporting tests as passed without running them; stopping processes you did not start.

## Failed approaches → verified solutions
- `PGLiteSocketServer` defaulted to `maxConnections: 1`, causing transient `503` ("database: unreachable") when Prisma recycled its ~5-minute idle connection → verified fix: `new PGLiteSocketServer({db,host:'127.0.0.1',port:0,maxConnections:8})` in `apps/backend/scripts/local.cjs` (keeping `connection_limit=1` on `DATABASE_URL`; verified past 10+ min idle).
- `gradle.properties` (`-Xmx8G`, `MaxMetaspaceSize=4G`) exhausted all RAM + swap on 7.1 GiB host during debug APK build → verified fix: `-Xmx2560m -XX:MaxMetaspaceSize=768m -XX:ReservedCodeCacheSize=256m`, Kotlin `-Xmx1024m -XX:MaxMetaspaceSize=512m`, `org.gradle.workers.max=2`, plus `./gradlew --stop` in `Build-Vela-APK.sh`.
- Node 22 Happy Eyeballs timed out during `npm ci` when ProtonVPN's `ipv6leakintrf0` interface was active → verified fix: `NODE_OPTIONS="--no-network-family-autoselection --dns-result-order=ipv4first"` (automated in `Setup-Vela.sh`).
- Uncaught `WebSocketConnectionClosed` (intermittent): it is raised asynchronously inside the library transport
  (`WebSocketTransport.doClose()` → `_ws?.close()`), so it cannot be caught around `disconnect()` calls →
  verified fix: `setWebSocketConnector(quietCloseWebSocketConnector)` (3 consecutive green `flutter test` runs).
- Gateway listeners bound to a `forwardRef` temporary instance silently dropped events → bind in `onModuleInit` (B24).
- Earlier 10-agent audit hit usage limits and produced nothing → keep multi-agent runs small and batched.

## Commands
```bash
# Ubuntu / Linux (run from <PROJECT_ROOT>):
./scripts/linux/Setup-Vela.sh              # check user-local tools, install deps, build backend, flutter doctor
./scripts/linux/Start-Vela.sh --background # local/USB server (127.0.0.1:3000)
./scripts/linux/Start-Vela-LAN.sh --background # private Wi-Fi/hotspot server (0.0.0.0:3000)
./scripts/linux/Start-Vela-Tunnel.sh --background # optional temporary public HTTPS+WSS tunnel (trycloudflare.com)
./scripts/linux/Check-Vela-Health.sh       # HTTP health + detected LAN IP + active tunnel check
./scripts/linux/Stop-Vela-Tunnel.sh && ./scripts/linux/Stop-Vela.sh # PID-verified clean shutdown of tunnel + backend
./scripts/linux/Test-Vela.sh               # full backend + Flutter regression suite
./scripts/linux/Build-Vela-APK.sh          # rebuild debug APK + stop Gradle daemon
source ./scripts/linux/tools.sh && adb reverse tcp:3000 tcp:3000 && adb install -r apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
```
```powershell
cd "<PROJECT_ROOT>"; . .\scripts\windows\tools.ps1
cd apps\backend; npm run build; $env:OTP_PROVIDER='off'; npm test; npm run test:e2e; node test\local.cjs; cd ..\..
cd apps\mobile; flutter analyze; flutter test; flutter build apk --debug; cd ..\..
.\scripts\windows\Start-Vela.cmd            # USB/emulator  (.\scripts\windows\Start-Vela.cmd -Lan for Wi-Fi phones)
.\scripts\windows\Export-VelaHandover.ps1   # new sanitized archive (never overwrites)
```

## Where to resume
1. The automated regression suite passed again at M10. The next step is the two-device checklist. Start the server with `./scripts/linux/Start-Vela-LAN.sh --background` (plus `./scripts/linux/Start-Vela-Tunnel.sh --background` if testing remotely over mobile data), verify with `./scripts/linux/Check-Vela-Health.sh`, update **Server** on the phone's Welcome screen if the hotspot IP or Quick Tunnel URL changed, and continue the checklist in [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md).

## Session checklist
- **Start:** read START_HERE → AI_CONTEXT → PROJECT_PROGRESS → this file → AGENTS.md; check tool versions;
  run the regression commands and note the real results.
- **During:** inspect code before changing it; small, reversible changes; keep docs in sync with behaviour.
- **End:** re-run the regression; add a milestone row + update the status matrix and test table in
  PROJECT_PROGRESS.md; refresh this file (state, priorities, unresolved problems, resume point).

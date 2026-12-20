# Vela — Project Progress, History and Verification Status

_Last updated: 2026-12-21 — GitHub source snapshot and regression checks (M10)._
_Paths are relative to `<PROJECT_ROOT>` (containing `README.md`, `apps/`, `docs/`, `scripts/`)._

Status vocabulary used everywhere in this file:

| Term | Meaning |
|---|---|
| **Implemented** | Code exists, compiles, and is wired into the app/server. |
| **Tested (automated)** | Covered by an automated test that was actually run and passed, with a log as evidence. |
| **Partially tested** | Only part of the path is automated (typically the server/protocol side, not the phone UI or hardware). |
| **Unverified** | The specific check has not been performed. Installation and startup were verified separately. |

---

## 1. Status at a glance (2026-12-21)

| Area | State |
|---|---|
| Backend (NestJS 11 + Prisma 6 + Socket.IO 4, local PGlite mode) | Implemented; **tested on Ubuntu 26.04.1 LTS (2026-12-21)** — build, 41/41 unit, 4/4 e2e, full `test/local.cjs` incl. restart persistence; idle `PGLiteSocketServer` pool-rotation `503` fixed (`maxConnections: 8`) |
| Flutter app (Android) | Implemented; `flutter analyze` clean; **3/3** tests (`two_clients_test.dart`, `vault_crypto_test.dart`, `widget_test.dart`); fresh debug APK built (`209,339,402` bytes) with Gradle bounded to ~2.5 GiB for 7.1 GiB host |
| On-device behaviour (UI flows, calls media, notifications, foreground service, biometrics, pickers, gallery) | **APK installed & cold-launched cleanly** on Redmi Note 10 Pro (Android 13, `+6s342ms`) with `adb reverse tcp:3000 tcp:3000`; interactive UI/calling/media/vault flows remain **Unverified** |
| iOS | Folder exists; **never built or tested** |
| Release build | Not built; release build type is still signed with the **debug key** |
| Git source snapshot | Backend, mobile, infrastructure, documentation and scripts. Server data, logs, backups, APKs and generated output stay local. |
| Documentation / handover | Organized under `docs/ai/` ([INITIAL_PROMPT.md](INITIAL_PROMPT.md), [START_HERE.md](START_HERE.md), [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md), ...) and `docs/*.md`; launcher scripts under `scripts/linux/`, `scripts/windows/`, `scripts/dev/` |

## 2. Milestone history

| # | When (2026-12-20 unless noted) | What happened | Evidence |
|---|---|---|---|
| M0 | before this work | Original project state, preserved in `_original-backup-2026-12-20.zip` (223,930 bytes). **Never modify, move or delete it.** It is not part of the handover archive. | file in project root |
| M1 | earlier session (`daffda4d`) | A 10-agent audit workflow ran but every auditor failed on a usage limit: zero findings, **no file edits**. | session notes |
| M2 | before 13:27 | Free local mode and core work landed (another session/tool): `tools.ps1`, `Start-Vela.ps1/.cmd`, `apps/backend/scripts/local.cjs` (PGlite + local storage + generated secrets), `src/storage.ts`, `test/local.cjs`, migrations, username/password + recovery-code signup, optional email OTP, Android scaffolding, debug APK. | files; `.vela/check`, `.vela/restart-test` test folders created ~11:57/12:08 |
| M3 | 13:27 | Baseline of all automated checks before changes (session `0c0ca581`). | `.logs/*-baseline.txt` |
| M4 | 13:30–14:50 | Bug-fix pass: backend B1–B31, mobile K2 and M2–M31 (see [fixed-bugs.md](../fixed-bugs.md)). | logs `jest-*`, `local-e2e*`, `be-*`, `fa*`, `ft*`, `apk*` |
| M5 | 14:20–14:51 | Feature completion: 1:1 **voice** calls (in addition to video), recovery-code rotation, "Sign out all other devices", rewritten user search / edit profile / sessions / calls history / recovery screens, login/signup validation, socket close-error fix (M31). | same logs |
| M6 | 14:44–14:51 | Final verification — all automated checks green (section 4). | `be-build7`, `be-jest7`, `be-e2e7`, `be-local8`, `fa9`, `ft8a`, `ft8b`, `ft9`, `apk9` |
| M7 | afternoon | **Handover milestone**: knowledge-base documents, `tools.ps1` made portable (`VELA_TOOLS_ROOT`), `Export-VelaHandover.ps1` (sanitized archive builder), machine-specific paths removed from docs, archive built and validated (section 9). | this file, [HANDOVER_INVENTORY.md](HANDOVER_INVENTORY.md) |
| M8 | 2026-12-21 | **Ubuntu 26.04.1 LTS takeover, device install & Quick Tunnel verification**: installed user-local JDK 17.0.21.1, Flutter 3.50.3 / Dart 3.14.3, Android SDK 34/35/36, `cloudflared 2026.12.2` (`~/.local/vela-tools`); fixed `PGLiteSocketServer` idle `503` (`maxConnections: 8` in `local.cjs`), Gradle 7.1 GiB RAM OOM (`gradle.properties`), ProtonVPN IPv6 `npm ci` hang; created Linux scripts & `HOW_TO_RUN_ON_THIS_PC.md`; verified all backend + Flutter tests & fresh 200M debug APK (`58856edb...`); set `adb reverse tcp:3000 tcp:3000`, installed (`Success`), cold-launched `.MainActivity` (`+6s342ms`) on the Redmi Note 10 Pro, verified Quick Tunnel HTTPS + WSS (`HTTP 101`) & owner confirmed live run before clean shutdown. | section 4, [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md), [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md) |
| M9 | 2026-12-21 | **Workspace cleanup & unified AI docs**: consolidated all 14 AI/handover docs + new [INITIAL_PROMPT.md](INITIAL_PROMPT.md) into `docs/ai/`; moved scripts into `scripts/{linux,windows,dev}/` (updated internal `$SCRIPT_DIR` -> `ROOT_DIR` resolution); moved original transfer zips/duplicate root APK into `backups/`; rewrote root [README.md](../../README.md) & updated cross-references across all docs; re-verified moved scripts & tests. | section 4, [README.md](../../README.md), [INITIAL_PROMPT.md](INITIAL_PROMPT.md) |
| M10 | 2026-12-21 | Prepared the current Vela source for the existing `chat-app` repository. Checked the full file list, excluded local data and removed workstation identifiers from the handover. | Automated checks in section 4 |

## 3. Feature status matrix

| Feature | Implemented | Automated evidence (all passed on 2026-12-20) | On device |
|---|---|---|---|
| Signup with username + password (scrypt), no phone/SMS | Yes | `test/local.cjs` ("Two free signups…"), `two_clients_test.dart`, e2e | Unverified |
| Login, JWT access/refresh rotation, refresh-reuse detection, logout | Yes | `auth.service.spec.ts` (rotation, reuse revokes session), `local.cjs` ("Session rotation, HTTP logout…") | Unverified |
| One-time recovery code, password reset, **code rotation** | Yes | `auth.service.spec.ts` (3 tests), `local.cjs`, `two_clients_test.dart` §9 | Unverified |
| Optional email OTP (off by default; console/smtp) | Yes | `auth.service.spec.ts` (7 OTP tests), e2e "hides email codes when no delivery provider…" | Real SMTP delivery **not tested** |
| Device sessions, revoke one, **sign out all others** (live socket disconnect) | Yes | `auth.service.spec.ts`, `local.cjs` ("Live session revocation"), `two_clients_test.dart` §8 | Unverified |
| E2EE 1:1 text, delivery/read receipts, typing, unread counts, offline catch-up | Yes | `two_clients_test.dart` §1–3 (real app crypto), `local.cjs`, `messages/conversations.service.spec.ts` | Unverified |
| Delete for me / delete for everyone (blob purge) | Yes | `local.cjs`, `messages.service.spec.ts` | Unverified |
| Encrypted photo/video/file attachments | Yes | `two_clients_test.dart` §4–6, `local.cjs` (attachment + file message), `media.service.spec.ts` | Picker, viewer, gallery save **unverified** |
| Profile and avatar | Yes | `local.cjs` ("Profile photo upload…") | Unverified |
| User search, blocking | Yes | `users.service.spec.ts`, `conversations.service.spec.ts` | Unverified |
| Reporting a user/message (`POST /privacy/reports`) | Yes (stored in DB; no moderation UI exists) | none dedicated | Unverified |
| Privacy settings (presence/last-seen visibility, read receipts, calls) | Yes | `users.service.spec.ts`, `calls.service.spec.ts`, `local.cjs` (read-receipt toggle) | Unverified |
| Device linking (chat key transfer with a 256-bit code) | Yes | `two_clients_test.dart` §7 | Unverified |
| Chat identity (key) reset | Yes | `local.cjs` ("Chat identity reset"), `two_clients_test.dart` | Unverified |
| 1:1 voice and video calls — signalling | Yes | `local.cjs` (ring, accept, SDP/ICE relay, end, multi-device ringing, busy, answered elsewhere, voice flag), `calls.service.spec.ts` | — |
| Calls — WebRTC audio/video media, speaker, camera switch | Yes | none possible without devices | **Unverified** |
| Call history | Yes | `local.cjs` | Unverified |
| Notifications (server history, read-all, unread count, in-app alert) | Yes | `local.cjs`, `notifications.service.spec.ts`, `two_clients_test.dart` §1 | Android system notifications **unverified** |
| Background connection (Android foreground service) | Yes | none | **Unverified** |
| Account deletion (password confirmation) | Yes | `local.cjs`, `two_clients_test.dart` §9 | Unverified |
| Secure vault (PIN/password, recovery key, AES-GCM), encrypted backup/restore | Yes | `vault_crypto_test.dart`, `two_clients_test.dart` §10, `vault.service.spec.ts`, `local.cjs` | Biometric unlock and UI **unverified** |
| Persistence across server restart; client auto-reconnect | Yes | `local.cjs` (restart stage), `two_clients_test.dart` §11 | — |
| Security guardrails (Helmet headers, DTO whitelist, auth required, socket handshake auth, payload validation, SYSTEM-type rejection, data isolation) | Yes | e2e (4), `local.cjs`, service specs | — |
| Server address setting in the app (`AppConfig.setServer`) | Yes | none | Unverified |

Per-feature details: [CORE_FUNCTIONALITY.md](CORE_FUNCTIONALITY.md). Test details: [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md).

## 4. Latest verification results (actually run, 2026-12-21 on Ubuntu 26.04.1 LTS)

| Check (run in) | Command | Result | Notes |
|---|---|---|---|
| M10 regression | `./scripts/linux/Test-Vela.sh` | **Passed** | Backend build, 41 unit tests, 4 end-to-end tests, local integration including restart, Flutter analysis and 3 Flutter tests |
| Setup & doctor (`<PROJECT_ROOT>`) | `./scripts/linux/Setup-Vela.sh` | **OK** | Node 22.23.1, npm 10.9.8, Java 17.0.21.1, Flutter 3.50.3, Android SDK 36.0.0 (`[✓]`), Connected device (`2 available`) |
| Backend build (`apps/backend`) | `npm run build` | **OK** | `nest build` clean (via `./scripts/linux/Test-Vela.sh` after final edit) |
| Backend unit tests | `OTP_PROVIDER=off npm test` | **41/41 passed**, 8 suites | `22.451 s` |
| Backend e2e | `npm run test:e2e` | **4/4 passed**, 1 suite | `security.e2e-spec.ts`, `15.904 s` |
| Local integration (real server, temp data) | `node test/local.cjs` | **all stages passed** | incl. voice-call flag, file upload/delete, recovery, restart persistence |
| Flutter static analysis (`apps/mobile`) | `flutter analyze` | **No issues found** | `7.8 s` |
| Flutter tests | `flutter test` | **3/3 passed** | `12 s` (`two_clients_test.dart`, `vault_crypto_test.dart`, `widget_test.dart`) |
| Debug APK | `./scripts/linux/Build-Vela-APK.sh` | **OK** | `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` (`209,339,402` bytes / `200M`, SHA-256 `58856edb98abb526f510c0190eb2e2aa0f6565382f5ebf544b6d22ffe83989b7`); fallback `Android/Vela-Android-debug.apk` (`209,410,562` B, SHA-256 `f369848f...`) preserved |
| Local server & tunnel scripts | `./scripts/linux/Start-Vela.sh`, `Start-Vela-LAN.sh`, `Start-Vela-Tunnel.sh`, `Stop-Vela*.sh`, `Check-Vela-Health.sh` | **OK** | `HTTP 200` (`database: "ok"`) on `127.0.0.1:3000`, hotspot `<PC-LAN-IP>:3000`, and `trycloudflare.com` (`HTTP 101` WebSocket verified) |
| Physical device (Redmi Note 10 Pro) | `adb reverse tcp:3000 tcp:3000`, `adb install -r`, `am start -W` | **Install & launch OK** | USB reverse forwarding set (`UsbFfs tcp:3000 tcp:3000`), APK installed (`Success`), cold-launched `.MainActivity` (`+6s342ms`); interactive 2-phone checklist **not yet run** |
| Release APK/AAB, iOS build | — | **not performed** | — |

_Earlier 2026-12-20 Windows 11 run logs (`be-build7`, `be-jest7`, `be-e2e7`, `be-local8`, `fa9`, `ft8a`, `ft8b`, `ft9`, `apk9`) and handover-archive validation results (section 9) are preserved for reference._

## 5. Bugs and problems solved

Full list: [fixed-bugs.md](../fixed-bugs.md) (backend B1–B31, mobile K2 and M2–M31). Every listed bug is fixed in
code; items marked "device" there can only be confirmed on a phone. Notable problems and their verified solutions:

| Problem | Solution | Verified by |
|---|---|---|
| Local `PGLiteSocketServer` defaulted to `maxConnections: 1`, causing transient `503` ("database: unreachable") when Prisma recycled its ~5-min idle pool connection | `new PGLiteSocketServer({db,host:'127.0.0.1',port:0,maxConnections:8})` in `apps/backend/scripts/local.cjs` (lines 33-34; `connection_limit=1` kept on `DATABASE_URL`) | `./Test-Vela.sh` + 10+ min idle `HTTP 200` health check |
| `gradle.properties` (`-Xmx8G` / `MaxMetaspaceSize=4G`) caused swap exhaustion/OOM on 7.1 GiB RAM Ubuntu host | `org.gradle.jvmargs=-Xmx2560m -XX:MaxMetaspaceSize=768m -XX:ReservedCodeCacheSize=256m`, `kotlin.daemon.jvmargs=-Xmx1024m -XX:MaxMetaspaceSize=512m`, `org.gradle.workers.max=2` | clean `./scripts/linux/Build-Vela-APK.sh` (`200M` APK built) + `./scripts/linux/Test-Vela.sh` |
| Node 22 `npm ci` hung/timed out with ProtonVPN `ipv6leakintrf0` active | `NODE_OPTIONS="--no-network-family-autoselection --dns-result-order=ipv4first"` in `scripts/linux/Setup-Vela.sh` when `ipv6leakintrf0` exists | `./scripts/linux/Setup-Vela.sh` |
| Intermittent uncaught `WebSocketConnectionClosed` from `socket_io_client` 3.1.6 after a server-side disconnect (revoked session) — failed the two-client test randomly | `lib/core/network/quiet_close_web_socket.dart`: custom connector passed with `setWebSocketConnector(...)` in `socket_service.dart`; swallows only that close error. No patching of the pub cache. (M31) | 3 consecutive `flutter test` passes |
| Gateway listeners captured a temporary `forwardRef` instance, so events from REST/services (read receipts, revocations…) went nowhere (B24) | listeners bound in `onModuleInit` (realtime module) | `local.cjs` |
| Voice-call screen used `peerName!` on a possibly null name | `_initial()` helper in `video_call_screen.dart` | analyze + tests |
| Inline comments in env files are unsafe with `process.loadEnvFile` | `.env.local.example` keeps comments on their own lines | review |
| Docs drifted from code (device-link code is the AES key itself, 45 s ring timeout, health fields, no local key pinning, minSdk 24 = Android 7.0, UI labels) | docs corrected | review against code |
| Docs contained this PC's user path; `tools.ps1` hard-coded `C:\dev-tools` | placeholders `<PROJECT_ROOT>`; `tools.ps1` reads `VELA_TOOLS_ROOT` and skips missing folders | `Export-VelaHandover.ps1` privacy scan; tools.ps1 checked on this PC and with a missing root |

## 6. Files changed

**Session `0c0ca581` — development (M3–M6)**
Backend: `src/modules/auth/{auth.service.ts,auth.controller.ts,auth.service.spec.ts,dto/auth.dto.ts,otp/email-otp.provider.ts}`,
`src/modules/realtime/{realtime.gateway.ts,realtime-events.ts,dto/realtime.dto.ts}`,
`src/modules/{messages,conversations,calls,media,notifications,users,privacy,vault,health}/…`, `src/storage.ts`,
`prisma/schema.prisma` (+`FILE`), `prisma/migrations/20261221000000_file_messages/` (additive), `test/local.cjs`,
`test/security.e2e-spec.ts`, `.env.example`, `.env.local.example` (new).
Mobile (lib): `app/{app.dart,router.dart}`, `core/network/{socket_service.dart,quiet_close_web_socket.dart (new)}`,
`core/crypto/e2ee_service.dart`, `core/platform/device_files.dart` (new), `core/storage/secure_token_storage.dart`,
`core/widgets/user_avatar.dart` (new),
`features/auth/{data/auth_models.dart,data/auth_repository.dart,presentation/{auth_controller,welcome_screen,login_screen,signup_screen,recovery_screen,account_code}.dart}`,
`features/chat/{data/chat_models.dart,data/chat_repository.dart,presentation/{chat_controller,chat_thread_screen,chats_list_screen,inbox}.dart}`,
`features/calls/presentation/{call_controller,video_call_screen,calls_history_screen}.dart`,
`features/media/{data/media_repository.dart,presentation/media_viewer_screen.dart}`,
`features/home/presentation/main_shell_screen.dart`,
`features/settings/presentation/{settings_screen,link_device,edit_profile_screen,sessions_screen}.dart`,
`features/users/presentation/user_search_screen.dart`, `features/vault/{data/vault_crypto_service.dart,presentation/vault_tab_screen.dart}`.
Mobile (other): `pubspec.yaml` (`web_socket` direct, `socket_io_client ^3.1.6` = locked version), `pubspec.lock`,
`test/two_clients_test.dart` (new; replaces `test/local_check.dart`).
Android: `MainActivity.kt`, `VelaPlatform.kt` (new), `VelaConnectionService.kt` (new), `VelaFileProvider.kt` (new),
`res/xml/vela_file_paths.xml` (new), `AndroidManifest.xml`.
Docs/infra: `README.md`, `docs/{architecture,security-model,api-spec,deployment,zero-cost-guide,testing-report,fixed-bugs,limitations}.md`,
`infra/env/backend.env.example`, `infra/docker-compose.yml` (comment), `.gitignore` (`.logs/`).

**Handover milestone (M7) — no application code changed**
New: `START_HERE.md`, `AI_CONTEXT.md`, `AI_SCRATCHPAD.md`, `SETUP_NEW_COMPUTER.md`, `CORE_FUNCTIONALITY.md`,
`FREE_INFRASTRUCTURE.md`, `DATA_MIGRATION.md`, `TESTING_AND_VERIFICATION.md`, `FUTURE_ROADMAP.md`, `AGENTS.md`,
`CLAUDE.md`, `HANDOVER_INVENTORY.md`, `Export-VelaHandover.ps1`.
Changed: `PROJECT_PROGRESS.md` (this file), `tools.ps1` (portable: `VELA_TOOLS_ROOT`, skips missing folders — same
result on the original PC), `README.md` and `docs/{architecture,testing-report}.md` (placeholders instead of this
PC's paths, links to the handover docs).

**Linux takeover & workspace organization milestones (M8–M9 — 2026-12-21)**
New: `docs/ai/INITIAL_PROMPT.md`, `docs/ai/HOW_TO_RUN_ON_THIS_PC.md`, `scripts/linux/{tools,Setup-Vela,Start-Vela,Start-Vela-LAN,Start-Vela-Tunnel,Stop-Vela,Stop-Vela-Tunnel,Check-Vela-Health,Build-Vela-APK,Test-Vela}.sh`, `backups/`.
Moved: handover/AI markdown files consolidated under `docs/ai/`; Windows scripts under `scripts/windows/`; dev viewer under `scripts/dev/`.
Changed: root `README.md`, `.gitignore`, `apps/backend/scripts/local.cjs` (`maxConnections: 8`), `apps/mobile/android/gradle.properties` (bounded JVM heap/workers for 8 GiB hosts), `docs/ai/*.md`, `docs/{architecture,deployment,testing-report,zero-cost-guide}.md`.

## 7. Known issues and technical debt

| Issue | Impact | Where |
|---|---|---|
| Two-device interactive tests pending | Unknown device-only bugs may exist (UI, WebRTC media, notifications, service, biometrics, pickers) | whole app |
| Release build type signed with the debug key; no keystore | A release APK must not be distributed as is | `apps/mobile/android/app/build.gradle.kts` |
| No push service (no FCM/APNs) — by design (zero cost) | No notifications when the app is killed; background reachability depends on the optional foreground service | `VelaConnectionService.kt` |
| No TURN relay by default (STUN only) | Calls between different networks / strict NATs may fail | calls module, `TURN_*` settings |
| Release builds accept only `https://` servers; local mode is plain HTTP | Release APK needs a TLS reverse proxy or tunnel | `app_config.dart` |
| Peer identity keys are not pinned on the phone; no safety-number verification | A malicious server could substitute keys (trust-on-server) | `e2ee_service.dart`, [security-model.md](../security-model.md) |
| PGlite runs with a single connection (`connection_limit=1`) | Fine for one PC / a few users; not for scale | `scripts/local.cjs` |
| Reports are stored but there is no moderation/admin interface | Reports can only be read from the database | `privacy.service.ts` |
| Debug APK is ~209–243 MB (debug kernel + all ABIs) | Large sideload; release/split-per-abi not tried | build config |
| Flutter build warns that some plugins still apply the Kotlin Gradle plugin ("Future versions of Flutter will fail to build…") | Builds fine today; may break with a future Flutter upgrade — upgrade the affected plugins first | plugin versions in `pubspec.yaml` |
| No `analysis_options.yaml` (the `flutter_lints` rules are not enabled) | Weaker static analysis | `apps/mobile` |
| `ios/` never built; iOS permissions/background modes unverified | iOS not usable without work on a Mac | `apps/mobile/ios` |
| `apps/mobile/integration/` is an empty placeholder folder | none | — |
| `apps/backend/.vela/check` and `.vela/restart-test` are old test data folders | none; **left untouched by rule** (never delete user data) | `apps/backend/.vela/` |

## 8. Remaining tasks — prioritized next steps
1. **P0 — Interactive verification** with two phones (or phone + emulator) following the manual checklist in
   [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md); record every result (pass/fail + date + device) here.
2. **P0 — Fix whatever the device run finds**, re-run all automated checks, update this file.
3. **P1 — Release readiness**: own signing key (kept outside the project), HTTPS endpoint (self-hosted reverse proxy
   or tunnel), release APK build and test, `analysis_options.yaml` with `flutter_lints`.
4. **P1 — Calls across networks**: self-hosted TURN (coturn) configured through `TURN_*` settings, then test.
5. **P2 — Security hardening**: identity-key verification (safety numbers / key pinning), moderation view for reports.
6. **P3 — Optional**: push notifications (needs FCM/APNs accounts — not zero-cost on iOS), iOS build on a Mac,
   PostgreSQL + S3-compatible storage for multi-user hosting.
Details, effort and dependencies: [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md).

## 9. Handover milestone (M7) — archive and validation
_Filled in after the archive was built and validated; see [HANDOVER_INVENTORY.md](HANDOVER_INVENTORY.md)._

## 10. Commands to resume (any computer)
```bash
# Ubuntu / Linux (from <PROJECT_ROOT>):
./scripts/linux/Setup-Vela.sh
./scripts/linux/Start-Vela-LAN.sh --background   # or ./scripts/linux/Start-Vela.sh --background for USB only
./scripts/linux/Start-Vela-Tunnel.sh --background # optional remote HTTPS+WSS tunnel
./scripts/linux/Check-Vela-Health.sh
./scripts/linux/Test-Vela.sh
./scripts/linux/Build-Vela-APK.sh
```
```powershell
cd "<PROJECT_ROOT>"
. .\scripts\windows\tools.ps1      # optional: portable tools folder from $env:VELA_TOOLS_ROOT (default C:\dev-tools); skipped if absent
cd apps\backend; npm ci; npm run prisma:generate; npm run build; $env:OTP_PROVIDER='off'; npm test; npm run test:e2e; node test\local.cjs; cd ..\..
cd apps\mobile; flutter pub get; flutter analyze; flutter test; flutter build apk --debug; cd ..\..
.\scripts\windows\Start-Vela.cmd -Lan   # run the server for phones on the same Wi-Fi (or without -Lan for USB/emulator)
```
Linux daily instructions: [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md). Windows / cross-PC notes: [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md).

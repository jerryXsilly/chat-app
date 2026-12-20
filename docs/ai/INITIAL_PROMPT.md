# Master Takeover Prompt for AI Assistants (`INITIAL_PROMPT.md`)

Copy and paste the entire prompt inside the code block below when starting a new session with any AI coding assistant (Codex, Claude, Gemini, Antigravity, Cursor, etc.) opened inside `<PROJECT_ROOT>`.

All AI onboarding, context, scratchpad, progress, setup, verification, and architecture documents now live together under `docs/ai/` and `docs/` so the project root stays clean.

---

```text
You are taking over my existing application called Vela.

Act as a senior full-stack developer, Flutter engineer, backend architect, DevOps engineer, security engineer, and QA engineer.

Your primary responsibility is to understand the complete existing project using the organized documentation under docs/ai/ and docs/, configure this computer (Linux, macOS, or Windows), install all required dependencies, resolve compatibility issues, and run the complete application end to end.

Do not assume that this computer already has development tools installed, and do not assume fixed paths such as C:\dev-tools or previous usernames.

==================================================
PHASE 1 — UNDERSTAND THE COMPLETE PROJECT
==================================================

Before making any changes, locate and read the project documentation in one place under docs/ai/ and docs/:

1. README.md (project root overview)
2. docs/ai/START_HERE.md
3. docs/ai/AGENTS.md
4. docs/ai/CLAUDE.md
5. docs/ai/AI_CONTEXT.md
6. docs/ai/PROJECT_PROGRESS.md
7. docs/ai/AI_SCRATCHPAD.md
8. docs/ai/SETUP_NEW_COMPUTER.md
9. docs/ai/HOW_TO_RUN_ON_THIS_PC.md
10. docs/ai/CORE_FUNCTIONALITY.md
11. docs/ai/TESTING_AND_VERIFICATION.md
12. docs/ai/FREE_INFRASTRUCTURE.md
13. docs/ai/DATA_MIGRATION.md
14. docs/ai/FUTURE_ROADMAP.md
15. docs/ai/HANDOVER_INVENTORY.md
16. All reference documents inside docs/ (architecture.md, security-model.md, api-spec.md, deployment.md, zero-cost-guide.md, testing-report.md, fixed-bugs.md, limitations.md)

After reading the documentation, inspect the actual source code in apps/backend, apps/mobile, infra/, and scripts/ (Linux scripts in scripts/linux/, Windows scripts in scripts/windows/).

Understand:
- Original project objectives & complete architecture
- Existing features, previously fixed bugs, and known limitations
- Pending development & current resume point in docs/ai/AI_SCRATCHPAD.md
- Database schema & additive migrations (apps/backend/prisma/)
- Backend and frontend integration, API endpoints (/api/v1/*), and Socket.IO events (/realtime)
- Authentication, session rotation/revocation, E2EE key management, media encryption, WebRTC calling, notifications/background service, encrypted vault, and local storage

Treat the actual source code as the source of truth wherever documentation disagrees. Do not repeat completed work unnecessarily.

==================================================
PHASE 2 — INSPECT THIS COMPUTER
==================================================

Detect:
- Operating system, kernel/version, CPU architecture, RAM, free disk space
- Existing development tools and versions (Node.js, npm, Git, Flutter, Dart, Java JDK, Android SDK, ADB, Gradle, shell environment)
- Network interfaces, available ports, active firewall settings, and any VPN interfaces (e.g., IPv6 Happy Eyeballs quirks with Node 22)
- Connected physical Android devices (adb devices -l) vs emulators

Compare with project baseline versions (around Node 22, Flutter 3.50.3, Dart 3.14.3, JDK 17, NestJS 11, Prisma 6, PGlite 0.6.3, Socket.IO 4, WebRTC) using lockfiles and Gradle configs. Reuse compatible installed tools wherever possible.

==================================================
PHASE 3 — AUTOMATIC USER-LOCAL SETUP
==================================================

Install and configure only the missing free development tools from official trusted sources, preferring user-local paths (on Linux, ~/.local/vela-tools wired through scripts/linux/tools.sh; on Windows, scripts/windows/tools.ps1) without altering system-wide configs unnecessarily.

Configure:
- Tool paths, JAVA_HOME, ANDROID_HOME, Flutter SDK, Android SDK, ADB
- Backend npm dependencies and Prisma client
- Flutter pub dependencies and clean memory bounds for Gradle on <= 8 GB RAM machines
- Local storage directories (apps/backend/.vela/) and generated local secrets (never expose or hardcode secrets)

Ask for my intervention only when genuinely necessary (privileged system actions, license acceptance if interactive, physical USB/UI prompts on a phone, or explicit confirmation before exposing any port publicly).

==================================================
PHASE 4 — STRICT ZERO-COST & SECURITY REQUIREMENTS
==================================================

Keep the entire setup 100% free and private by default:
- NestJS backend + embedded PGlite database + local encrypted object storage (apps/backend/.vela/)
- Username/password + one-time recovery codes + optional email OTP (OTP_PROVIDER=off by default)
- Socket.IO real-time messaging + WebRTC calling + local encrypted vault

Never introduce paid SMS/OTP/email/cloud databases/object storage/push/hosting/credit cards/trials.
Never delete or reset apps/backend/.vela/ or backups/.
Never print, log, commit, or share secrets.json, .env*, keys, tokens, or recovery codes.
Keep all auth, E2EE, validation, rate limits, and additive-only migrations intact.
Do not deploy, purchase services, or accept third-party terms on my behalf without explicit confirmation.

==================================================
PHASE 5 — SETUP AND RUN THE BACKEND
==================================================

Inspect and use the existing scripts:
- Linux: scripts/linux/Setup-Vela.sh, Start-Vela.sh, Start-Vela-LAN.sh, Stop-Vela.sh, Check-Vela-Health.sh, Test-Vela.sh, Build-Vela-APK.sh (and optional Start-Vela-Tunnel.sh / Stop-Vela-Tunnel.sh only when remote internet access is explicitly requested)
- Windows: scripts/windows/Start-Vela.cmd, Start-Vela.ps1, tools.ps1
- Backend runner: apps/backend/scripts/local.cjs

Verify compilation (npm run build), database connectivity, API endpoints, Socket.IO gateway, restart persistence, and:
http://127.0.0.1:3000/api/v1/health -> HTTP 200 with "database": "ok".

==================================================
PHASE 6 — SETUP & RUN THE ANDROID APPLICATION
==================================================

Inspect apps/mobile and preserve Android/Vela-Android-debug.apk (and backups/) as intact fallbacks.
1. Run flutter doctor and resolve Android toolchain issues.
2. Run flutter pub get, flutter analyze, and flutter test.
3. Build a fresh debug APK (./scripts/linux/Build-Vela-APK.sh on Linux or flutter build apk --debug) and verify its size/checksum.
4. Check connected physical phones via adb devices -l. If a physical phone is connected, deploy to the phone without erasing existing app data (adb install -r) and do not start an emulator unless I ask for one. If no device is connected, leave clear connection/install steps.

==================================================
PHASE 7 — CONNECT MOBILE AND BACKEND
==================================================

Support whichever network setup is available on this PC:
- Physical phone over USB: adb reverse tcp:3000 tcp:3000 -> in Vela Welcome screen tap Server (top right) -> http://127.0.0.1:3000
- Physical phones over Wi-Fi or mobile hotspot: start LAN server (scripts/linux/Start-Vela-LAN.sh or Start-Vela.cmd -Lan) -> tap Server -> http://<PC-LAN-IP>:3000
- Android emulator (if requested): http://10.0.2.2:3000
- Remote phones without LAN/router (only when explicitly asked): temporary zero-cost Quick Tunnel (scripts/linux/Start-Vela-Tunnel.sh) stopped promptly after testing

==================================================
PHASE 8 — COMPLETE VERIFICATION & BUG FIXING
==================================================

Run all automated tests after any code/config changes:
- Backend: npm run build, OTP_PROVIDER=off npm test (41 unit tests), npm run test:e2e (4 security tests), node test/local.cjs
- Mobile: flutter analyze, flutter test (3 tests including two_clients_test.dart), debug APK build

Report real observed results honestly. Never claim physical-device UI, calling audio/video, biometrics, gallery/file pickers, or notifications work unless actually tested on a real device. If anything fails, diagnose root cause, apply a targeted fix without weakening security or encryption, add regression tests if needed, and re-run verification.

==================================================
PHASE 9 — UPDATE DOCUMENTATION & KEEP WORKSPACE CLEAN
==================================================

Keep the workspace cleanly organized:
- AI handover/onboarding/runbook/progress docs stay in docs/ai/
- Reference architecture/security/API docs stay in docs/
- Scripts stay in scripts/linux/, scripts/windows/, scripts/dev/
- Keep root limited to README.md, package.json, .gitignore, and top-level directories

Before finishing:
1. Update docs/ai/PROJECT_PROGRESS.md, docs/ai/AI_SCRATCHPAD.md, docs/ai/AI_CONTEXT.md, docs/ai/TESTING_AND_VERIFICATION.md, and docs/ai/HOW_TO_RUN_ON_THIS_PC.md with real versions, changes, test results, and exact startup/resume steps.
2. Stop only the background processes if asked to shut down, or state clearly what is left running and how to stop it cleanly.

Provide a concise final report covering:
1. Application setup status
2. Installed development tools
3. Backend running status
4. Database connectivity status
5. Backend URL
6. Mobile connection address
7. APK location
8. Automated test results
9. Physical-device testing results
10. Bugs discovered and fixed
11. Remaining limitations
12. Exact instructions for starting tomorrow
```

> **Vela source, setup and verification**
>
> All AI study, handover, setup, verification, and runbook documents live together in `docs/ai/`. Open [INITIAL_PROMPT.md](INITIAL_PROMPT.md) for the master AI starter prompt, [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md) for daily Linux usage, or [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md) for a new computer. Build the debug APK with `./scripts/linux/Build-Vela-APK.sh` or the Windows commands in section 6. Copy `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` to your Android phone. Keep the server running while testing.
>
> For handover context, read [AI_CONTEXT.md](AI_CONTEXT.md) and [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md). [HANDOVER_INVENTORY.md](HANDOVER_INVENTORY.md) records package scope and limitations.

# START HERE — Vela project handover

**Vela** is a private messenger: an Android app (Flutter) with end-to-end encrypted 1:1 chats, encrypted
photos/videos/files, 1:1 voice and video calls (WebRTC) and an encrypted vault. It has its own small server
(NestJS) that runs **for free on a Linux or Windows PC** — no phone number, SMS, cloud account or credit card needed.

This file is the single entry point for a person or an AI assistant taking over the project on any computer.
`<PROJECT_ROOT>` below means the project root folder (containing `README.md`, `package.json`, `apps/`, `docs/`, and `scripts/`).

---

## 1. What is done
| | |
|---|---|
| Backend (NestJS 11, Prisma 6, Socket.IO 4, PGlite local mode) | Implemented and **tested**: build, 41/41 unit, 4/4 e2e, full local integration incl. restart persistence |
| Android app (Flutter 3.50.3) | Implemented; `flutter analyze` clean; 3/3 tests incl. a two-client test against a real backend; debug APK builds |
| On a real phone / emulator | The debug APK installed and launched on a Redmi Note 10 Pro. Interactive tests with two phones are pending. |
| iOS | Folder exists, never built |
| Documentation | Guides and source are tracked in Git. APKs, server data and backups stay on the original machine. |

Evidence, history and the full status matrix: [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md).

## 2. Reading order
| # | Document (`docs/ai/`) | Why |
|---|---|---|
| 0 | [INITIAL_PROMPT.md](INITIAL_PROMPT.md) | ready-to-paste master prompt for any new AI assistant |
| 1 | **START_HERE.md** (this file) | orientation & structure overview |
| 2 | [AI_CONTEXT.md](AI_CONTEXT.md) | master knowledge: architecture, security design, data model, invariants, diagrams |
| 3 | [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md) | history, what is tested/unverified, known issues, next steps |
| 4 | [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md) | short working memory: priorities, decisions, common mistakes, resume point |
| 5 | [AGENTS.md](AGENTS.md) / [CLAUDE.md](CLAUDE.md) | rules for AI assistants |
| 6 | [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md) & [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md) | Linux daily runbook and cross-platform fresh PC setup |
| 7 | [CORE_FUNCTIONALITY.md](CORE_FUNCTIONALITY.md) | per-feature reference: screens, endpoints, events, data flow, tests |
| 8 | [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md) | every test command, latest results, manual device checklist |
| 9 | [FREE_INFRASTRUCTURE.md](FREE_INFRASTRUCTURE.md) | what is free, what would need extra infrastructure |
| 10 | [DATA_MIGRATION.md](DATA_MIGRATION.md) | moving an existing server's data (accounts, messages, secrets) securely |
| 11 | [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md) | prioritized remaining work and release checklist |
| 12 | [HANDOVER_INVENTORY.md](HANDOVER_INVENTORY.md) | what the archive contains/excludes and how it was validated |
| — | [README.md](../../README.md), `docs/*.md` | project overview; architecture, security model, API, deployment, bug list |

## 3. What the handover archive contains — and what it deliberately does not
- **Contains:** all source code (backend, Flutter app, Android, iOS folders), Prisma schema and migrations, lockfiles,
  config templates (`*.example`), assets, start scripts, tests and all documentation.
- **Does not contain:** `node_modules`, generated build directories (`dist`, `build`, `.dart_tool`, `.gradle`), the local server data
  `apps/backend/.vela/` (database, uploaded files, generated secrets), real `.env` files, signing keys, logs,
  machine-specific generated files, previous backups. These are recreated by the setup steps — except existing
  user data, which is moved separately and securely: [DATA_MIGRATION.md](DATA_MIGRATION.md).

## 4. Run it
**Linux (Ubuntu):**
```bash
cd "<PROJECT_ROOT>"
./scripts/linux/Setup-Vela.sh               # check user-local tools & install dependencies
./scripts/linux/Start-Vela-LAN.sh --background # USB, hotspot, or private Wi-Fi
./scripts/linux/Check-Vela-Health.sh
```
**Windows:**
```powershell
cd "<PROJECT_ROOT>"
.\scripts\windows\Start-Vela.cmd          # installs packages if needed, builds and starts the server (USB phone / emulator)
.\scripts\windows\Start-Vela.cmd -Lan     # same, reachable by phones on the same Wi-Fi
```
Phone setup (USB, Wi-Fi/hotspot, Quick Tunnel, emulator):
[README.md](../../README.md), [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md), and [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md).

## 5. Test it
```bash
cd "<PROJECT_ROOT>" && ./scripts/linux/Test-Vela.sh
```
```powershell
cd "<PROJECT_ROOT>"; . .\scripts\windows\tools.ps1
cd apps\backend; npm run build; $env:OTP_PROVIDER='off'; npm test; npm run test:e2e; node test\local.cjs; cd ..\..
cd apps\mobile; flutter pub get; flutter analyze; flutter test; cd ..\..
```
Expected: 41 unit + 4 e2e passed, `local.cjs` prints its stages without errors, `No issues found!`, `All tests
passed!`. Details and the manual device checklist: [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md).

If PowerShell restricts scripts, use the included Windows launcher or the npm.cmd commands. Follow the local policy for running trusted local scripts.

## 6. Rebuild the Android app (optional)
```powershell
cd "<PROJECT_ROOT>\apps\mobile"; flutter build apk --debug
adb install -r build\app\outputs\flutter-apk\app-debug.apk
```
Release builds are not ready (debug-signed, need an HTTPS server) — see [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md).

## 7. What is unfinished (top items)
1. **Interactive verification** of every flow with two phones (or phone + emulator).
2. Release readiness: own signing key, HTTPS endpoint, release APK test.
3. TURN relay for calls across different networks (self-hosted coturn).
4. Identity-key verification (peer keys are not pinned), moderation view for reports.
5. Optional: push notifications (FCM/APNs), iOS build (needs a Mac), PostgreSQL/S3 hosting.

## 8. Continue development
1. Read the documents in §2 (at least 1–5).
2. Set up the computer, run §5 and confirm everything is green on the new machine.
3. Pick the top item from [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md) → Priorities.
4. After each milestone update [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md) and [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md).
5. To hand over again: `.\scripts\windows\Export-VelaHandover.ps1` creates a source archive. It excludes `backups/` and APK files.

## 9. Master Starter Prompt
Copy the complete ready-to-run Phase 1–12 prompt from [**`INITIAL_PROMPT.md`**](INITIAL_PROMPT.md).
Quick summary: read `docs/ai/` and inspect the real code before making changes; zero-cost only; keep `apps/backend/.vela/`, `backups/`, E2EE, and security intact; report only verified results; stop only processes you started.

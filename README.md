# Vela — Private Messaging, Calls & Encrypted Vault

Vela is a private, end-to-end encrypted 1:1 messenger with a Flutter Android app (`apps/mobile`) and a NestJS backend (`apps/backend`) that runs **for free on your own computer** using embedded PGlite and local encrypted file storage (no paid SMS, cloud hosting, or credit cards needed).

> **AI Assistants:** All onboarding, rules, architecture notes, testing status, and the reusable setup prompt live together in [`docs/ai/`](docs/ai/START_HERE.md). Copy [`docs/ai/INITIAL_PROMPT.md`](docs/ai/INITIAL_PROMPT.md) to hand this project to any AI assistant.

---

## Project Structure

```text
Chat/
├── apps/
│   ├── backend/              NestJS + Prisma + Socket.IO + embedded PGlite server
│   └── mobile/               Flutter Android client
├── docs/
│   ├── ai/                   AI study & handover docs, daily runbooks, INITIAL_PROMPT.md
│   └── *.md                  Technical architecture, API spec, security & deployment refs
├── infra/                    Optional Docker / PostgreSQL / MinIO / coturn templates
├── scripts/
│   ├── linux/                Ubuntu/Linux setup, start, stop, tunnel, build & test scripts
│   ├── windows/              Windows PowerShell / Batch launchers & handover exporter
│   └── dev/                  Developer helper utilities
├── package.json
└── README.md
```

---

## Quick Start (Linux / Ubuntu)

Use Node.js 22 and npm for the server. To build the Android app, install Flutter, JDK 17 and the Android SDK as described in [the setup guide](docs/ai/SETUP_NEW_COMPUTER.md). From the project root, run the following commands.

```bash
# 1. Install dependencies and build the backend
./scripts/linux/Setup-Vela.sh

# 2. Start local backend (Wi-Fi / hotspot / USB)
./scripts/linux/Start-Vela-LAN.sh --background

# 3. Check server & database health + detected LAN IP
./scripts/linux/Check-Vela-Health.sh

# 4. Stop only the Vela backend when done
./scripts/linux/Stop-Vela.sh
```

Other Linux scripts:
- `./scripts/linux/Test-Vela.sh` — run all backend (`build`, `unit`, `e2e`, `local.cjs`) + Flutter (`analyze`, `test`) checks
- `./scripts/linux/Build-Vela-APK.sh` — build debug APK (`apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`)
- `./scripts/linux/Start-Vela-Tunnel.sh --background` / `./scripts/linux/Stop-Vela-Tunnel.sh` — optional free temporary Cloudflare Quick Tunnel (`https://*.trycloudflare.com`) for remote mobile-data testing

Full Linux daily guide: [`docs/ai/HOW_TO_RUN_ON_THIS_PC.md`](docs/ai/HOW_TO_RUN_ON_THIS_PC.md).

---

## Quick Start (Windows)

```powershell
cd "<PROJECT_ROOT>"
.\scripts\windows\Start-Vela.cmd          # USB / emulator
.\scripts\windows\Start-Vela.cmd -Lan     # Wi-Fi / hotspot phones
```

Toolchain helper & fresh PC setup: [`docs/ai/SETUP_NEW_COMPUTER.md`](docs/ai/SETUP_NEW_COMPUTER.md).

---

## Connect Your Android Phone

1. Build the debug APK with `./scripts/linux/Build-Vela-APK.sh` or follow the [Windows build instructions](docs/ai/SETUP_NEW_COMPUTER.md). APKs and backup archives stay local.
   - Copy `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` to the phone and install it.
   - Over USB: `source ./scripts/linux/tools.sh && adb install -r apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`
2. On Vela's **Welcome** screen, tap **Server** (top right) and enter:
   - **USB (`adb reverse tcp:3000 tcp:3000`):** `http://127.0.0.1:3000`
   - **Same Wi-Fi or Phone Mobile Hotspot:** `http://<PC-LAN-IP>:3000` (shown by `Check-Vela-Health.sh`)
   - **Remote mobile data (optional Quick Tunnel):** `https://<random>.trycloudflare.com` (printed by `Start-Vela-Tunnel.sh`)
   - **Android emulator:** `http://10.0.2.2:3000`
3. Create separate accounts on each phone, save your recovery codes privately, search usernames, and start chatting.

---

## Data & Backups

- **All local data** (embedded PGlite DB, local secrets, encrypted uploads) lives in `apps/backend/.vela/`.
- Never commit or share `apps/backend/.vela/secrets.json` or `.env*`, and never delete `.vela/` or `backups/`.
- Stop the server (`./scripts/linux/Stop-Vela.sh`) before backing up `apps/backend/.vela/`. See [`docs/ai/DATA_MIGRATION.md`](docs/ai/DATA_MIGRATION.md).

---

## Documentation Index

- **AI Onboarding & Operations (`docs/ai/`):**
  - [`INITIAL_PROMPT.md`](docs/ai/INITIAL_PROMPT.md) — ready-to-paste master prompt for any AI assistant
  - [`START_HERE.md`](docs/ai/START_HERE.md) — entry point & reading order
  - [`HOW_TO_RUN_ON_THIS_PC.md`](docs/ai/HOW_TO_RUN_ON_THIS_PC.md) — daily Linux commands, phone connect, backups & troubleshooting
  - [`SETUP_NEW_COMPUTER.md`](docs/ai/SETUP_NEW_COMPUTER.md) — setup guide (Linux & Windows)
  - [`AI_CONTEXT.md`](docs/ai/AI_CONTEXT.md) — architecture, E2EE design, DB schema, invariants
  - [`PROJECT_PROGRESS.md`](docs/ai/PROJECT_PROGRESS.md) — milestones, feature status, verification results
  - [`AI_SCRATCHPAD.md`](docs/ai/AI_SCRATCHPAD.md) — current priorities, decisions, resume point
  - [`AGENTS.md`](docs/ai/AGENTS.md) / [`CLAUDE.md`](docs/ai/CLAUDE.md) — assistant rules
  - [`CORE_FUNCTIONALITY.md`](docs/ai/CORE_FUNCTIONALITY.md) — per-feature screen/API/event map
  - [`TESTING_AND_VERIFICATION.md`](docs/ai/TESTING_AND_VERIFICATION.md) — test suites & manual device checklist
  - [`FREE_INFRASTRUCTURE.md`](docs/ai/FREE_INFRASTRUCTURE.md) · [`DATA_MIGRATION.md`](docs/ai/DATA_MIGRATION.md) · [`FUTURE_ROADMAP.md`](docs/ai/FUTURE_ROADMAP.md) · [`HANDOVER_INVENTORY.md`](docs/ai/HANDOVER_INVENTORY.md)
- **Technical Reference (`docs/`):**
  - [`architecture.md`](docs/architecture.md) · [`security-model.md`](docs/security-model.md) · [`api-spec.md`](docs/api-spec.md) · [`deployment.md`](docs/deployment.md) · [`zero-cost-guide.md`](docs/zero-cost-guide.md) · [`testing-report.md`](docs/testing-report.md) · [`fixed-bugs.md`](docs/fixed-bugs.md) · [`limitations.md`](docs/limitations.md)

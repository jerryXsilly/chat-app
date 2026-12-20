# Instructions for AI coding assistants — Vela

Vela is a private, end-to-end encrypted 1:1 messenger: Flutter Android app (`apps/mobile`) + NestJS backend
(`apps/backend`) that runs free on a Windows PC (PGlite + local files). All project rules and AI handover documents live together under `docs/ai/` (not in the project root). Details live in the documents below — do not duplicate them here.

## 1. Read before doing anything
1. [START_HERE.md](START_HERE.md) — what the project is, reading order, how to run/test/build (see [INITIAL_PROMPT.md](INITIAL_PROMPT.md) for the full onboarding prompt).
2. [AI_CONTEXT.md](AI_CONTEXT.md) — architecture, security design, invariants ("Things that MUST be preserved").
3. [PROJECT_PROGRESS.md](PROJECT_PROGRESS.md) — history, status matrix, evidence, known issues.
4. [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md) — current priorities, decisions, common mistakes, resume point.
5. As needed: [CORE_FUNCTIONALITY.md](CORE_FUNCTIONALITY.md), [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md),
   [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md), [SETUP_NEW_COMPUTER.md](SETUP_NEW_COMPUTER.md),
   [FREE_INFRASTRUCTURE.md](FREE_INFRASTRUCTURE.md), [DATA_MIGRATION.md](DATA_MIGRATION.md),
   [FUTURE_ROADMAP.md](FUTURE_ROADMAP.md), and reference files in [../architecture.md](../architecture.md) / `docs/*.md`.

Then **inspect the real implementation** of anything you will touch. The code is the source of truth; if a
document disagrees with the code, fix the document (or report the discrepancy).

## 2. Rules
- **Preserve working functionality.** Small, targeted changes. No rewrites, re-scaffolding or "upgrade everything".
- **Zero cost.** No paid services, mandatory accounts, credit cards or expiring trials. Any new provider must be
  optional, configurable, and default to off/local. Document anything that needs external infrastructure.
- **Protect data.** Never delete, overwrite or reset `apps/backend/.vela/` (or any `VELA_DATA` folder), never touch
  `_original-backup-*.zip` or other backups. Migrations are additive only: a new folder in
  `apps/backend/prisma/migrations/` with a later timestamp; no `DROP`/destructive changes; never run
  `prisma migrate reset` or `db push` against real data.
- **Keep encryption compatible.** Do not change E2EE/vault algorithms, constants, message/file formats or
  secure-storage keys without a versioned migration path that keeps existing data readable.
- **Never expose secrets.** Never print, log, commit or archive `secrets.json`, `.env`/`.env.local`, tokens, private
  keys, recovery codes or signing keys. Use `*.example` files with placeholders.
- **Keep security intact.** Keep authorization checks, data isolation, validation and rate limits. Never add
  hard-coded OTPs, universal passwords or auth bypasses. Development-only features stay out of production
  (console OTP provider, `http://` only in debug builds, `scripts/local.cjs` refuses `NODE_ENV=production`).
  Never weaken security to make a test pass.
- **Be honest about verification.** Never report a test as passed unless you ran it and saw it pass. Device,
  call-media, notification and hardware behaviour is unverified unless tested on a real device or emulator — say so.
- **Processes and external actions.** Stop only processes you started. Do not publish, deploy, purchase services or
  accept agreements on the owner's behalf.

## 3. How to work
- **Baseline first:** run the regression checks (commands in [TESTING_AND_VERIFICATION.md](TESTING_AND_VERIFICATION.md)
  and [AI_SCRATCHPAD.md](AI_SCRATCHPAD.md)) and note the real results before changing code.
- **After backend changes:** `npm run build` (the local server loads `dist/main`), `npm test` (with
  `OTP_PROVIDER=off`), `npm run test:e2e`, `node test/local.cjs` — all in `apps/backend` (or `./scripts/linux/Test-Vela.sh` from root).
- **After app changes:** `flutter analyze`, `flutter test` (needs the backend built), and `flutter build apk --debug`
  (`./scripts/linux/Build-Vela-APK.sh` on Linux) when Android/native code or dependencies changed — in `apps/mobile`.
- **After every milestone:** update `docs/ai/PROJECT_PROGRESS.md` (history row, status matrix, test table) and
  `docs/ai/AI_SCRATCHPAD.md`. Keep `docs/ai/AI_CONTEXT.md` / `docs/ai/CORE_FUNCTIONALITY.md` / `docs/api-spec.md` in sync with behaviour changes.
- **Before ending a session:** record unresolved issues, failed approaches and the exact resume point in
  `docs/ai/AI_SCRATCHPAD.md`.
- **New handover archive:** `.\scripts\windows\Export-VelaHandover.ps1` (sanitized; scans for secrets; never overwrites).

## 4. Environment notes
- Linux bash: source `./scripts/linux/tools.sh` (or run scripts directly from `./scripts/linux/`) to put `~/.local/vela-tools` and NVM Node 22 on PATH.
- Windows PowerShell 5.1: no `&&`/`||` — use `;` and check `$LASTEXITCODE`. Dot-source `. .\scripts\windows\tools.ps1` to put a
  portable toolchain (`$env:VELA_TOOLS_ROOT`, default `C:\dev-tools`) on PATH; missing folders are skipped.
- Do not assume this PC's user name, drive letters or folder layout. Use `<PROJECT_ROOT>`-style placeholders in docs.
- Generated, machine-specific files (`android/local.properties`, `GeneratedPluginRegistrant.*`,
  `ios/Flutter/Generated.xcconfig`, `.flutter-plugins-dependencies`) are recreated by Flutter — do not edit them.

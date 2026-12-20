# Vela transfer package

- **Windows server and client source** in apps/backend and apps/mobile, with package lockfiles, Prisma schema, migrations, tests and launchers. The server builds on first startup with Node.js and npm. Internet is needed for dependencies.
- **Android test build** in Android/Vela-Android-debug.apk. This includes multiple CPU architectures. It is a debug build for private testing. It is not a store release.
- **Guides** in `docs/ai/` (`INITIAL_PROMPT.md`, `START_HERE.md`, `HOW_TO_RUN_ON_THIS_PC.md`, `SETUP_NEW_COMPUTER.md`), `README.md`, and `docs/`. The AI notes and feature guide capture work in progress. Short setup, data migration and roadmap notes supplement the technical documentation.
- **Excluded** are existing accounts, database contents, uploads, real environment files, personal secrets, signing keys, toolchains, installed dependencies, build caches, backups and local logs.
- **Future exports** from `scripts/windows/Export-VelaHandover.ps1` exclude `backups/` and APK files. This combined package adds the Android debug build under `Android/`.

## APK SHA-256

F369848F8345F79101F7F600FF323A4D9CFB072C1A3EF5E099560C8925AB0E64

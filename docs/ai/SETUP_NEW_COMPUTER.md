# Vela on a second computer (Linux or Windows)

The repository includes the backend (`apps/backend`) and Flutter mobile app (`apps/mobile`). Build the debug APK from source using the steps below. User-local or Windows scripts are provided; full daily instructions for this Ubuntu Linux PC live in [HOW_TO_RUN_ON_THIS_PC.md](HOW_TO_RUN_ON_THIS_PC.md).

## Linux (Ubuntu 26.04.1 LTS — verified 2026-12-21)
User-local tools on this workstation live in `~/.local/vela-tools/` (`java` 17.0.21.1, `flutter` 3.50.3, `android` SDK platforms 34/35/36 + build-tools 36.0.0 + platform-tools 37.0.3 + NDK 28.2.13676358 + CMake 3.22.1 + `bin/cloudflared`) alongside NVM Node `v22.23.1`.
1. Verify setup & install dependencies (handles ProtonVPN IPv6 `ipv6leakintrf0` for `npm ci`): `./scripts/linux/Setup-Vela.sh`
2. Start server for USB/local (`./scripts/linux/Start-Vela.sh --background`) or trusted private Wi-Fi/hotspot (`./scripts/linux/Start-Vela-LAN.sh --background`). Optional temporary HTTPS tunnel: `./scripts/linux/Start-Vela-Tunnel.sh --background`.
3. Verify health & detected Wi-Fi URL: `./scripts/linux/Check-Vela-Health.sh` (`HTTP 200`, `"database":"ok"`).
4. Run all automated checks: `./scripts/linux/Test-Vela.sh` (backend build/41 unit/4 e2e/`test/local.cjs`, `flutter analyze`, 3 Flutter tests).
5. Rebuild APK: `./scripts/linux/Build-Vela-APK.sh` → `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`.
6. Stop only Vela: `./scripts/linux/Stop-Vela.sh` (and `./scripts/linux/Stop-Vela-Tunnel.sh` if tunnel was started).
7. Connect phone: USB (`source ./scripts/linux/tools.sh && adb reverse tcp:3000 tcp:3000`, server `http://127.0.0.1:3000`) or private Wi-Fi/hotspot (`http://<PC-LAN-IP>:3000`, ensuring `ufw` allows port `3000` if enabled). On Xiaomi/MIUI/HyperOS phones, enable **Install via USB** in Developer options before `adb install -r` (or copy the APK via MTP). Confirmed working on Redmi Note 10 Pro.

## Run the server and connect a phone (Windows)
1. Clone the repository or extract the ZIP to a writable local folder, such as C:\Projects\Vela. Open `<PROJECT_ROOT>` (containing `README.md` and `scripts/`).
2. Install Node.js 22 with npm and Git for Windows. Open a new PowerShell window in `<PROJECT_ROOT>`. Run `node --version` and `npm.cmd --version` to confirm the tools are on PATH. First startup needs internet for dependencies.
3. On a trusted private Wi-Fi network, run `.\scripts\windows\Start-Vela.cmd -Lan`. Allow private-network access only if Windows asks. Keep the server window open. Do not expose this debug HTTP service to the public internet.
4. Check http://127.0.0.1:3000/api/v1/health on the PC. Expect an OK response for both server and database.
5. Build the app using the Windows instructions below and install `app-debug.apk` on Android. On the same private Wi-Fi or mobile hotspot, open **Server** at the top right of the Welcome screen and enter the LAN address shown by the server, including port 3000. Use a test account. Save its recovery code privately. See [README.md](../../README.md) for USB and emulator options.
6. Press Ctrl+C in the server terminal to stop. When moving to a fresh machine without `.vela/`, backup/restore `apps/backend/.vela/` per [DATA_MIGRATION.md](DATA_MIGRATION.md) rather than starting empty if preserving data.

## Rebuild the app if needed (Windows)
For development use Flutter 3.50.3, JDK 17 and Android SDK tools. Run `flutter doctor`, then run these commands from `<PROJECT_ROOT>` in PowerShell.

```powershell
. .\scripts\windows\tools.ps1
Set-Location apps\mobile
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The APK is created under `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`. Linux/PC setup, build, automated tests, and APK install/cold launch on the Redmi Note 10 Pro are verified; interactive 2-phone flows remain pending.
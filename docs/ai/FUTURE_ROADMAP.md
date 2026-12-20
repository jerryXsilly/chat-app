# Vela development priorities

## First finish physical Android device verification (Ubuntu PC setup complete)

1. Vela previously launched on a Redmi Note 10 Pro. For USB testing, reconnect the phone and run `adb reverse tcp:3000 tcp:3000`. Run `./scripts/linux/Start-Vela-LAN.sh --background` (plus optional `./scripts/linux/Start-Vela-Tunnel.sh --background` for remote tests) on the PC. On the Welcome screen, tap **Server** (top right) and enter `http://127.0.0.1:3000` (USB), `http://<PC-LAN-IP>:3000` (Wi-Fi/hotspot), or the Quick Tunnel URL, install the APK on a second Android phone, and follow the [device checklist](TESTING_AND_VERIFICATION.md).
2. Test bidirectional calls, backgrounding, screen lock, Wi-Fi interruptions and reconnects. Confirm message delivery, permissions, notifications and battery behavior on actual phones.
3. Check file selection, biometrics, account recovery and vault restore with disposable data. Record OS and app versions, reproducible failures and test results in PROJECT_PROGRESS.md.

## Before public use

- Review authentication, key verification and the privacy model. Keep existing encrypted data compatible.
- Use HTTPS for the server and configure release signing outside the source tree. Test installation and upgrades.
- Validate backup and recovery, deletion and handling of reports. Document what happens when connectivity drops.

## Optional improvements

Evaluate cross-network WebRTC relay support, background push delivery and iOS packaging separately. Keep the free local setup working. See [limitations](../limitations.md) and [deployment notes](../deployment.md).
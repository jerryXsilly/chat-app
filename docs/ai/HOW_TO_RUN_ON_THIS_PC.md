# How to Run Vela on This Computer (Ubuntu Linux)

This guide covers daily startup, stopping, connecting Android phones, rebuilding/installing the APK, backups, and troubleshooting on this Linux workstation. All infrastructure is 100% local and free (NestJS + embedded PGlite + local files, username/password + recovery codes, `OTP_PROVIDER=off`).

## Quick Reference (Scripts in Project Root)

Run all commands from your Vela project root (`<PROJECT_ROOT>`, containing `README.md`, `apps/`, `docs/`, `scripts/`):

```bash
cd <PROJECT_ROOT>
```

| Task | Command |
| :--- | :--- |
| Load local Node/Java/Flutter/ADB/`cloudflared` on `PATH` (for manual commands) | `source ./scripts/linux/tools.sh` |
| Start backend (USB / localhost only, background) | `./scripts/linux/Start-Vela.sh --background` |
| Start backend for Wi-Fi / LAN / Hotspot phones (background) | `./scripts/linux/Start-Vela-LAN.sh --background` |
| Expose backend remotely over free temporary HTTPS tunnel (background) | `./scripts/linux/Start-Vela-Tunnel.sh --background` |
| Check backend + database health, LAN IP, and active tunnel | `./scripts/linux/Check-Vela-Health.sh` |
| Stop only the managed Vela backend | `./scripts/linux/Stop-Vela.sh` |
| Stop only the managed Quick Tunnel | `./scripts/linux/Stop-Vela-Tunnel.sh` |
| Run all automated backend + Flutter tests | `./scripts/linux/Test-Vela.sh` |
| Rebuild the Android debug APK | `./scripts/linux/Build-Vela-APK.sh` |
| Re-verify tools & dependencies (`npm`, Prisma, `flutter pub get`) | `./scripts/linux/Setup-Vela.sh` |

> [!NOTE]
> The helper scripts under `scripts/linux/` automatically source `scripts/linux/tools.sh` to locate `~/.local/vela-tools` (`java`, `flutter`, `android`, `bin/cloudflared`) and NVM Node `v22`, without modifying your system-wide shell configuration.

---

## 1. How to Start Vela

### For USB-connected phone or local testing (`127.0.0.1:3000`)

```bash
cd <PROJECT_ROOT>
./scripts/linux/Start-Vela.sh --background
```

Or run in the foreground (press `Ctrl+C` to stop):

```bash
./scripts/linux/Start-Vela.sh
```

### For two Android phones over the same private Wi-Fi (`0.0.0.0:3000`)

```bash
cd <PROJECT_ROOT>
./scripts/linux/Start-Vela-LAN.sh --background
```

Check `./scripts/linux/Check-Vela-Health.sh` to see the active LAN URL (for example, `http://<PC-LAN-IP>:3000` on `wlo1`).

> [!IMPORTANT]
> Only use `./scripts/linux/Start-Vela-LAN.sh` on a trusted home or private Wi-Fi/hotspot network. Never expose port `3000` directly without an explicit tunnel or proxy.

---

## 2. How to Stop Vela

```bash
cd <PROJECT_ROOT>
./scripts/linux/Stop-Vela.sh
```

`scripts/linux/Stop-Vela.sh` reads `.logs/vela-backend.pid`, verifies that the running PID is specifically `node scripts/local.cjs` with working directory `apps/backend`, sends `SIGTERM`, waits up to 10 seconds for clean PGlite shutdown, and removes the PID file. It will never stop unrelated processes.

---

## 3. How to Restart After a Computer Reboot

1. Open a terminal and go to the project directory:
   ```bash
   cd <PROJECT_ROOT>
   ```
2. Start the backend again (use `--lan` / `Start-Vela-LAN.sh` if phones connect over Wi-Fi/hotspot):
   ```bash
   ./scripts/linux/Start-Vela-LAN.sh --background
   ```
3. Confirm it is healthy:
   ```bash
   ./scripts/linux/Check-Vela-Health.sh
   ```
4. If you connect a phone by **USB cable** instead of Wi-Fi, re-establish USB port forwarding after every reboot or USB reconnect:
   ```bash
   source ./scripts/linux/tools.sh
   adb reverse tcp:3000 tcp:3000
   ```

Your database, uploaded files, and generated local secrets in `apps/backend/.vela/` are automatically preserved across reboots.

---

## 4. How to Access Backend Health

Run:

```bash
./scripts/linux/Check-Vela-Health.sh
```

Or query directly with `curl`:

```bash
curl -sS http://127.0.0.1:3000/api/v1/health
```

A healthy response returns HTTP `200`:

```json
{"status":"ok","service":"vela-backend","database":"ok","timestamp":"..."}
```

Backend logs are written to `.logs/vela-backend.log` when launched with `--background`.

---

## 5. How to Connect Android Phones

Every mobile device must point to your running backend using the **Server** button at the top-right of the Vela Welcome screen (by default on a fresh install, it shows `Server: http://10.0.2.2:3000`, which only works on an Android emulator).

### Option A: Two Physical Phones Over Wi-Fi or Phone Mobile Hotspot (Recommended for 2-Phone Calling & Chat)

1. Start the LAN backend:
   ```bash
   ./scripts/linux/Start-Vela-LAN.sh --background
   ```
2. Connect the PC and Phone 2 to your Wi-Fi network — or directly to **Phone 1's mobile hotspot** (no home router required).
3. Find your PC's Wi-Fi IP with `./scripts/linux/Check-Vela-Health.sh` (look at the `wlo1 -> http://...` line; DHCP leases can change on reconnect).
4. On **both** Android phones, go back to the **Welcome** screen -> tap **Server** (top right) -> enter:
   ```text
   http://<PC-LAN-IP>:3000
   ```
   You should see `Connected to Vela` and `Server: http://<PC-LAN-IP>:3000` on the Welcome screen.
5. Register two separate accounts (e.g., `alice` on Phone 1 and `bob` on Phone 2), save each recovery code safely, search for the other user, and start messaging/calling.

### Option B: Single Physical Phone Over USB Cable (ADB Reverse)

1. Enable **USB debugging** on the phone (**Settings -> About phone -> tap MIUI/Build number 7 times -> Developer options -> USB debugging**).
2. Connect the USB cable and verify ADB sees the device:
   ```bash
   source ./scripts/linux/tools.sh
   adb devices -l
   ```
3. Forward phone port `3000` to your PC's port `3000`:
   ```bash
   adb reverse tcp:3000 tcp:3000
   ```
4. On the **Welcome** screen in Vela -> tap **Server** (top right) -> enter:
   ```text
   http://127.0.0.1:3000
   ```

### Option C: Android Emulator (If Used Later)

Point **Server** (or default Android build) to:

```text
http://10.0.2.2:3000
```

### Option D: Remote Friend Over Mobile Data (Optional Free Quick Tunnel)

When your friend is not on your Wi-Fi or mobile hotspot, you can expose your running local backend temporarily over HTTPS + WSS using the official open-source `cloudflared` binary in `~/.local/vela-tools/bin/cloudflared` (zero cost, no account, governed by Cloudflare Quick Tunnel terms; stop it as soon as you finish testing):

```bash
./scripts/linux/Start-Vela-LAN.sh --background
./scripts/linux/Start-Vela-Tunnel.sh --background
```

1. Copy the printed `https://<random>.trycloudflare.com` URL (also shown by `./scripts/linux/Check-Vela-Health.sh`). Note that Quick Tunnel URLs change every time the tunnel restarts.
2. On **both** phones (Welcome screen -> **Server** top-right), enter that `https://<random>.trycloudflare.com` URL and tap **Connect**.
3. When finished testing, stop both cleanly:
   ```bash
   ./scripts/linux/Stop-Vela-Tunnel.sh && ./scripts/linux/Stop-Vela.sh
   ```

> [!NOTE]
> Chat, encrypted media/files, and vault sync work over the Quick Tunnel. Voice/video calling across separate mobile carriers can still fail without a self-hosted TURN server (`coturn`).

---

## 6. How to Install and Rebuild the Android APK

### APK Locations

- **Freshly built debug APK**
  `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk`
- **Original fallback APK in the local transfer package**
  `Android/Vela-Android-debug.apk` (duplicate transfer backup kept in `backups/`)

### Install via USB (`adb`)

1. Connect your phone via USB with **USB debugging** enabled.
   - On Xiaomi / Redmi (MIUI / HyperOS) phones, also enable **Install via USB** under **Developer options** (and ensure **USB debugging (Security settings)** if prompted), or install manually via file transfer below.
2. Install without wiping existing app data (`-r` preserves data):
   ```bash
   source ./scripts/linux/tools.sh
   adb install -r apps/mobile/build/app/outputs/flutter-apk/app-debug.apk
   ```
   If multiple devices are connected, pass `-s <DEVICE_SERIAL>` (shown by `adb devices`).

### Install Without ADB (Phone-to-Phone / USB File Transfer / Share)

1. Copy `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` to the phone's `Download/` folder via USB file transfer (MTP) or local transfer.
2. Open the phone's Files app, tap `app-debug.apk`, and allow installation from unknown sources if prompted.

### Rebuild the Debug APK After Code Changes

```bash
cd <PROJECT_ROOT>
./scripts/linux/Build-Vela-APK.sh
```

The script runs `flutter pub get`, `flutter build apk --debug`, stops the Gradle background daemon afterward to free RAM, and prints the APK size and SHA-256 checksum.

---

## 7. Where Data Is Stored & How to Back It Up

All persistent backend state is stored in one directory:

- **Vela data root**: `apps/backend/.vela/`
  - **Embedded PGlite database**: `apps/backend/.vela/db/`
  - **Local generated secrets** (JWT keys, etc.): `apps/backend/.vela/secrets.json`
  - **Uploaded encrypted media & vault blobs**: stored under the same `.vela/` data root (`apps/backend/.vela/`, e.g., `objects/` once files are uploaded)

> [!CAUTION]
> **Never commit, share, or print `apps/backend/.vela/secrets.json`**, and never delete `apps/backend/.vela/` or run destructive database resets (`prisma migrate reset`, `db push`) against real data.

### Safe Backup Procedure

1. Stop the backend cleanly so all PGlite writes are flushed to disk:
   ```bash
   cd <PROJECT_ROOT>
   ./scripts/linux/Stop-Vela.sh
   ```
2. Copy or archive the entire `apps/backend/.vela/` directory to a safe private backup location (note it contains `secrets.json`, so encrypt/protect the backup):
   ```bash
   tar -czf ~/vela-data-backup-$(date +%F).tar.gz -C <PROJECT_ROOT>/apps/backend .vela
   ```
3. Restart Vela when finished:
   ```bash
   ./scripts/linux/Start-Vela-LAN.sh --background
   ```

Back up phone-side account **recovery codes** separately offline (written down or in a password manager), because E2EE keys and account recovery rely on them.

---

## 8. Common Troubleshooting

### 1. Phone cannot reach `http://<PC-LAN-IP>:3000` over Wi-Fi
- Verify you started the backend with `./scripts/linux/Start-Vela-LAN.sh --background` (not `Start-Vela.sh`, which binds `127.0.0.1` only).
- Verify your Wi-Fi IP with `./scripts/linux/Check-Vela-Health.sh` — router/hotspot DHCP may have assigned a new IP.
- Check Ubuntu firewall (`sudo ufw status`). (`/etc/ufw/ufw.conf` has `ENABLED=no` by default on this PC, so incoming hotspot/LAN traffic is allowed; if you enable `ufw`, allow only your private Wi-Fi/hotspot subnet on port `3000`, e.g., `sudo ufw allow from 192.168.1.0/24 to any port 3000 proto tcp`).
- Ensure your router does not have "AP/Client Isolation" enabled (guest Wi-Fi networks often block device-to-device traffic).
- If ProtonVPN is active on the PC, ensure **LAN connections** are allowed in ProtonVPN settings, or disconnect VPN while testing local Wi-Fi P2P calls between phones.

### 2. `adb install` fails with `INSTALL_FAILED_USER_RESTRICTED` (Xiaomi / MIUI / HyperOS)
- Open **Settings -> Additional settings -> Developer options** -> enable **Install via USB**.
- Alternatively, copy `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` to the phone over USB File Transfer (MTP) and tap the APK on the phone to install.

### 3. `npm ci` hangs or times out when ProtonVPN is connected
- Node 22 Happy Eyeballs can hang when ProtonVPN's `ipv6leakintrf0` interface is active.
- `./scripts/linux/Setup-Vela.sh` handles this automatically; if running `npm ci` manually while ProtonVPN is active, prefix with:
  ```bash
  NODE_OPTIONS="--no-network-family-autoselection --dns-result-order=ipv4first" npm ci
  ```

### 4. ADB device shows `unauthorized` or is not listed
- Replug the USB cable, switch phone USB mode to **File Transfer (MTP)** if needed, unlock the phone screen, and tap **Allow USB debugging** on the prompt.
- Restart ADB:
  ```bash
  source ./scripts/linux/tools.sh
  adb kill-server && adb start-server && adb devices -l
  ```

### 5. `503` error or database issue on `/api/v1/health`
- Check `.logs/vela-backend.log` for startup errors.
- Restart cleanly:
  ```bash
  ./scripts/linux/Stop-Vela.sh && ./scripts/linux/Start-Vela-LAN.sh --background
  ```
- Verify `./scripts/linux/Check-Vela-Health.sh` returns `HTTP Status: 200` and `"database":"ok"`.

### 6. Gradle build uses too much RAM or swaps heavily
- Project memory limits are configured in `apps/mobile/android/gradle.properties` (`-Xmx2560m` for Gradle, `-Xmx1024m` for Kotlin daemon, `org.gradle.workers.max=2`) specifically for ~7.1 GiB RAM systems.
- Use `./scripts/linux/Build-Vela-APK.sh`, which stops the Gradle daemon cleanly after building (`gradlew --stop`).

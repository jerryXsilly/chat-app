# Testing report

_Latest verification run: **2026-12-21** on **Ubuntu 26.04.1 LTS** (Node `v22.23.1`, npm `10.9.8`, OpenJDK `17.0.21.1`, Flutter `3.50.3` / Dart `3.14.3`, Android SDK `36.0.0`). Earlier Windows 11 baseline ran 2026-12-20._
All automated tests use temporary data directories and never touch `apps/backend/.vela`.

## Results
| Check | Command | Result |
|---|---|---|
| Backend compile | `npm run build` | ✔ |
| Backend unit tests | `OTP_PROVIDER=off npm test` | ✔ 8 suites, **41 tests** (`22.451 s`) |
| Backend HTTP security tests | `npm run test:e2e` | ✔ 1 suite, **4 tests** (`15.904 s`) |
| Backend integration (real HTTP + Socket.IO + PGlite + local storage, incl. restart) | `node test/local.cjs` | ✔ all stages + restart persistence |
| Flutter static analysis | `flutter analyze` | ✔ No issues found (`7.8 s`) |
| Flutter tests | `flutter test` | ✔ **3 tests** (`12 s`: `two_clients_test.dart`, `vault_crypto_test.dart`, `widget_test.dart`) |
| Android build | `./scripts/linux/Build-Vela-APK.sh` (`flutter build apk --debug`) | ✔ `apps/mobile/build/app/outputs/flutter-apk/app-debug.apk` (`209,339,402` bytes, SHA-256 `58856edb98abb526f510c0190eb2e2aa0f6565382f5ebf544b6d22ffe83989b7`) |
| Local server & tunnel scripts | `./scripts/linux/Start-Vela.sh`, `Start-Vela-LAN.sh`, `Start-Vela-Tunnel.sh`, `Stop-Vela*.sh`, `Check-Vela-Health.sh` | ✔ `HTTP 200` (`database: "ok"`), verified LAN hotspot + Cloudflare Quick Tunnel HTTPS & `HTTP 101` WebSocket handshake |
| Physical Android device (Redmi Note 10 Pro `M2101K6P`, Android 13) | `adb reverse tcp:3000 tcp:3000`, `adb install -r`, `am start -W` | ✔ USB reverse forwarding active, fresh APK installed (`Success`), cold-launched `.MainActivity` (`+6s342ms`); in-app interactive 2-phone manual checklist **not yet run** |

### Backend unit suites
auth (OTP delivery rules, provider off/console/production, throttling, wrong-code attempts, refresh
rotation and reuse detection, recovery with replacement code, single-use codes, sign out other
sessions), users, conversations, messages, media, calls, notifications, vault.

### Backend e2e (`test/security.e2e-spec.ts`)
Health + Helmet headers; email options hidden without a provider; protected routes reject anonymous
requests; DTOs reject unknown properties.

### Backend integration (`test/local.cjs`) stages
Signups, session checks, search, direct conversations · socket send acknowledged + REST retry
de-duplicated · read receipts/unread counts · incoming call delivery, missed calls + notification ·
call accept/SDP/ICE relay/termination · delete-for-me · vault metadata + signed URLs · media attachment
round trip · voice-call flag relayed to the callee ("Incoming voice call"), invalid flag rejected ·
socket handshake auth, payload validation, `SYSTEM` rejection · REST read receipts +
multi-device read sync · delivered receipts for messages received while offline · multi-device ringing,
busy detection, answered-elsewhere · encrypted FILE message + blob removal on delete-for-everyone ·
notifications read-all/unread count · avatar upload/verification/signed download · live session
revocation · chat identity reset · account deletion with password · refresh rotation, logout,
one-time recovery, password login · **accounts, messages and sessions persist across a restart**.

### Two-client Flutter test (`apps/mobile/test/two_clients_test.dart`)
Starts a temporary backend, then drives the real app services (API client, socket service, E2EE,
media repository, vault services) for several simulated devices with separate secure storage:
1. sign-up of alice, bob, carol (username + password + recovery code);
2. conversation detail with peer key; E2EE text both ways; the recipient's notification is titled
   "Message from alice" and contains no plaintext (recorded through a test alert sink — real Android
   notifications are untouched);
3. delivered and read receipts; typing indicator;
4. encrypted photo; encrypted FILE message decrypted into the shared cache; unencrypted attachment refused;
5. device link (wrong code rejected) and chat-key reset with decryption of older messages;
6. live session revocation (socket event + HTTP 401); "sign out all other devices";
7. password reset with recovery code → replacement code; every code single-use; old password rejected;
8. account deletion (wrong password rejected; login impossible afterwards);
9. vault backup and restore on a new device (wrong recovery key rejected);
10. backend restart → both sockets reconnect, a new message flows, history persisted.

### Problems the tests found during this work
- An intermittent failure of the two-client test exposed an uncaught `WebSocketConnectionClosed`
  error inside socket_io_client when the server closes a revoked session's socket (M31, fixed with a
  tolerant WebSocket connector; the suite then passed twice in a row).
- A mistake in a newly added integration stage (a duplicated variable name) stopped `local.cjs` from
  starting once; it was corrected and the full script re-run successfully.

## Manual checklist for real phones (partially run; end-to-end two-phone checklist pending)
Use two phones (or a phone + emulator) with `./scripts/linux/Start-Vela-LAN.sh` (same Wi-Fi/hotspot) or `.\scripts\windows\Start-Vela.cmd -Lan` (Windows).

| # | Step | Expected |
|---|---|---|
| 1 | Install APK, set server address, create two accounts | "Connected to Vela", recovery code shown |
| 2 | Chat both ways, reply, delete for everyone | message status changes sent → delivered → read; typing and online shown |
| 3 | Send photo, video, PDF; open, "Open with…", "Save to device" | previews and files open; saved copies appear in gallery/Downloads |
| 4 | Video call A→B: accept, mute, camera off, flip, speaker, hang up | audio/video both ways; history shows duration |
| 4b | Voice call A→B (phone icon): accept, earpiece/speaker, mute, hang up | "Incoming voice call"; no camera light on either phone |
| 5 | Call and decline; call and do not answer for 45 s | "Declined"; "Missed call" + notification on B |
| 6 | B in background (home button) | message and call notifications appear; tapping opens the chat/call |
| 7 | Enable *Stay connected in the background*, allow battery exemption, lock phone 10 min | messages still arrive; permanent "Vela is running" notification |
| 8 | Turn Wi-Fi off/on on one phone | "Connecting…" banner, then queued messages sync |
| 9 | Stop and restart the PC server | apps reconnect; history intact |
| 10 | Vault: create PIN, add photo, lock/unlock, fingerprint, backup, restore on the second phone | items decrypt only after unlock; restore needs the recovery key |
| 11 | Settings → Devices: sign out the other phone | it returns to the sign-in screen immediately |
| 12 | Forgot password with recovery code | new code shown, all devices signed out |
| 13 | Link chat keys to a second phone of the same account | old messages readable there |
| 14 | Block/unblock, report | blocked user cannot message/call |
| 15 | Delete account | sign-in no longer possible |

## Reproduce
```bash
# Linux (Ubuntu):
cd "<PROJECT_ROOT>"
./scripts/linux/Setup-Vela.sh
./scripts/linux/Test-Vela.sh
./scripts/linux/Build-Vela-APK.sh
```
```powershell
cd "<PROJECT_ROOT>"; . .\scripts\windows\tools.ps1
cd apps\backend; npm.cmd run build; $env:OTP_PROVIDER='off'; npm.cmd test; npm.cmd run test:e2e; node test\local.cjs
cd ..\mobile; flutter analyze; flutter test; flutter build apk --debug
```

# Known limitations

## Needs external infrastructure (see `zero-cost-guide.md`)
- **Away from home:** phones must reach the PC (same Wi-Fi, USB, or emulator). Internet access needs a
  public address/VPN/VPS, HTTPS and usually a domain.
- **Calls across networks:** without a TURN relay, calls between different networks (mobile data,
  other homes, strict NATs) often fail to connect. Same-Wi-Fi calls work without TURN.
- **No push service:** when Android kills the app process, or the user force-stops it, messages and
  calls are not received until Vela is opened again. *Stay connected in the background* keeps a
  foreground service running to reduce this, but battery savers (especially on some manufacturers'
  phones) can still stop it. Messages are never lost — they are delivered when the app reconnects.

## Product scope
- 1:1 chats and 1:1 voice/video calls only (no groups, no screen sharing). Call history does not
  record whether a call was voice or video.
- Attachments up to 64 MB; avatars up to 5 MB (JPEG/PNG/WebP).
- Searching inside a chat covers the messages loaded on the phone (scroll up / pull to load more);
  the server cannot search encrypted content.
- Notification history and call history show the latest 50 entries.
- Android only. iOS code paths exist but were never built or tested.

## Security model
- Static X25519 keys per account (no double ratchet → no per-message forward secrecy).
- No key verification screen; key-change warnings come from the server (see `security-model.md`).
- Metadata (who talks to whom and when, sizes, profile data) is visible to the server operator.
- On `http://` LAN connections (debug APK) passwords and tokens are not encrypted in transit; message
  contents still are. Use HTTPS beyond a trusted home network.
- Losing every device that holds your chat keys makes old messages unreadable; losing the vault
  PIN/password **and** the vault recovery key makes the vault unrecoverable. This is by design.

## Operations
- Local mode is single-process (embedded PGlite). It suits a household or small group; use PostgreSQL
  server mode for more users. Migrating local data to PostgreSQL is not automated.
- Upload/download links in local mode are signed with a key that changes on every server start;
  transfers running during a restart fail and are retried by the user.
- If the PC's LAN address changes (DHCP), enter the new address in the app (or reserve the address in
  the router).
- The debug APK is large (~240 MB, contains all CPU architectures and debugging support) and slower
  than a release build; release builds require an HTTPS server.
- The release build type is still signed with the debug key until you configure your own key.

## Not verified on physical devices (this session)
No phone was connected while this work was done. The following are implemented and compile, and their
logic is partly covered by automated tests, but they have **not** been confirmed on real hardware:
voice and video calls (camera, microphone, earpiece/speaker, ICE/TURN), system notifications and notification taps,
the full-screen incoming-call screen, the background foreground service and battery-optimisation
prompt, biometric vault unlock, the Android document picker/saver and "Open with…", gallery saving.
Use the checklist in `testing-report.md`.

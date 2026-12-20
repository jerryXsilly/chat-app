# Zero-cost guide

Vela's default setup costs nothing: no subscriptions, no trials, no credit card, no paid SMS/email,
database, storage, hosting or push services.

## What runs for free on your own hardware
| Part | Free default | Licence / cost |
|---|---|---|
| Server | NestJS on your Linux/Windows PC (`scripts/linux/Start-Vela.sh` or `scripts/windows/Start-Vela.cmd`) | open source, runs locally |
| Database | PGlite (embedded PostgreSQL) in `apps/backend/.vela` | open source, local files |
| File storage | local folder `apps/backend/.vela/objects` | local files |
| Accounts | username + password + one-time recovery code | no phone/email needed |
| Messages, media, calls signalling | your server over Wi-Fi/USB | local network |
| Video calls | WebRTC peer-to-peer | open source |
| Vault | encrypted on the phone (+ optional encrypted backup on your server) | local |
| Android app | debug APK installed directly (sideloading) | no Play Store account needed |
| Toolchain | Node.js, Flutter, JDK, Android SDK | free downloads |

## Optional features and what they need
| Feature | Needs | Can it be free? |
|---|---|---|
| Email codes (sign-in/recovery by email) | an SMTP server | Usually: your own mailbox's SMTP with an app password (provider limits/terms apply) or a self-hosted mail server. Not guaranteed. Off by default. |
| Using Vela outside your home Wi-Fi | the server reachable from the internet: public IP + port forwarding, or a VPS, or a VPN into your home network | A self-hosted WireGuard VPN is free if your router allows port forwarding. Providers using carrier-grade NAT prevent this; VPS hosting is normally paid. Not guaranteed. |
| HTTPS (needed for release builds) | a domain name + certificate | Let's Encrypt certificates are free; domain names usually cost money (free subdomain services exist but are not guaranteed). |
| Calls between different networks | a TURN relay (coturn) on a public address | coturn is free/open source; the public address is the same problem as above. |
| STUN (helps calls through home routers) | a STUN server | Google's public STUN server is used by default: free, no account, no data besides connection checks. Set `STUN_URL=` to disable it; same-Wi-Fi calls still work. |
| Notifications while the app is fully closed | a push service | FCM is free of charge but needs a Google/Firebase account; UnifiedPush + self-hosted ntfy is open source. **Neither is implemented.** The free alternative used instead: *Stay connected in the background* (Android foreground service). |
| Publishing on Google Play | a developer account | one-time fee — not needed, install the APK directly. |
| iPhone app | Apple developer tools/account | not free for normal distribution; iOS is not built or tested. |

## Never used
- SMS or paid OTP providers (phone sign-up is not supported at all).
- Paid email APIs, paid databases, paid object storage, paid hosting, paid push services.
- Anything that needs a credit card, subscription or expiring trial.
- Automatic purchases, deployments or acceptance of terms on your behalf.

## Costs you might still have
- Electricity for the PC while the server runs.
- Mobile data if phones use Vela away from Wi-Fi (only possible with one of the optional setups above).

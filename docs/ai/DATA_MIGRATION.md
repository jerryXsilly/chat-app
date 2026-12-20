# Existing Vela data

This ZIP starts a new local server with empty storage. It does not transfer existing accounts, uploads, server credentials, chat keys or a personal vault.

If you need existing server data, first confirm the storage path printed at startup on the original PC. Local mode normally uses apps/backend/.vela. A custom VELA_DATA setting can point elsewhere.

1. Stop the original server cleanly. Preserve the original PC, app and recovery information. Create a separate private backup of the complete data directory while the server is stopped.
2. Transfer it privately using protected storage. Never send the data directory or credentials to an AI, a public repository or a shared handover archive.
3. On the new PC use the same application version and a separate empty destination. Stop any running destination server. Restore a copy of the full data directory together, including the database, objects and server secrets. Do not merge with or replace a populated destination.
4. Run one copy of the server. Check health, account access and existing media before switching over. Keep the original backup intact. Use the original installation if validation fails.

Server data alone cannot restore phone-only keys or private vault items. Check the device linking and vault recovery flows before resetting any phone. This migration was not performed as part of packaging.
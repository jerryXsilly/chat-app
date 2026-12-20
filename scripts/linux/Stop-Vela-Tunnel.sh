#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PID_FILE="$ROOT_DIR/.logs/vela-tunnel.pid"
URL_FILE="$ROOT_DIR/.logs/vela-tunnel.url"

if [ ! -f "$PID_FILE" ]; then
  rm -f "$URL_FILE"
  echo "No Vela tunnel PID file found at $PID_FILE (nothing owned by Start-Vela-Tunnel.sh to stop)."
  exit 0
fi

TARGET_PID="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
if [ -z "$TARGET_PID" ] || ! [[ "$TARGET_PID" =~ ^[0-9]+$ ]]; then
  echo "Invalid tunnel PID file; removing $PID_FILE."
  rm -f "$PID_FILE" "$URL_FILE"
  exit 0
fi

if ! kill -0 "$TARGET_PID" 2>/dev/null; then
  echo "Vela tunnel process (PID $TARGET_PID) is not running; cleaning stale PID file."
  rm -f "$PID_FILE" "$URL_FILE"
  exit 0
fi

CMDLINE="$(tr '\0' ' ' < "/proc/$TARGET_PID/cmdline" 2>/dev/null || true)"
if ! echo "$CMDLINE" | grep -q "cloudflared" || ! echo "$CMDLINE" | grep -q -- "--url"; then
  echo "Refusing to stop PID $TARGET_PID: it does not match this project's cloudflared quick tunnel ($CMDLINE)." >&2
  exit 1
fi

echo "Stopping Vela Quick Tunnel (PID $TARGET_PID)..."
kill -TERM "$TARGET_PID"
for _ in $(seq 1 20); do
  if ! kill -0 "$TARGET_PID" 2>/dev/null; then
    rm -f "$PID_FILE" "$URL_FILE"
    echo "Vela Quick Tunnel stopped cleanly."
    exit 0
  fi
  sleep 0.5
done

echo "Process did not exit after SIGTERM; sending SIGKILL..."
kill -KILL "$TARGET_PID" 2>/dev/null || true
rm -f "$PID_FILE" "$URL_FILE"
echo "Vela Quick Tunnel stopped."

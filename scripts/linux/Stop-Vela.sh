#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PID_FILE="$ROOT_DIR/.logs/vela-backend.pid"

if [ ! -f "$PID_FILE" ]; then
  echo "No Vela PID file found at $PID_FILE (nothing owned by Start-Vela.sh to stop)."
  exit 0
fi

TARGET_PID="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
if [ -z "$TARGET_PID" ] || ! [[ "$TARGET_PID" =~ ^[0-9]+$ ]]; then
  echo "Invalid PID file; removing $PID_FILE."
  rm -f "$PID_FILE"
  exit 0
fi

if ! kill -0 "$TARGET_PID" 2>/dev/null; then
  echo "Vela backend process (PID $TARGET_PID) is not running; cleaning stale PID file."
  rm -f "$PID_FILE"
  exit 0
fi

CMDLINE="$(tr '\0' ' ' < "/proc/$TARGET_PID/cmdline" 2>/dev/null || true)"
CWD="$(readlink -f "/proc/$TARGET_PID/cwd" 2>/dev/null || true)"
if ! echo "$CMDLINE" | grep -q "scripts/local.cjs" || [ "$CWD" != "$ROOT_DIR/apps/backend" ]; then
  echo "Refusing to stop PID $TARGET_PID: it does not match this project's Vela backend ($CMDLINE)." >&2
  exit 1
fi

echo "Stopping Vela backend (PID $TARGET_PID)..."
kill -TERM "$TARGET_PID"
for _ in $(seq 1 20); do
  if ! kill -0 "$TARGET_PID" 2>/dev/null; then
    rm -f "$PID_FILE"
    echo "Vela backend stopped cleanly."
    exit 0
  fi
  sleep 0.5
done

echo "Process did not exit after SIGTERM; sending SIGKILL..."
kill -KILL "$TARGET_PID" 2>/dev/null || true
rm -f "$PID_FILE"
echo "Vela backend stopped."

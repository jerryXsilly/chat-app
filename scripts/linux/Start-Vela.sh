#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=./tools.sh
source "$SCRIPT_DIR/tools.sh"

LAN=0
BACKGROUND=0
for arg in "$@"; do
  case "$arg" in
    --lan|-Lan|-lan) LAN=1 ;;
    --background|-d|--daemon) BACKGROUND=1 ;;
    -h|--help)
      echo "Usage: $0 [--lan] [--background]"
      echo "  --lan         Listen on 0.0.0.0 so phones on the same Wi-Fi/hotspot can connect"
      echo "  --background  Start detached in background (stop with ./scripts/linux/Stop-Vela.sh)"
      exit 0
      ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

LOG_DIR="$ROOT_DIR/.logs"
PID_FILE="$LOG_DIR/vela-backend.pid"
LOG_FILE="$LOG_DIR/vela-backend.log"
mkdir -p "$LOG_DIR"

if [ -f "$PID_FILE" ]; then
  OLD_PID="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    CMDLINE="$(tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null || true)"
    if echo "$CMDLINE" | grep -q "scripts/local.cjs"; then
      echo "Vela backend is already running (PID $OLD_PID)."
      echo "Run ./scripts/linux/Check-Vela-Health.sh or ./scripts/linux/Stop-Vela.sh first."
      exit 0
    fi
  fi
  rm -f "$PID_FILE"
fi

cd "$ROOT_DIR/apps/backend"

if [ ! -x node_modules/.bin/nest ]; then
  npm ci --no-audit --no-fund
fi
if [ ! -d node_modules/.prisma/client ]; then
  npm run prisma:generate
fi
npm run build

if [ "$LAN" -eq 1 ]; then
  export HOST="0.0.0.0"
fi
PORT="${PORT:-3000}"

if [ "$BACKGROUND" -eq 1 ]; then
  nohup node scripts/local.cjs </dev/null >"$LOG_FILE" 2>&1 &
  SERVER_PID=$!
  echo "$SERVER_PID" > "$PID_FILE"
  for _ in $(seq 1 30); do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
      echo "Vela backend exited unexpectedly. Log:" >&2
      cat "$LOG_FILE" >&2 || true
      rm -f "$PID_FILE"
      exit 1
    fi
    if curl -fsS "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
      echo "Vela backend started in background (PID $SERVER_PID)."
      grep -E '^(Vela files:|Android emulator:|LAN:)' "$LOG_FILE" || true
      exit 0
    fi
    sleep 1
  done
  echo "Timed out waiting for health check; see $LOG_FILE" >&2
  exit 1
fi

cleanup() {
  rm -f "$PID_FILE"
}
trap cleanup EXIT INT TERM

node scripts/local.cjs &
SERVER_PID=$!
echo "$SERVER_PID" > "$PID_FILE"
wait "$SERVER_PID"

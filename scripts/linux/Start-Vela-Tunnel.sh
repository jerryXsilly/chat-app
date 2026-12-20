#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=./tools.sh
source "$SCRIPT_DIR/tools.sh"

BACKGROUND=0
for arg in "$@"; do
  case "$arg" in
    --background|-d|--daemon) BACKGROUND=1 ;;
    -h|--help)
      echo "Usage: $0 [--background]"
      echo "  Exposes local Vela backend (http://127.0.0.1:\${PORT:-3000}) via a free temporary"
      echo "  Cloudflare Quick Tunnel (https://<random>.trycloudflare.com)."
      echo "  Stop anytime with ./scripts/linux/Stop-Vela-Tunnel.sh"
      exit 0
      ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

command -v cloudflared >/dev/null 2>&1 || {
  echo "ERROR: cloudflared not found on PATH (expected in ~/.local/vela-tools/bin/cloudflared)." >&2
  exit 1
}

PORT="${PORT:-3000}"
if ! curl -fsS "http://127.0.0.1:${PORT}/api/v1/health" >/dev/null 2>&1; then
  echo "ERROR: Local Vela backend is not responding on http://127.0.0.1:${PORT}/api/v1/health." >&2
  echo "Start it first with ./scripts/linux/Start-Vela-LAN.sh --background (or ./scripts/linux/Start-Vela.sh --background)." >&2
  exit 1
fi

LOG_DIR="$ROOT_DIR/.logs"
PID_FILE="$LOG_DIR/vela-tunnel.pid"
LOG_FILE="$LOG_DIR/vela-tunnel.log"
URL_FILE="$LOG_DIR/vela-tunnel.url"
mkdir -p "$LOG_DIR"

if [ -f "$PID_FILE" ]; then
  OLD_PID="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null; then
    CMDLINE="$(tr '\0' ' ' < "/proc/$OLD_PID/cmdline" 2>/dev/null || true)"
    if echo "$CMDLINE" | grep -q "cloudflared"; then
      echo "Vela Quick Tunnel is already running (PID $OLD_PID)."
      [ -s "$URL_FILE" ] && echo "Public URL: $(cat "$URL_FILE")"
      echo "Stop it with ./scripts/linux/Stop-Vela-Tunnel.sh first."
      exit 0
    fi
  fi
  rm -f "$PID_FILE" "$URL_FILE"
fi

rm -f "$URL_FILE"
: > "$LOG_FILE"

TUNNEL_ARGS=(
  tunnel
  --no-autoupdate
  --edge-ip-version 4
  --url "http://127.0.0.1:${PORT}"
)
if [ -n "${TUNNEL_PROTOCOL:-}" ]; then
  TUNNEL_ARGS+=(--protocol "$TUNNEL_PROTOCOL")
fi

if [ "$BACKGROUND" -eq 1 ]; then
  nohup cloudflared "${TUNNEL_ARGS[@]}" </dev/null >"$LOG_FILE" 2>&1 &
  TUNNEL_PID=$!
else
  cloudflared "${TUNNEL_ARGS[@]}" </dev/null >"$LOG_FILE" 2>&1 &
  TUNNEL_PID=$!
  cleanup() {
    if kill -0 "$TUNNEL_PID" 2>/dev/null; then
      kill -TERM "$TUNNEL_PID" 2>/dev/null || true
    fi
    rm -f "$PID_FILE" "$URL_FILE"
  }
  trap cleanup EXIT INT TERM
fi

echo "$TUNNEL_PID" > "$PID_FILE"

TUNNEL_URL=""
for _ in $(seq 1 40); do
  if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then
    echo "cloudflared exited unexpectedly. Log:" >&2
    cat "$LOG_FILE" >&2 || true
    rm -f "$PID_FILE" "$URL_FILE"
    exit 1
  fi
  TUNNEL_URL="$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' "$LOG_FILE" | head -n1 || true)"
  if [ -n "$TUNNEL_URL" ]; then
    echo "$TUNNEL_URL" > "$URL_FILE"
    break
  fi
  sleep 1
done

if [ -z "$TUNNEL_URL" ]; then
  echo "Timed out waiting for Quick Tunnel URL. See $LOG_FILE" >&2
  [ "$BACKGROUND" -eq 1 ] || cleanup
  exit 1
fi

echo "Vela Quick Tunnel active (PID $TUNNEL_PID): $TUNNEL_URL"
echo "In Vela app -> Welcome screen -> Server -> enter: $TUNNEL_URL"
echo "Stop when done testing with ./scripts/linux/Stop-Vela-Tunnel.sh"

if [ "$BACKGROUND" -eq 1 ]; then
  exit 0
fi

wait "$TUNNEL_PID"

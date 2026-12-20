#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PORT="${PORT:-3000}"
PID_FILE="$ROOT_DIR/.logs/vela-backend.pid"

if [ -f "$PID_FILE" ]; then
  PID="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    echo "Managed Vela PID: $PID (running)"
  else
    echo "Managed Vela PID file exists ($PID) but process is not running"
  fi
fi

echo "Checking http://127.0.0.1:${PORT}/api/v1/health ..."
TMP_BODY="$(mktemp)"
trap 'rm -f "$TMP_BODY"' EXIT
HTTP_CODE="$(curl -sS -o "$TMP_BODY" -w '%{http_code}' "http://127.0.0.1:${PORT}/api/v1/health" || true)"
echo "HTTP Status: ${HTTP_CODE:-unreachable}"
if [ -s "$TMP_BODY" ]; then
  cat "$TMP_BODY"
  echo ""
fi

LAN_IPS="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $2, $4}' | grep -vE '^(docker|br-|tun|proton)' || true)"
if [ -n "$LAN_IPS" ]; then
  echo "Detected local network interfaces:"
  echo "$LAN_IPS" | while read -r iface cidr; do
    echo "  $iface -> http://${cidr%/*}:${PORT}"
  done
fi

TUNNEL_PID_FILE="$ROOT_DIR/.logs/vela-tunnel.pid"
TUNNEL_URL_FILE="$ROOT_DIR/.logs/vela-tunnel.url"
if [ -f "$TUNNEL_PID_FILE" ] && [ -s "$TUNNEL_URL_FILE" ]; then
  TPID="$(tr -d '[:space:]' < "$TUNNEL_PID_FILE" 2>/dev/null || true)"
  TURL="$(tr -d '[:space:]' < "$TUNNEL_URL_FILE" 2>/dev/null || true)"
  if [ -n "$TPID" ] && kill -0 "$TPID" 2>/dev/null && [ -n "$TURL" ]; then
    echo "Active Quick Tunnel (PID $TPID): $TURL"
    T_CODE="$(curl -4 -sS -o /dev/null -w '%{http_code}' "${TURL}/api/v1/health" || true)"
    echo "Tunnel /api/v1/health HTTP Status: ${T_CODE:-unreachable}"
  fi
fi

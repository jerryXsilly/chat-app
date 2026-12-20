#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=./tools.sh
source "$SCRIPT_DIR/tools.sh"

echo "=== Vela Environment Setup Check ==="
command -v node >/dev/null 2>&1 || { echo "ERROR: Node.js 22+ not found on PATH." >&2; exit 1; }
command -v npm >/dev/null 2>&1 || { echo "ERROR: npm not found on PATH." >&2; exit 1; }
echo "Node:    $(node --version)"
echo "npm:     $(npm --version)"
echo "Git:     $(git --version)"
command -v java >/dev/null 2>&1 && java -version 2>&1 | head -n 1 || echo "Java:    NOT FOUND"
command -v flutter >/dev/null 2>&1 && flutter --version | head -n 2 || echo "Flutter: NOT FOUND"
echo "ANDROID_HOME=${ANDROID_HOME:-unset}"

cd "$ROOT_DIR/apps/backend"
if [ ! -x node_modules/.bin/nest ]; then
  echo "Installing backend npm dependencies..."
  if ip link show ipv6leakintrf0 >/dev/null 2>&1; then
    NODE_OPTIONS="--no-network-family-autoselection --dns-result-order=ipv4first ${NODE_OPTIONS:-}" \
      npm ci --no-audit --no-fund
  else
    npm ci --no-audit --no-fund
  fi
fi

echo "Generating Prisma client and building backend..."
npm run prisma:generate
npm run build

if command -v flutter >/dev/null 2>&1; then
  cd "$ROOT_DIR/apps/mobile"
  echo "Installing Flutter packages..."
  flutter pub get
  flutter doctor
else
  echo "Skipping Flutter setup because flutter is not installed yet."
fi

echo "Setup complete."

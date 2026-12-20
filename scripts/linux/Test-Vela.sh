#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=./tools.sh
source "$SCRIPT_DIR/tools.sh"

echo "=== Backend build & tests ==="
cd "$ROOT_DIR/apps/backend"
npm run build
OTP_PROVIDER=off npm test
npm run test:e2e
node test/local.cjs

echo "=== Mobile analyze & tests ==="
cd "$ROOT_DIR/apps/mobile"
flutter pub get
flutter analyze
flutter test

echo "All automated backend and Flutter tests passed."

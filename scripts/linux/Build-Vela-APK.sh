#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=./tools.sh
source "$SCRIPT_DIR/tools.sh"

cd "$ROOT_DIR/apps/mobile"
flutter pub get
flutter build apk --debug
# Release Gradle daemon memory after build so local RAM stays free on 8 GB hosts.
"$ROOT_DIR/apps/mobile/android/gradlew" -p "$ROOT_DIR/apps/mobile/android" --stop >/dev/null 2>&1 || true
APK_PATH="$ROOT_DIR/apps/mobile/build/app/outputs/flutter-apk/app-debug.apk"
ls -lh "$APK_PATH"
sha256sum "$APK_PATH"

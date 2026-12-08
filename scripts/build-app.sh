#!/usr/bin/env bash
# Build earshot.app (Release) from source. Usage: scripts/build-app.sh [--install]
#   --install  copies the app to /Applications (quit earshot first).
# Needs: Xcode 26+, `brew install xcodegen`. Signing: app/Signing.xcconfig (ad-hoc by default).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root/app"
[ -f Signing.xcconfig ] || cp Signing.example.xcconfig Signing.xcconfig
command -v xcodegen >/dev/null || { echo "xcodegen is missing: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet
build="$root/.build/xcode"
xcodebuild -project Earshot.xcodeproj -scheme Earshot -configuration Release -derivedDataPath "$build" build -quiet
app="$build/Build/Products/Release/earshot.app"
codesign --verify --deep --strict "$app"
echo "built: $app"
if [ "${1:-}" = "--install" ]; then
  ditto "$app" /Applications/earshot.app
  echo "installed: /Applications/earshot.app"
fi

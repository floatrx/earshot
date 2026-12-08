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
  # Quit the running copy first (a recording is finished properly by the app itself), then replace and relaunch.
  if pgrep -f "/Applications/earshot.app/Contents/MacOS/earshot" >/dev/null; then
    osascript -e 'tell application id "net.floatrx.earshot" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "/Applications/earshot.app/Contents/MacOS/earshot" >/dev/null || break; sleep 0.5; done
  fi
  ditto "$app" /Applications/earshot.app
  codesign --verify --deep --strict /Applications/earshot.app
  built=$(codesign -dvvv "$app" 2>&1 | sed -n 's/^CDHash=//p')
  installed=$(codesign -dvvv /Applications/earshot.app 2>&1 | sed -n 's/^CDHash=//p')
  [ "$built" = "$installed" ] || { echo "installed app differs from the build ($installed vs $built)" >&2; exit 1; }
  open /Applications/earshot.app
  echo "installed and relaunched: /Applications/earshot.app (CDHash $installed)"
fi

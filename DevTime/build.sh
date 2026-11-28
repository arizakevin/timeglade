#!/bin/zsh
# Builds DevTime.app (ad-hoc signed). Use --install to copy it to /Applications and start it.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/DevTime.app

swift build -c release
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/DevTime "$APP/Contents/MacOS/DevTime"

swift tools/make_icon.swift build/AppIcon.iconset >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>DevTime</string>
  <key>CFBundleDisplayName</key><string>DevTime</string>
  <key>CFBundleIdentifier</key><string>local.devtime.app</string>
  <key>CFBundleExecutable</key><string>DevTime</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Sign with your Apple Development identity when there is one: macOS then keeps the Accessibility permission
# across rebuilds. Falls back to an ad-hoc signature (the permission must then be re-granted after each build).
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')
if [[ -n "$IDENTITY" ]] && codesign --force --deep --sign "$IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with Apple Development identity $IDENTITY"
else
  codesign --force --deep --sign - "$APP"
  SIGNED_ADHOC=1
  echo "Signed ad-hoc"
fi
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  # Remove every older copy first so two instances (and two permission entries) never coexist:
  # the installed app, a build-folder copy and any bare dev binary left running by a test.
  pkill -x DevTime 2>/dev/null || true
  pkill -f "DevTime.app/Contents/MacOS/DevTime" 2>/dev/null || true
  pkill -f ".build/release/DevTime" 2>/dev/null || true
  for _ in {1..30}; do pgrep -x DevTime >/dev/null || break; sleep 0.3; done
  pkill -9 -x DevTime 2>/dev/null || true
  rm -rf /Applications/DevTime.app
  ditto "$APP" /Applications/DevTime.app
  # Drop the build copy so Spotlight, Launch Services and Login Items only see the installed one.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true
  rm -rf "$APP"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/DevTime.app >/dev/null 2>&1 || true
  open /Applications/DevTime.app
  sleep 2
  echo "Installed /Applications/DevTime.app; running: $(pgrep -x DevTime | tr '\n' ' ')"
  [[ "$(pgrep -x DevTime | wc -l | tr -d ' ')" == "1" ]] || echo "WARNING: expected exactly one DevTime process"
  if [[ "${SIGNED_ADHOC:-0}" == "1" ]]; then
    echo "NOTE: signed ad-hoc, so macOS may ask for permissions again. In System Settings, remove any duplicate DevTime entries."
  fi
fi

#!/bin/zsh
# Builds Pairclock.app. Use --install to copy it to /Applications and start it.
# Use --release to build for Apple silicon and Intel, sign with Developer ID, notarize, and write
# build/Pairclock.zip and the Homebrew cask build/pairclock.rb. Raise VERSION and BUILD first.
# Add --no-open to install without starting it (agents use this: an app started from an agent's shell can get its
# menu-bar icon blocked by Control Center; open it from Finder instead).
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Pairclock.app
VERSION=1.0.0
BUILD=1
RELEASE=0
[[ "${1:-}" == "--release" ]] && RELEASE=1

if (( RELEASE )); then
  swift build -c release --arch arm64 --arch x86_64
  BINARY="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Pairclock"
else
  swift build -c release
  BINARY=.build/release/Pairclock
fi
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Pairclock"

swift tools/make_icon.swift build/AppIcon.iconset >/dev/null
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# Sparkle (automatic updates) travels inside the app.
mkdir -p "$APP/Contents/Frameworks"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"

# Only release builds look for updates: they carry the address of the feed and the key that updates are checked against.
UPDATE_KEYS=""
if (( RELEASE )); then
  UPDATE_KEYS="<key>SUFeedURL</key><string>https://github.com/arizakevin/pairclock/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>Os2XfgFLhgd/UuCRWvxprsZ1OqIuX/XprCKQKj4lSa4=</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Pairclock</string>
  <key>CFBundleDisplayName</key><string>Pairclock</string>
  <key>CFBundleIdentifier</key><string>com.chelonelabs.pairclock</string>
  <key>CFBundleExecutable</key><string>Pairclock</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>NSHumanReadableCopyright</key><string>Made by Kevin Ariza at Chelone Labs</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  $UPDATE_KEYS
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

if (( RELEASE )); then
  IDENTITY=$(security find-identity -p codesigning -v | awk -F'"' '/Developer ID Application/ {print $2; exit}')
  [[ -n "$IDENTITY" ]] || { echo "No Developer ID Application certificate in the keychain." >&2; exit 1; }
  SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  # Sparkle's own helpers first, then the framework, then the app around them.
  for part in "$SPARKLE"/XPCServices/*.xpc "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework" "$APP"; do
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$IDENTITY" "$part"
  done
  ditto -c -k --keepParent "$APP" build/Pairclock.zip
  xcrun notarytool submit build/Pairclock.zip --keychain-profile chelonelabs-notary --wait
  xcrun stapler staple "$APP"
  # Zip again so the download carries the notarization ticket and opens offline.
  rm build/Pairclock.zip
  ditto -c -k --keepParent "$APP" build/Pairclock.zip
  spctl --assess --type execute --verbose=2 "$APP"
  # The update feed, signed with the Chelone Labs key in the login keychain. It goes on the GitHub release, next to the zip.
  SIGNATURE=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account chelonelabs build/Pairclock.zip)
  cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Pairclock</title>
    <item>
      <title>Pairclock $VERSION</title>
      <pubDate>$(LC_ALL=en_US.UTF-8 date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/arizakevin/pairclock/releases/tag/v$VERSION</sparkle:fullReleaseNotesLink>
      <enclosure url="https://github.com/arizakevin/pairclock/releases/download/v$VERSION/Pairclock.zip" type="application/octet-stream" $SIGNATURE/>
    </item>
  </channel>
</rss>
XML
  # Homebrew cask for the shared tap, arizakevin/homebrew-tap (Casks/pairclock.rb).
  cat > build/pairclock.rb <<RUBY
cask "pairclock" do
  version "$VERSION"
  sha256 "$(shasum -a 256 build/Pairclock.zip | cut -d' ' -f1)"

  url "https://github.com/arizakevin/pairclock/releases/download/v#{version}/Pairclock.zip"
  name "Pairclock"
  desc "Automatic time tracker for projects, apps and websites"
  homepage "https://www.chelonelabs.xyz/tools/pairclock"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Pairclock.app"

  uninstall quit: "com.chelonelabs.pairclock"

  zap trash: [
    "~/Library/Application Support/Pairclock",
    "~/Library/Preferences/com.chelonelabs.pairclock.plist",
  ]
end
RUBY
  rm -rf "$APP"
  echo "Release $VERSION ($BUILD): build/Pairclock.zip, build/appcast.xml and build/pairclock.rb"
  exit 0
fi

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

INSTALL=0; OPEN=1
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --no-open) OPEN=0 ;;
  esac
done

if [[ "$INSTALL" == "1" ]]; then
  # Remove every older copy first so two instances (and two permission entries) never coexist:
  # the installed app, a build-folder copy and any bare dev binary left running by a test.
  pkill -x Pairclock 2>/dev/null || true
  pkill -f "Pairclock.app/Contents/MacOS/Pairclock" 2>/dev/null || true
  pkill -f ".build/release/Pairclock" 2>/dev/null || true
  for _ in {1..30}; do pgrep -x Pairclock >/dev/null || break; sleep 0.3; done
  pkill -9 -x Pairclock 2>/dev/null || true
  rm -rf /Applications/Pairclock.app
  ditto "$APP" /Applications/Pairclock.app
  # Drop the build copy so Spotlight, Launch Services and Login Items only see the installed one.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true
  rm -rf "$APP"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Pairclock.app >/dev/null 2>&1 || true
  if [[ "$OPEN" == "1" ]]; then
    open /Applications/Pairclock.app
    sleep 2
    echo "Installed /Applications/Pairclock.app; running: $(pgrep -x Pairclock | tr '\n' ' ')"
    [[ "$(pgrep -x Pairclock | wc -l | tr -d ' ')" == "1" ]] || echo "WARNING: expected exactly one Pairclock process"
  else
    echo "Installed /Applications/Pairclock.app (not started; open it from Finder)"
  fi
  if [[ "${SIGNED_ADHOC:-0}" == "1" ]]; then
    echo "NOTE: signed ad-hoc, so macOS may ask for permissions again. In System Settings, remove any duplicate Pairclock entries."
  fi
fi

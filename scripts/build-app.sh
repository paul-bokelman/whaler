#!/usr/bin/env bash
# Builds Whaler.app into ./build. Usage: scripts/build-app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
APP="build/Whaler.app"

swift build -c release --arch arm64 --arch x86_64 2>/dev/null \
  || swift build -c release
BIN="$(swift build -c release --show-bin-path)/Whaler"
[ -x "$BIN" ] || BIN=".build/apple/Products/Release/Whaler"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Whaler"

# Icon, rendered from the same whale path the app draws with.
ICONSET="build/Whaler.iconset"
rm -rf "$ICONSET"
"$APP/Contents/MacOS/Whaler" --render-icon "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Whaler.icns"
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Whaler</string>
  <key>CFBundleDisplayName</key><string>Whaler</string>
  <key>CFBundleIdentifier</key><string>app.whaler.Whaler</string>
  <key>CFBundleExecutable</key><string>Whaler</string>
  <key>CFBundleIconFile</key><string>Whaler</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" >/dev/null 2>&1
echo "Built $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Whaler 2>/dev/null || true
  rm -rf /Applications/Whaler.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Whaler.app"
  # Relaunch into the menu bar without a window or taking focus.
  open -g -a /Applications/Whaler.app --args --background
fi

#!/bin/sh
# Builds "build/PR Feed.app".
set -eu
cd "$(dirname "$0")"
swift build -c release
bin="$(swift build -c release --show-bin-path)"
app="build/PR Feed.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/PRFeed" "$app/Contents/MacOS/PRFeed"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.pr-feed</string>
  <key>CFBundleName</key><string>PR Feed</string>
  <key>CFBundleExecutable</key><string>PRFeed</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"

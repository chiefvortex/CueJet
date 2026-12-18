#!/bin/bash
# Build a separate test app with a stable bundle ID for foreground comparisons.
# This script never launches a window or changes any system permission.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product cuebench --disable-automatic-resolution
bin="$(swift build -c release --show-bin-path)"
mkdir -p .build dist
stage="$(mktemp -d "$PWD/.build/testapp.XXXXXXXX")"
app="$stage/CueJet Test.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/cuebench" "$app/Contents/MacOS/cuebench"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.cuejet.bench</string>
<key>CFBundleExecutable</key><string>cuebench</string>
<key>CFBundleName</key><string>CueJet Test</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --timestamp=none --options runtime --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "dist/CueJet Test.app" ]]; then
  mv "dist/CueJet Test.app" "$stage/previous.app"
fi
mv "$app" "dist/CueJet Test.app"
echo "Built dist/CueJet Test.app"

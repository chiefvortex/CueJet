#!/bin/bash
# Package a source build. Never touches another installation or grants permissions.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -m)" != "arm64" ]]; then
  printf 'Use an Apple silicon Mac.\n' >&2
  exit 1
fi
swift build -c release --product CueJet --disable-automatic-resolution
products="$(swift build -c release --show-bin-path)"
mkdir -p .build dist
stage="$(mktemp -d "$PWD/.build/package.XXXXXXXX")"
app="$stage/CueJet.app"
icons="$stage/CueJet.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp Resources/Info.plist "$app/Contents/"
cp Resources/ResolveMarker.py "$app/Contents/Resources/"
cp "$products/CueJet" "$app/Contents/MacOS/"
cp LICENSE "$app/Contents/Resources/CueJet-LICENSE"
cp .build/checkouts/FluidAudio/LICENSE "$app/Contents/Resources/FluidAudio-LICENSE"
cp -R .build/checkouts/FluidAudio/ThirdPartyLicenses "$app/Contents/Resources/"
if [[ -f NOTICE.md ]]; then cp NOTICE.md "$app/Contents/Resources/"; fi
"$products/CueJet" --icon "$stage/source.png"
for n in 16 32 128 256 512; do
  sips -z "$n" "$n" "$stage/source.png" --out "$icons/icon_${n}x${n}.png" >/dev/null
  sips -z "$((n*2))" "$((n*2))" "$stage/source.png" --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/CueJet.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --timestamp=none --options runtime --sign "${CUEJET_SIGN_IDENTITY:--}" \
  --entitlements Resources/CueJet.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
"$app/Contents/MacOS/CueJet" --check
if [[ -e dist/CueJet.app ]]; then
  mv dist/CueJet.app "$stage/previous.app"
fi
mv "$app" dist/CueJet.app
printf 'Built %s/dist/CueJet.app\n' "$PWD"
if [[ "${1:-}" == "--with-marker-lab" ]]; then
  lab="$stage/CueJet Marker Lab.app"
  ditto dist/CueJet.app "$lab"
  info="$lab/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string dev.cuejet.markerlab "$info"
  plutil -replace CFBundleName -string "CueJet Marker Lab" "$info"
  plutil -replace CFBundleDisplayName -string "CueJet Marker Lab" "$info"
  plutil -remove NSScreenCaptureUsageDescription "$info"
  plutil -lint "$info"
  codesign --force --timestamp=none --options runtime --sign "${CUEJET_SIGN_IDENTITY:--}" \
    --entitlements Resources/CueJet.entitlements "$lab"
  codesign --verify --strict --verbose=2 "$lab"
  "$lab/Contents/MacOS/CueJet" --check | grep -Fx 'Marker lab only'
  if [[ -e "dist/CueJet Marker Lab.app" ]]; then
    mv "dist/CueJet Marker Lab.app" "$stage/old-marker.app"
  fi
  mv "$lab" "dist/CueJet Marker Lab.app"
  printf 'Built %s/dist/CueJet Marker Lab.app\n' "$PWD"
fi

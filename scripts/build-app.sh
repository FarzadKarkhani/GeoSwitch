#!/bin/bash
# Builds GeoSwitch.app for Apple silicon (arm64), with the helper and CLI inside, ad-hoc signed.
#
#   scripts/build-app.sh [version]        output: dist/GeoSwitch.app  (+ dist/bin/ with the helper and CLI)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-${GEOSWITCH_VERSION:-0.0.0-dev}}"
BUILD="${GITHUB_RUN_NUMBER:-1}"
DIST="dist"
APP="$DIST/GeoSwitch.app"
PRODUCTS=(GeoSwitchApp GeoSwitchHelper geoswitchctl)

rm -rf "$DIST"
mkdir -p "$DIST/bin"

echo "==> swift build (arm64)"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"
for p in "${PRODUCTS[@]}"; do
  cp "$BIN/$p" "$DIST/bin/$p"
  echo "    $p: $(lipo -archs "$DIST/bin/$p")"
done

echo "==> assembling $APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/helper" "$APP/Contents/Resources/scripts"
cp "$DIST/bin/GeoSwitchApp" "$APP/Contents/MacOS/GeoSwitch"
cp "$DIST/bin/GeoSwitchHelper" "$APP/Contents/Resources/helper/GeoSwitchHelper"
cp "$DIST/bin/geoswitchctl" "$APP/Contents/Resources/helper/geoswitchctl"
cp scripts/install-helper.sh scripts/geoswitch-recovery.sh "$APP/Contents/Resources/scripts/"
chmod 755 "$APP/Contents/Resources/scripts/"*.sh
sed -e "s/@VERSION@/${VERSION}/g" -e "s/@BUILD@/${BUILD}/g" Resources/Info.plist.in > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "==> app icon"
if swift scripts/make-icon.swift "$DIST/AppIcon.iconset" && iconutil -c icns "$DIST/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"; then
  echo "    icon created"
else
  echo "    icon generation failed; continuing without an icon"
fi
rm -rf "$DIST/AppIcon.iconset"

echo "==> ad-hoc signing"
codesign --force --sign - --identifier com.geoswitch.helper "$DIST/bin/GeoSwitchHelper"
codesign --force --sign - "$DIST/bin/geoswitchctl"
codesign --force --sign - --identifier com.geoswitch.helper "$APP/Contents/Resources/helper/GeoSwitchHelper"
codesign --force --sign - "$APP/Contents/Resources/helper/geoswitchctl"
codesign --force --sign - --identifier com.geoswitch.app "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP ($VERSION)"

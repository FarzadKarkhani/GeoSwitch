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
ICONSET="$DIST/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in 16:icon_16x16 32:icon_16x16@2x 32:icon_32x32 64:icon_32x32@2x 128:icon_128x128 256:icon_128x128@2x \
            256:icon_256x256 512:icon_256x256@2x 512:icon_512x512 1024:icon_512x512@2x; do
  px="${spec%%:*}"; name="${spec##*:}"
  sips -z "$px" "$px" Resources/AppIcon.png --out "$ICONSET/$name.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> ad-hoc signing"
codesign --force --sign - --identifier com.geoswitch.helper "$DIST/bin/GeoSwitchHelper"
codesign --force --sign - "$DIST/bin/geoswitchctl"
codesign --force --sign - --identifier com.geoswitch.helper "$APP/Contents/Resources/helper/GeoSwitchHelper"
codesign --force --sign - "$APP/Contents/Resources/helper/geoswitchctl"
codesign --force --sign - --identifier com.geoswitch.app "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "Built $APP ($VERSION)"

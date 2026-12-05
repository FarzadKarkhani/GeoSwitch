#!/bin/bash
# Builds the universal (arm64 + x86_64) GeoSwitch.app, with the helper and CLI inside, ad-hoc signed.
#
#   scripts/build-app.sh [version]        output: dist/GeoSwitch.app  (+ dist/bin/ with the universal helper and CLI)
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-${GEOSWITCH_VERSION:-0.0.0-dev}}"
BUILD="${GITHUB_RUN_NUMBER:-1}"
DIST="dist"
APP="$DIST/GeoSwitch.app"
PRODUCTS=(GeoSwitchApp GeoSwitchHelper geoswitchctl)
ARCHS=(arm64 x86_64)

rm -rf "$DIST"
mkdir -p "$DIST/bin" "$DIST/slices"

for arch in "${ARCHS[@]}"; do
  echo "==> swift build ($arch)"
  swift build -c release --arch "$arch"
  BIN="$(swift build -c release --arch "$arch" --show-bin-path)"
  mkdir -p "$DIST/slices/$arch"
  for p in "${PRODUCTS[@]}"; do cp "$BIN/$p" "$DIST/slices/$arch/$p"; done
done

echo "==> lipo"
for p in "${PRODUCTS[@]}"; do
  lipo -create "$DIST/slices/arm64/$p" "$DIST/slices/x86_64/$p" -output "$DIST/bin/$p"
  echo "    $p: $(lipo -archs "$DIST/bin/$p")"
done
rm -rf "$DIST/slices"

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

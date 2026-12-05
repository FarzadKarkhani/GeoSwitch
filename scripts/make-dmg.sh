#!/bin/bash
# Packages dist/GeoSwitch.app into dist/GeoSwitch-<version>.dmg (with an Applications shortcut) and writes a SHA-256 file.
#
#   scripts/make-dmg.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?version required}"
DIST="dist"
DMG="GeoSwitch-${VERSION}.dmg"
[ -d "$DIST/GeoSwitch.app" ] || { echo "run scripts/build-app.sh first" >&2; exit 1; }

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$DIST/GeoSwitch.app" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cp scripts/geoswitch-recovery.sh "$STAGING/geoswitch-recovery.sh"

rm -f "$DIST/$DMG"
hdiutil create -volname "GeoSwitch" -srcfolder "$STAGING" -ov -format UDZO -fs HFS+ "$DIST/$DMG"
(cd "$DIST" && shasum -a 256 "$DMG" > "$DMG.sha256")
cp scripts/geoswitch-recovery.sh "$DIST/geoswitch-recovery.sh"
echo "Created $DIST/$DMG"
cat "$DIST/$DMG.sha256"

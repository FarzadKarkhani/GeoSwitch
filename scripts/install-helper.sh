#!/bin/bash
# Installs the GeoSwitch helper as a root LaunchDaemon.
#
# Run as root (the app does this through the standard macOS administrator prompt):
#   sudo ./install-helper.sh --uid <your uid> --helper <path to helper binary> --recovery <path to recovery script>
#
# Everything that ends up running as root lives in root-owned, non-user-writable locations:
#   /Library/PrivilegedHelperTools/com.geoswitch.helper   the helper binary   (root:wheel 755)
#   /Library/LaunchDaemons/com.geoswitch.helper.plist     the daemon plist    (root:wheel 644)
#   /Library/Application Support/GeoSwitch/               state and scripts   (root:wheel 755)
set -euo pipefail

LABEL="com.geoswitch.helper"
PRIV_DIR="/Library/PrivilegedHelperTools"
SUPPORT_DIR="/Library/Application Support/GeoSwitch"
HELPER_DST="$PRIV_DIR/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
SOCKET="/var/run/$LABEL.sock"

die() { echo "install-helper: $*" >&2; exit 1; }

OWNER_UID=""; HELPER_SRC=""; RECOVERY_SRC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --uid) OWNER_UID="${2:-}"; shift 2 ;;
    --helper) HELPER_SRC="${2:-}"; shift 2 ;;
    --recovery) RECOVERY_SRC="${2:-}"; shift 2 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[ "$(id -u)" -eq 0 ] || die "must run as root"
[[ "$OWNER_UID" =~ ^[0-9]+$ ]] || die "--uid must be a number"
[ "$OWNER_UID" -ne 0 ] || die "--uid must be the uid of the person who uses the app, not root"
[ -f "$HELPER_SRC" ] || die "helper binary not found: $HELPER_SRC"
[ -f "$RECOVERY_SRC" ] || die "recovery script not found: $RECOVERY_SRC"
/usr/bin/lipo -archs "$HELPER_SRC" >/dev/null 2>&1 || die "$HELPER_SRC is not a Mach-O binary"

echo "Installing GeoSwitch helper for uid $OWNER_UID"

/usr/bin/install -d -o root -g wheel -m 755 "$PRIV_DIR"
/usr/bin/install -d -o root -g wheel -m 755 "$SUPPORT_DIR"

# Stop a previous version first (ignore "not loaded").
/bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true

# Copy to a temporary name, strip quarantine, ad-hoc sign, then rename into place.
TMP_BIN="$HELPER_DST.new"
rm -f "$TMP_BIN"
/usr/bin/install -o root -g wheel -m 755 "$HELPER_SRC" "$TMP_BIN"
/usr/bin/xattr -c "$TMP_BIN" 2>/dev/null || true
/usr/bin/codesign --force --sign - --identifier "$LABEL" "$TMP_BIN" >/dev/null 2>&1 || die "codesign failed"
/bin/mv -f "$TMP_BIN" "$HELPER_DST"

/usr/bin/install -o root -g wheel -m 755 "$RECOVERY_SRC" "$SUPPORT_DIR/geoswitch-recovery.sh"

TMP_PLIST="$PLIST.new"
cat > "$TMP_PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$HELPER_DST</string>
    <string>daemon</string>
    <string>--owner-uid</string>
    <string>$OWNER_UID</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ThrottleInterval</key>
  <integer>10</integer>
  <key>StandardOutPath</key>
  <string>/var/log/geoswitch-helper.log</string>
  <key>StandardErrorPath</key>
  <string>/var/log/geoswitch-helper.log</string>
</dict>
</plist>
PLIST_EOF
/usr/bin/plutil -lint "$TMP_PLIST" >/dev/null || die "generated plist is invalid"
/usr/sbin/chown root:wheel "$TMP_PLIST"
/bin/chmod 644 "$TMP_PLIST"
/bin/mv -f "$TMP_PLIST" "$PLIST"

/bin/launchctl bootstrap system "$PLIST"
/bin/launchctl kickstart -k "system/$LABEL" >/dev/null 2>&1 || true

# Wait for the control socket.
for _ in $(seq 1 50); do
  if [ -S "$SOCKET" ]; then echo "Helper is running."; exit 0; fi
  sleep 0.2
done
echo "Helper was installed but its socket did not appear; see /var/log/geoswitch-helper.log" >&2
exit 1

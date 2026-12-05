#!/bin/bash
# GeoSwitch emergency recovery. Works without the app and without the helper.
#
#   sudo bash geoswitch-recovery.sh              remove every block and stop/disable the helper
#   sudo bash geoswitch-recovery.sh --uninstall  the same, then delete GeoSwitch's root-owned files
#
# What it does:
#   1. stops the helper and removes its LaunchDaemon so nothing re-applies a block (also after a reboot)
#   2. removes the marked GeoSwitch section from /etc/hosts (every other line is kept)
#   3. flushes the pf anchor com.apple/geoswitch and releases GeoSwitch's pf reference token
#   4. clears GeoSwitch's saved state so a later reinstall starts clean
# /etc/hosts.geoswitch.bak (the backup taken before the first change) is left in place.

LABEL="com.geoswitch.helper"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
HELPER="/Library/PrivilegedHelperTools/$LABEL"
SUPPORT="/Library/Application Support/GeoSwitch"
SOCKET="/var/run/$LABEL.sock"
HOSTS="/etc/hosts"
BEGIN='# BEGIN GeoSwitch (managed block, do not edit)'
END='# END GeoSwitch'
ANCHOR="com.apple/geoswitch"

main() {
  local uninstall=0
  for a in "$@"; do
    case "$a" in
      --uninstall) uninstall=1 ;;
      -h|--help) sed -n '2,15p' "$0"; return 0 ;;
      *) echo "unknown argument: $a" >&2; return 2 ;;
    esac
  done
  if [ "$(id -u)" -ne 0 ]; then echo "Run this with sudo: sudo bash $0 $*" >&2; return 1; fi
  local rc=0

  echo "1/4 Stopping the helper"
  /bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
  /bin/launchctl remove "$LABEL" >/dev/null 2>&1 || true
  rm -f "$PLIST" "$SOCKET"

  echo "2/4 Cleaning $HOSTS"
  if [ -f "$HOSTS" ] && grep -qF "$BEGIN" "$HOSTS"; then
    local real tmp
    real="$(cd "$(dirname "$HOSTS")" && pwd -P)/$(basename "$HOSTS")"
    tmp="$(dirname "$real")/.hosts.geoswitch-recovery.$$"
    # Drop BEGIN..END. For a damaged (unterminated) section only generated "0.0.0.0 x" / ":: x" lines are dropped.
    if /usr/bin/awk -v b="$BEGIN" -v e="$END" '
        $0 == b { skip = 1; next }
        skip && $0 == e { skip = 0; next }
        skip && ($0 ~ /^0\.0\.0\.0 / || $0 ~ /^:: /) { next }
        { skip = 0; print }
      ' "$real" > "$tmp"; then
      /bin/chmod 644 "$tmp"; /usr/sbin/chown root:wheel "$tmp"
      /bin/mv -f "$tmp" "$real" && echo "    removed the GeoSwitch section" || { echo "    could not replace $HOSTS" >&2; rm -f "$tmp"; rc=1; }
    else
      rm -f "$tmp"; echo "    could not rewrite $HOSTS" >&2; rc=1
    fi
  else
    echo "    no GeoSwitch section found"
  fi
  /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
  /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true

  echo "3/4 Releasing the firewall rules"
  local token=""
  if [ -f "$SUPPORT/state.json" ]; then
    token="$(sed -n 's/.*"pfToken"[[:space:]]*:[[:space:]]*"\([0-9]*\)".*/\1/p' "$SUPPORT/state.json" | head -n1)"
  fi
  /sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 && echo "    flushed anchor $ANCHOR" || echo "    anchor $ANCHOR was already empty"
  if [ -n "$token" ]; then
    /sbin/pfctl -X "$token" >/dev/null 2>&1 && echo "    released pf token" || echo "    pf token was no longer valid"
  fi

  echo "4/4 Clearing saved state"
  rm -f "$SUPPORT/state.json" "$SUPPORT/events.json" "$SUPPORT/pf-rules.conf"

  if [ "$uninstall" -eq 1 ]; then
    echo "Uninstalling GeoSwitch's root-owned files"
    rm -f "$HELPER"
    rm -rf "$SUPPORT"
    rm -f /var/log/geoswitch-helper.log
  fi

  if [ "$rc" -eq 0 ]; then
    echo "Done. All GeoSwitch blocks are removed."
    [ "$uninstall" -eq 1 ] || echo "The helper is stopped and disabled. Open GeoSwitch and choose 'Install helper' to turn protection back on."
  else
    echo "Finished with errors (see above)." >&2
  fi
  return $rc
}

main "$@"
exit $?

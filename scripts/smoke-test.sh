#!/bin/bash
# End-to-end smoke test of the privileged helper on a macOS machine with passwordless sudo (a CI runner).
#
#   scripts/smoke-test.sh <path to helper binary> <path to geoswitchctl>
#
# It installs the LaunchDaemon, blocks a test domain, checks /etc/hosts and pf, exercises access control and
# input validation, simulates a reboot and tampering, unblocks, and finally uninstalls with the recovery script.
# Blocking is forced deterministically: "allow only North Korea" with fail-closed on blocks from any other country.
set -uo pipefail

HELPER="${1:?path to helper binary}"
CTL_SRC="${2:?path to geoswitchctl}"
HERE="$(cd "$(dirname "$0")" && pwd)"
RECOVERY="$HERE/geoswitch-recovery.sh"
INSTALL="$HERE/install-helper.sh"
DOMAIN="example.com"
ANCHOR="com.apple/geoswitch"
LABEL="com.geoswitch.helper"

WORK="$(mktemp -d)"
# World-readable copy of the CLI in /tmp so that another user can execute it for the access-control test.
PUB="/tmp/geoswitch-smoke-$$"
mkdir -p "$PUB"; chmod 755 "$PUB"
CTL="$PUB/geoswitchctl"
cp "$CTL_SRC" "$CTL"; chmod 755 "$CTL"
cp /etc/hosts "$WORK/hosts.orig"
FAILURES=0

pass() { echo "  ok   - $*"; }
fail() { echo "  FAIL - $*"; FAILURES=$((FAILURES + 1)); }
step() { echo; echo "== $*"; }

check() { # check "description" command...
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
check_not() {
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then fail "$d"; else pass "$d"; fi
}
wait_for() { # wait_for seconds "description" command...
  local t="$1" d="$2"; shift 2
  local i
  for ((i = 0; i < t; i++)); do
    if "$@" >/dev/null 2>&1; then pass "$d (after ${i}s)"; return 0; fi
    sleep 1
  done
  fail "$d (timed out after ${t}s)"
  return 1
}

field() { "$CTL" status --json 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin)['$1'])" 2>/dev/null; }
is_blocking() { [ "$(field isBlocking)" = "True" ]; }
not_blocking() { [ "$(field isBlocking)" = "False" ]; }
firewall_has_addresses() { [ "$(field firewallActive)" = "True" ] && [ "$(field blockedAddressCount)" -gt 0 ]; }
hosts_has_block() { grep -qF "# BEGIN GeoSwitch" /etc/hosts; }
hosts_pristine() { cmp -s "$WORK/hosts.orig" /etc/hosts; }
anchor_rules() { sudo /sbin/pfctl -a "$ANCHOR" -sr 2>/dev/null; }
anchor_empty() { ! anchor_rules | grep -q block; }
anchor_blocks() { anchor_rules | grep -q "block return out quick inet from any to <geoswitch_v4>"; }
daemon_gone() { ! sudo launchctl print "system/$LABEL" >/dev/null 2>&1; }

cleanup() {
  echo
  echo "== cleanup"
  sudo bash "$RECOVERY" --uninstall >/dev/null 2>&1 || true
  if [ "$FAILURES" -ne 0 ]; then
    echo "---- /var/log/geoswitch-helper.log (may be gone after uninstall) ----"
    sudo cat /var/log/geoswitch-helper.log 2>/dev/null | tail -n 80 || true
  fi
  rm -rf "$WORK" "$PUB"
}
trap cleanup EXIT

step "install helper (one root-owned install, like the app's admin prompt)"
sudo bash "$INSTALL" --uid "$(id -u)" --helper "$HELPER" --recovery "$RECOVERY" || { fail "install-helper.sh"; exit 1; }
wait_for 30 "helper answers ping" "$CTL" ping || { sudo cat /var/log/geoswitch-helper.log 2>/dev/null | tail -n 50; exit 1; }
echo "$("$CTL" ping)"

step "installed files are root-owned and locked down"
check "binary is root:wheel and not group/other writable" bash -c "[ \"\$(stat -f '%Su:%Sg %Lp' /Library/PrivilegedHelperTools/$LABEL)\" = 'root:wheel 755' ]"
check "plist is root:wheel 644" bash -c "[ \"\$(stat -f '%Su:%Sg %Lp' /Library/LaunchDaemons/$LABEL.plist)\" = 'root:wheel 644' ]"
check "support dir is root:wheel 755" bash -c "[ \"\$(stat -f '%Su:%Sg %Lp' '/Library/Application Support/GeoSwitch')\" = 'root:wheel 755' ]"
check "socket is 0600 and owned by the installing user" bash -c "[ \"\$(stat -f '%u %Lp' /var/run/$LABEL.sock)\" = \"\$(id -u) 600\" ]"

step "access control"
if id nobody >/dev/null 2>&1; then
  OUT="$(sudo -u nobody "$CTL" ping 2>&1)"; RC=$?
  if [ $RC -ne 0 ] && echo "$OUT" | grep -qiE "permission denied|closed the connection"; then
    pass "another user (nobody) is refused by the helper: $OUT"
  else
    fail "another user (nobody) was not refused cleanly (rc=$RC): $OUT"
  fi
else
  fail "user 'nobody' not found, cannot test access control"
fi
check "the installing user can talk to the helper" "$CTL" ping
check "root can talk to the helper (recovery tooling)" sudo "$CTL" ping

step "input validation inside the helper"
check_not "rejects a detector domain (ipinfo.io)" "$CTL" set-config --domains ipinfo.io
check_not "rejects an injected newline/space domain" "$CTL" set-config --domains "evil.com 0.0.0.0 bank.com"
check_not "rejects a shell-metacharacter domain" "$CTL" set-config --domains 'a.com;touch$IFS/tmp/pwned'
check_not "rejects an unknown country code" "$CTL" set-config --countries ZZ
check_not "rejects interval below 5" "$CTL" set-config --interval 4
check_not "rejects interval above 300" "$CTL" set-config --interval 301
check "nothing was written to hosts by rejected requests" hosts_pristine

step "existing connections are cut when the block starts"
# Hold a TCP connection open with a half-sent HTTP request; finish it only after the block is active.
rm -f "$WORK/go" "$WORK/inflight.res"
cat > "$WORK/inflight.py" <<'PY'
import os, socket, sys, time
host, go, res = sys.argv[1:4]
def say(text):
    with open(res, "w") as f:
        f.write(text)
try:
    s = socket.create_connection((host, 80), timeout=10)
    s.sendall(("GET / HTTP/1.1\r\nHost: %s\r\n" % host).encode())
except Exception as e:
    say("connect-failed: %s" % e); sys.exit(0)
say("open")
while not os.path.exists(go):
    time.sleep(0.3)
try:
    s.sendall(b"Connection: close\r\n\r\n")
    s.settimeout(10)
    data = s.recv(100)
    say("answered" if data.startswith(b"HTTP/") else "no-answer")
except Exception:
    say("no-answer")
PY
python3 "$WORK/inflight.py" "$DOMAIN" "$WORK/go" "$WORK/inflight.res" &
INFLIGHT_PID=$!
wait_for 10 "test connection to $DOMAIN:80 is established" grep -qx open "$WORK/inflight.res"

step "block $DOMAIN (allow-only KP + fail-closed => blocked from any other country)"
"$CTL" set-config --protection on --mode allow-only --countries KP --domains "$DOMAIN" --firewall on --fail-closed on --interval 5 >/dev/null \
  || fail "set-config"
wait_for 90 "helper reports blocking" is_blocking
wait_for 60 "firewall layer active with resolved addresses" firewall_has_addresses
check "hosts has the managed section" hosts_has_block
check "hosts blocks $DOMAIN (IPv4)" grep -qx "0.0.0.0 $DOMAIN" /etc/hosts
check "hosts blocks www.$DOMAIN (IPv4)" grep -qx "0.0.0.0 www.$DOMAIN" /etc/hosts
check "hosts blocks $DOMAIN (IPv6)" grep -qx ":: $DOMAIN" /etc/hosts
check "hosts blocks www.$DOMAIN (IPv6)" grep -qx ":: www.$DOMAIN" /etc/hosts
check "original hosts file was backed up unchanged" cmp -s "$WORK/hosts.orig" /etc/hosts.geoswitch.bak
check "pf anchor $ANCHOR holds the block rule" anchor_blocks
check "pf is enabled" bash -c "sudo /sbin/pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'"
check "pf table has addresses" bash -c "[ \$(sudo /sbin/pfctl -a $ANCHOR -t geoswitch_v4 -T show 2>/dev/null | grep -c .) -gt 0 ]"
check "system resolver now answers 0.0.0.0" bash -c "dscacheutil -q host -a name $DOMAIN | grep -q '0.0.0.0'"
check_not "connection to $DOMAIN fails" curl -sS --max-time 8 -o /dev/null "https://$DOMAIN/"
PF_IP="$(sudo /sbin/pfctl -a $ANCHOR -t geoswitch_v4 -T show 2>/dev/null | head -n1 | tr -d ' ')"
if [ -n "$PF_IP" ]; then
  check_not "firewall layer alone blocks $PF_IP (hosts bypassed with --resolve)" curl -sS --max-time 8 --resolve "$DOMAIN:443:$PF_IP" -o /dev/null "https://$DOMAIN/"
else
  fail "no IPv4 address in the pf table"
fi
touch "$WORK/go"
wait "$INFLIGHT_PID" 2>/dev/null
INFLIGHT="$(cat "$WORK/inflight.res" 2>/dev/null || echo missing)"
if [ "$INFLIGHT" = "no-answer" ]; then pass "established connection to $DOMAIN was cut by the block"; else fail "established connection was not cut ($INFLIGHT)"; fi
check "activity log recorded the block" bash -c "'$CTL' events | grep -q blocked"
check "main pf ruleset was not modified (only our anchor has block rules)" bash -c "! sudo /sbin/pfctl -sr 2>/dev/null | grep -q geoswitch_v4"

step "blocks survive a helper restart (reboot simulation: pf anchors are lost at boot)"
sudo /sbin/pfctl -a "$ANCHOR" -F all >/dev/null 2>&1
check "anchor is empty after the simulated reboot" anchor_empty
sudo launchctl kickstart -k "system/$LABEL" >/dev/null 2>&1
wait_for 30 "helper answers ping again" "$CTL" ping
wait_for 45 "pf rules are restored" anchor_blocks
check "hosts block still present" hosts_has_block

step "tampering is repaired"
sudo cp "$WORK/hosts.orig" /etc/hosts
wait_for 60 "hosts block is re-applied" hosts_has_block

step "automatic unblock when the country is allowed (block-in KP + fail-open)"
"$CTL" set-config --mode block-in --countries KP --fail-closed off >/dev/null || fail "set-config"
wait_for 90 "helper stops blocking" not_blocking
wait_for 20 "hosts file is byte-identical to the original" hosts_pristine
wait_for 20 "pf anchor is empty" anchor_empty
"$CTL" status || true

step "unblock everything"
"$CTL" set-config --protection on --mode allow-only --countries KP --fail-closed on >/dev/null || fail "set-config"
wait_for 90 "blocked again" is_blocking
"$CTL" unblock-all >/dev/null || fail "unblock-all"
check "not blocking" not_blocking
check "hosts file is byte-identical to the original" hosts_pristine
check "pf anchor is empty" anchor_empty
sleep 12
check "stays unblocked (protection is off)" not_blocking
check "hosts still pristine after a full check cycle" hosts_pristine

step "block everything (the only thing that stops proxies and VPNs: they never show this Mac a domain name)"
# Kept short on purpose: on a CI runner this also cuts the runner's own link to GitHub until we unblock.
python3 -m http.server 8765 --bind 127.0.0.1 --directory "$WORK" >/dev/null 2>&1 &
LOCAL_PID=$!
sleep 1
check "local web server answers before the block" curl -sS --max-time 5 -o /dev/null http://127.0.0.1:8765/
detector_ok() { "$CTL" status --json 2>/dev/null | python3 -c "import sys,json; o=json.load(sys.stdin)['observations']; sys.exit(0 if any(x.get('ip') and x.get('country') for x in o) else 1)"; }
"$CTL" set-config --protection on --mode allow-only --countries KP --fail-closed on --scope everything --domains "" --interval 5 >/dev/null \
  || fail "set-config (scope everything)"
wait_for 45 "helper blocks everything without any domain on the list" is_blocking
check "pf anchor refuses all outbound traffic" bash -c "sudo /sbin/pfctl -a $ANCHOR -sr 2>/dev/null | grep -q 'block return out quick all'"
check "pf anchor still passes loopback" bash -c "sudo /sbin/pfctl -a $ANCHOR -sr 2>/dev/null | grep -q 'pass out quick on lo0'"
check "hosts file untouched (no domains were listed)" hosts_pristine
check_not "the internet is cut: https://www.apple.com" curl -sS --max-time 6 -o /dev/null https://www.apple.com/
check "loopback still works while blocked" curl -sS --max-time 5 -o /dev/null http://127.0.0.1:8765/
if ! curl -sS --max-time 5 -o /dev/null http://127.0.0.1:8765/ 2>/dev/null; then
  echo "  (diagnostics: loopback failed)"
  curl -sv --max-time 4 -o /dev/null http://127.0.0.1:8765/ 2>&1 | head -12 | sed 's/^/    curl: /'
  sudo /sbin/pfctl -a "$ANCHOR" -sr -vv 2>&1 | head -30 | sed 's/^/    anchor: /'
  sudo /sbin/pfctl -sr 2>&1 | head -20 | sed 's/^/    main: /'
  sudo /sbin/pfctl -si 2>&1 | head -8 | sed 's/^/    info: /'
  env | grep -i proxy | sed 's/^/    env: /'
fi
"$CTL" check >/dev/null 2>&1
wait_for 20 "location checks still get through (Cloudflare is allowed)" detector_ok
"$CTL" pause 15 >/dev/null || fail "pause"
wait_for 10 "pause lifts the block so a VPN can reconnect" not_blocking
check "pf anchor is empty during the pause" anchor_empty
check "status reports the pause" bash -c "'$CTL' status | grep -q '^paused:'"
wait_for 40 "blocking resumes when the pause is over" is_blocking
"$CTL" unblock-all >/dev/null || fail "unblock-all"
kill "$LOCAL_PID" 2>/dev/null
check "not blocking" not_blocking
check "pf anchor is empty" anchor_empty
wait_for 30 "the internet works again: https://www.apple.com" curl -sS --max-time 10 -o /dev/null https://www.apple.com/
check_not "rejects a pause that is too long" "$CTL" pause 301
"$CTL" set-config --protection on --scope domains --domains "$DOMAIN" >/dev/null || fail "set-config (scope domains)"

step "helper log (informational)"
sudo tail -n 25 /var/log/geoswitch-helper.log 2>/dev/null || echo "(no log)"
sudo grep -q "registered for sleep/wake notifications" /var/log/geoswitch-helper.log 2>/dev/null \
  && echo "  info - sleep/wake notifications registered" || echo "  info - sleep/wake registration not confirmed in the log (timer fallback is used)"

step "recovery script: --uninstall"
"$CTL" set-config --protection on --mode allow-only --countries KP --fail-closed on >/dev/null || fail "set-config"
wait_for 90 "blocked again" is_blocking
sudo bash "$RECOVERY" --uninstall || fail "recovery script exit status"
check "hosts file is byte-identical to the original" hosts_pristine
check "pf anchor is empty" anchor_empty
check "helper binary removed" bash -c "[ ! -e /Library/PrivilegedHelperTools/$LABEL ]"
check "plist removed" bash -c "[ ! -e /Library/LaunchDaemons/$LABEL.plist ]"
check "support directory removed" bash -c "[ ! -e '/Library/Application Support/GeoSwitch' ]"
check "socket removed" bash -c "[ ! -e /var/run/$LABEL.sock ]"
check "daemon is no longer loaded" daemon_gone
check_not "control socket no longer answers" "$CTL" ping

echo
if [ "$FAILURES" -eq 0 ]; then echo "SMOKE TEST PASSED"; else echo "SMOKE TEST FAILED: $FAILURES check(s)"; exit 1; fi

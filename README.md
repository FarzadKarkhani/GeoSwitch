# GeoSwitch

A native macOS **country-based kill switch** for the domains you choose. GeoSwitch watches the country of your current public IP address (from several independent detectors). When the country is forbidden by your rules, it blocks the domains on your list. When the country is fine again, it unblocks them. It always shows your current IP and country, and it notifies you when the IP, the country or the block state changes.

It is built for personal use: no accounts, no servers, no telemetry. The only network requests it makes are the location checks and the DNS lookups for the domains you listed.

| Not blocking | Blocking |
| :---: | :---: |
| ![Window, not blocking](docs/screenshots/allowed-light.png) | ![Window, blocking](docs/screenshots/blocked-dark.png) |

*The screenshots are rendered by the app's real SwiftUI views on a CI runner, with demo data (see [Screenshots](#screenshots)). Because they are drawn headlessly, window controls such as the switches appear in their inactive grey; in the running app they use the normal active colours. The menu bar item is not part of them.*

## What it does

- **Menu bar:** flag and country code (`🇩🇪 DE`), with a clear blocked state (`🔒 🇷🇺 RU · Blocked`).
- **Window:** current IPv4/IPv6, country, flag, block status and the reason, last check time, **Check now**, country picker, domain list, options and an activity log. Light and dark mode.
- **Two modes:** *block in selected countries*, or *allow only in selected countries*.
- **Detection:** Cloudflare trace over IPv4 and over IPv6, `api.country.is` and `ipinfo.io`, each on a brand-new connection (no connection reuse). **If any detector reports a forbidden country, GeoSwitch blocks.** The detector domains themselves cannot be put on the block list.
- **Two blocking layers:**
  1. a marked section in `/etc/hosts` (IPv4 and IPv6, the domain plus `www.`), and
  2. `pf` firewall rules in the anchor `com.apple/geoswitch` for the IP addresses the domains resolve to. Existing connections to those addresses are cut.
- **Reacts quickly:** network changes (`NWPathMonitor`) and wake from sleep trigger an immediate re-check. With **fail closed** on, it blocks first and verifies afterwards.
- **Persistent:** blocks live in a root helper (a LaunchDaemon). They survive quitting or crashing the app and are restored at boot.
- **Options:** protection on/off, firewall layer on/off, fail closed, notifications, check interval (5-300 s, default 10), launch at login.
- **Warns about system proxies**, which can bypass the block.

## Limits (please read)

GeoSwitch is a best-effort tool, not a guarantee. Be aware of these:

- **Proxy and SOCKS-mode VPNs can bypass the block.** Traffic that goes to a proxy never contains the blocked domain's IP, and the proxy resolves names itself. Use a VPN in **TUN mode** (a virtual network interface) whenever possible. GeoSwitch shows a warning when a system proxy is configured, but it cannot see proxies configured inside individual apps.
- **Browser "Secure DNS" (DNS over HTTPS) and iCloud Private Relay can bypass hosts entries**, because the browser or the relay resolves names without asking macOS. The firewall layer still blocks the addresses it knew about, but those can differ from what a DoH resolver returns. Turn those features off for sites you need blocked.
- **No wildcard subdomains.** A domain entry blocks `example.com` and `www.example.com`. Add other subdomains (`api.example.com`) as separate entries.
- **Shared CDN addresses can cause overblocking.** The firewall layer blocks IP addresses. If a blocked site shares an address with other sites (common with CDNs), those sites are blocked too. Turn the firewall layer off if that hurts; the hosts layer alone is precise.
- **There is a detection delay when a VPN changes its exit country.** Network-interface changes and wake are detected immediately, but a VPN that switches its exit server inside an existing tunnel is only noticed on the next scheduled check (default every 10 s; the detectors then need a second or two).
- **GeoIP data can be wrong.** Detectors sometimes disagree, and databases lag behind reality. GeoSwitch blocks when *any* detector reports a forbidden country, so it errs on the side of blocking.
- **Notifications come from the app.** The helper keeps blocking whether or not the app is open, but notifications are only delivered while GeoSwitch.app is running (it lives in the menu bar; enable *Launch at login*).
- Domains that are already open in an application using cached DNS answers may stay reachable until the connection is cut. GeoSwitch flushes the DNS cache and kills pf states for the addresses it blocks, but it cannot reach inside other processes.

## Install from the DMG

1. Download `GeoSwitch-<version>.dmg` from the [Releases page](https://github.com/FarzadKarkhani/GeoSwitch/releases).
2. *(Optional)* Verify the download: put the `.sha256` file next to the DMG and run
   ```bash
   shasum -a 256 -c GeoSwitch-<version>.dmg.sha256
   ```
3. Open the DMG and drag **GeoSwitch** onto the **Applications** shortcut.
4. Eject the DMG.

### Opening an app that is not notarized (Gatekeeper)

GeoSwitch is signed ad hoc, not notarized by Apple, because it does not use a paid developer account. macOS will refuse the first launch. This is expected:

1. Open **GeoSwitch** from Applications. macOS says it "cannot be opened" or "could not verify" it. Click **Done** (not "Move to Trash").
2. Open **System Settings › Privacy & Security** and scroll down to the **Security** section.
3. You will see *"GeoSwitch" was blocked to protect your Mac*. Click **Open Anyway** and authenticate.
4. Click **Open** in the final dialog. macOS remembers the choice.

On macOS 15 and later the old right-click › Open shortcut no longer bypasses Gatekeeper; use **Open Anyway** as above. Advanced alternative: `xattr -dr com.apple.quarantine /Applications/GeoSwitch.app`.

### Approve the helper (administrator password, once)

The first time you open GeoSwitch, the window shows **Install helper…**. Click it:

1. macOS asks for your **administrator password**. This is the standard system prompt (it may be titled *osascript wants to make changes*, because the install script is run through macOS's own `osascript`); GeoSwitch never sees the password.
2. The installer copies the helper to root-owned locations and starts it as a LaunchDaemon (see [Architecture](#architecture-and-security)).
3. macOS 13 and later may show a *"Background Items Added"* notification. Leave it allowed. If you ever switch it off in **System Settings › General › Login Items & Extensions**, the helper will not start; switch it on again.

You do this once. Reinstall from the app's footer if you move to another user account or the helper is damaged.

### Allow notifications

On first launch (and when you switch **Notifications** on) macOS asks whether GeoSwitch may send notifications. Click **Allow**. If you clicked *Don't Allow*, enable it under **System Settings › Notifications › GeoSwitch**. The window shows a hint when notifications are denied.

## First steps

1. Pick the **mode** and add one or more **countries**.
   - *Block in selected countries*: the domains are blocked while your IP is in one of them.
   - *Allow only in selected countries*: the domains are blocked unless your IP is in one of them.
2. Add the **domains** to protect (for example `example.com`; pasted URLs are cleaned up).
3. Leave **Protection** and **Fail closed** on. Fail closed means that if the location cannot be determined, the domains stay blocked.

## Check that blocking really works

Use a harmless test so you do not need to move countries: choose **Allow only in selected countries**, select a country you are *not* in (for example North Korea), add `example.com`, and wait a few seconds. The status turns to **Blocked**. Then:

```bash
grep -A6 "BEGIN GeoSwitch" /etc/hosts                  # the managed section
sudo pfctl -a com.apple/geoswitch -sr                  # the firewall rules
sudo pfctl -a com.apple/geoswitch -t geoswitch_v4 -T show   # the blocked IPv4 addresses
dscacheutil -q host -a name example.com                # should answer 0.0.0.0 while blocked
curl -sS --max-time 8 https://example.com/ ; echo "exit: $?"  # should fail
```

Switch the mode back (or add your real country to the allow list): the section disappears again within one check interval. The command-line client shows what the helper thinks:

```bash
/Applications/GeoSwitch.app/Contents/Resources/helper/geoswitchctl status
/Applications/GeoSwitch.app/Contents/Resources/helper/geoswitchctl events
```

## Uninstall and emergency recovery

**In the app:** *Unblock everything* removes all blocks and turns protection off (no password needed). *Uninstall…* removes all blocks and the helper (asks for your password). Then drag GeoSwitch from Applications to the Trash.

**If the app does not open or the helper is stuck**, use the standalone recovery script. It does not need the app or the helper. It is also in the DMG and attached to every release:

```bash
sudo bash geoswitch-recovery.sh              # remove every block, stop and disable the helper
sudo bash geoswitch-recovery.sh --uninstall  # the same, then delete GeoSwitch's root-owned files
```

(A copy is installed at `/Library/Application Support/GeoSwitch/geoswitch-recovery.sh`.) It stops the helper and removes its LaunchDaemon so nothing re-applies a block after a reboot, removes only the marked section of `/etc/hosts` (every other line is kept), flushes the `com.apple/geoswitch` anchor, releases GeoSwitch's pf reference, and clears its saved state. The backup of your original hosts file stays at `/etc/hosts.geoswitch.bak`.

The same by hand, if you cannot run the script:

```bash
sudo launchctl bootout system/com.geoswitch.helper
sudo rm -f /Library/LaunchDaemons/com.geoswitch.helper.plist
sudo sed -i '' '/# BEGIN GeoSwitch/,/# END GeoSwitch/d' /etc/hosts
sudo pfctl -a com.apple/geoswitch -F all
sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder
```

## Architecture and security

```
GeoSwitch.app (your user, unprivileged)             com.geoswitch.helper (root LaunchDaemon)
  SwiftUI window + menu bar                  ◄────►   monitoring loop: detectors, network/wake events
  notifications, launch at login           Unix       decision: Policy (Core package)
  install/uninstall via admin prompt       socket     /etc/hosts editing (atomic, backed up)
                                      typed commands  pf anchor com.apple/geoswitch + state kill
```

- **Package layout.** `GeoSwitchCore` (a Swift package target that also builds and tests on Linux) holds the decision logic, domain/country validation, hosts editing, pf rule generation, DNS wire format, the IPC protocol and Unix-socket server. `GeoSwitchHelper` (root daemon), `GeoSwitchApp` (SwiftUI) and `geoswitchctl` (CLI client) are thin layers on top.
- **Why an administrator prompt?** There is no paid Apple Developer account, so `SMJobBless` (needs a matching Developer ID signature), Network Extensions (need a restricted entitlement) and notarization are not options. `SMAppService` daemons need a properly signed, approved bundle. What works with ad-hoc signing is the classic approach: one standard macOS administrator prompt runs `install-helper.sh`, which copies the helper into root-owned locations, ad-hoc signs it, and registers the LaunchDaemon with `launchctl`. The same script works unattended on a CI runner, which is how it is smoke-tested.
- **Root-owned, not user-writable.** The helper binary (`/Library/PrivilegedHelperTools/com.geoswitch.helper`), its plist (`/Library/LaunchDaemons/`) and its state directory (`/Library/Application Support/GeoSwitch/`) are `root:wheel`, not writable by group or others. The helper refuses to start if that is not true. The only programs it ever runs are `/sbin/pfctl`, `/usr/bin/dscacheutil` and `/usr/bin/killall`, by absolute path, with argument lists it builds itself, after checking they are root-owned. There is no shell and no way to pass a command or path over the socket.
- **Typed commands only.** The helper accepts exactly: `ping`, `getStatus`, `getEvents`, `checkNow`, `setConfig`, `unblockAll`. Every domain (strict hostname syntax, no IPs, no wildcards, no detector domains), country code (ISO 3166-1 list), interval and list size is validated again inside the helper, and so is everything read back from its state file. Only validated IP addresses ever reach pf rules.
- **Caller verification.** The control socket is owned by the installing user with mode `0600`, and the helper also checks the peer's UID on every connection (the owner and root only).
- **Hosts file.** Written atomically (temp file in `/etc`, `fsync`, `rename`), with the original owner and mode, and backed up once to `/etc/hosts.geoswitch.bak` before the first change. Only the section between `# BEGIN GeoSwitch` and `# END GeoSwitch` is ever touched.
- **Firewall.** Only the anchor `com.apple/geoswitch` is loaded and flushed; the main ruleset and other anchors are never touched. pf is enabled with `pfctl -E` and released with its token (`pfctl -X`), so other users of pf are left alone.
- **IP resolution** queries public DNS servers directly (1.1.1.1, 8.8.8.8, 9.9.9.9; UDP, TCP when truncated), so the 0.0.0.0 hosts entries never affect it. Addresses of the detectors, the resolvers, loopback, private and link-local ranges are never blocked.
- **Trust anchor.** The install script runs from inside the app bundle. If the `.app` is writable by other software running as you, it could be altered before you click *Install helper*. Install the app from the DMG, keep it in `/Applications`, and check the SHA-256 if in doubt. After installation, the helper does not depend on the bundle.

## Building from source

Requirements: macOS 13+ and Xcode 15 or later (Swift 5.9+). The core package and its tests also build on Linux with a Swift toolchain.

```bash
swift test                      # unit tests (works on macOS and Linux)
swift build                     # debug build of everything for your Mac
scripts/build-app.sh 1.0.0      # universal GeoSwitch.app in dist/, ad-hoc signed
scripts/make-dmg.sh 1.0.0       # dist/GeoSwitch-1.0.0.dmg (+ .sha256)
```

To try the helper without the app (needs `sudo`; changes `/etc/hosts` and pf exactly like the real thing, and `scripts/geoswitch-recovery.sh --uninstall` undoes it):

```bash
swift build -c release --product GeoSwitchHelper --product geoswitchctl
scripts/smoke-test.sh .build/release/GeoSwitchHelper .build/release/geoswitchctl
```

### Continuous integration

- **Pull requests and branch pushes** (`.github/workflows/ci.yml`): unit tests on an Apple silicon and an Intel runner, a debug build of every product, the helper smoke test (install, block, check hosts and pf, access control, input validation, simulated reboot, tamper repair, unblock, uninstall), and a universal app + DMG packaging dry run that also renders the screenshots.
- **Tags `v*`** (`.github/workflows/release.yml`): the same tests, the universal build, ad-hoc signing, the smoke test against the universal helper, the DMG with an Applications shortcut, and publication to GitHub Releases with a SHA-256 checksum.

### Cutting a release

```bash
git checkout main && git pull
git tag v1.0.0
git push origin v1.0.0
```

The Release workflow builds and publishes everything. A tag with a suffix (`v1.0.0-rc1`) is published as a pre-release. Tags must look like `vMAJOR.MINOR.PATCH`.

### Screenshots

`GeoSwitch --render-screenshots <dir>` renders the real window views with demo data (light and dark) to PNG files and exits; CI runs it in the packaging job and uploads the files. They show demo values, not your data.

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| The app says *Install the helper* | Click **Install helper…** and enter your administrator password. |
| *The helper is not responding* | Click **Reinstall helper…**. Look at `/var/log/geoswitch-helper.log`. |
| *This helper belongs to another user* | The helper only talks to the user who installed it. Click **Reinstall for me…**. |
| Password prompt does not appear / install fails | Check you are an administrator. Run `sudo bash /Applications/GeoSwitch.app/Contents/Resources/scripts/install-helper.sh --uid $(id -u) --helper /Applications/GeoSwitch.app/Contents/Resources/helper/GeoSwitchHelper --recovery /Applications/GeoSwitch.app/Contents/Resources/scripts/geoswitch-recovery.sh` in Terminal to see the error. |
| *Location unknown* and everything blocked | All detectors failed (offline, captive portal, a firewall blocking `1.1.1.1`). That is fail closed working as designed. Reconnect, or turn **Fail closed** off. |
| IPv6 detector always fails | Normal if your network has no IPv6. It does not block anything by itself. |
| A site is still reachable | Check [Limits](#limits-please-read): DoH in the browser, Private Relay, a proxy or a VPN in proxy mode. Check the domain list (is the exact hostname covered?). |
| Unrelated sites broke | Shared CDN address. Turn the firewall layer off, or remove the domain. |
| No notifications | Allow them in System Settings › Notifications › GeoSwitch, and keep **Notifications** on in the app. Notifications only arrive while the app is running (the helper keeps blocking either way). |
| *Launch at login* fails | It only works from the installed `GeoSwitch.app` in Applications. |
| Stuck blocked and the app will not open | Run `sudo bash geoswitch-recovery.sh` (see above). |

## License

MIT, see [LICENSE](LICENSE).

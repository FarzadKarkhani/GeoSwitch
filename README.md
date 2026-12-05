# GeoSwitch

[![CI](https://github.com/FarzadKarkhani/GeoSwitch/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/FarzadKarkhani/GeoSwitch/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/FarzadKarkhani/GeoSwitch?label=release)](https://github.com/FarzadKarkhani/GeoSwitch/releases/latest)
[![Licence: MIT](https://img.shields.io/github/license/FarzadKarkhani/GeoSwitch)](LICENSE)

A macOS menu bar app that blocks the domains you choose **whenever your public IP is in a country you don't allow**.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png">
    <img src="docs/screenshots/hero-light.png" width="720" alt="GeoSwitch: the status card, the country list, the domain list and the settings">
  </picture>
</p>

It checks your IP's country every few seconds with several independent detectors. If **any** of them reports a forbidden country, the domains on your list are blocked (hosts file + firewall) and you get a notification. When the country is fine again they are unblocked. Blocks live in a small root helper, so they survive quitting the app, crashes and reboots.

No accounts, no servers, no telemetry. **Apple silicon, macOS 13 or later.**

## Install

1. Download `GeoSwitch-<version>.dmg` from the [latest release](https://github.com/FarzadKarkhani/GeoSwitch/releases/latest), open it and drag **GeoSwitch** to **Applications**.
   Optional check: `shasum -a 256 -c GeoSwitch-<version>.dmg.sha256`.
2. **First open:** GeoSwitch is signed ad hoc, not notarized (no paid Apple account), so macOS blocks it once. Click **Done**, open **System Settings › Privacy & Security**, click **Open Anyway** next to GeoSwitch and confirm.
3. **Install the helper:** click **Install helper…** in the window and enter your administrator password once. The helper blocks domains as root; the app itself never runs as root.
4. Allow notifications when macOS asks.

Or build it yourself (Xcode 15+): `scripts/build-app.sh 1.0.0 && scripts/make-dmg.sh 1.0.0`.

## Use

The window is one page, top to bottom:

1. **Status:** where you are (flag, country, IP) and whether domains are blocked, with the reason. **Protection** switches everything on or off; **Check now** re-checks immediately.
2. **Countries:** choose *Block these* or *Allow only these*, then add countries.
3. **Domains:** add the domains to protect (`example.com` also covers `www.example.com`).
4. **Settings** (folded): fail closed, firewall layer, notifications, launch at login, check interval, helper and **Unblock all**. **Activity** (folded): what each detector said, and the event log.

Leave **Fail closed** on: an unknown location then counts as forbidden. The menu bar shows the flag and country (`🇩🇪 DE`, or `🔒 🇷🇺 RU · Blocked`).

**Quick test:** choose *Allow only these*, add a country you are not in, add `example.com`. It turns to **Blocked** within seconds; `curl https://example.com` should then fail.

## Limits

GeoSwitch is best effort, not a guarantee.

- **Proxy and SOCKS-mode VPNs can bypass it**, because the proxy resolves names itself. Use a VPN in TUN mode. A warning appears when a system proxy is set; proxies inside single apps are invisible to it.
- **Browser "Secure DNS" and iCloud Private Relay can bypass the hosts layer.** Turn them off for sites you need blocked.
- **No wildcards:** `example.com` and `www.example.com` only; add other subdomains one by one.
- **CDN overblocking:** the firewall layer blocks IP addresses, which other sites may share. Turn that layer off if it hurts.
- **GeoIP can be wrong.** Detectors disagree and lag; GeoSwitch blocks if any one says forbidden.
- **A VPN that switches exit country inside a tunnel** is noticed at the next check (default 10 s), not instantly.
- Notifications only arrive while the app is running (the helper keeps blocking either way).

## Uninstall and recovery

In the app: **Settings › Unblock all** removes all blocks; **Uninstall…** also removes the helper. Then delete the app.

If the app won't open or the helper is stuck, use the standalone script (also in the DMG and on every release page):

```bash
sudo bash geoswitch-recovery.sh              # remove every block, stop the helper
sudo bash geoswitch-recovery.sh --uninstall  # the same, then delete GeoSwitch's files
```

It only removes the `# BEGIN/END GeoSwitch` section of `/etc/hosts` and the `com.apple/geoswitch` firewall anchor.

## How it works

- **Two layers:** a marked section in `/etc/hosts`, and `pf` rules in the anchor `com.apple/geoswitch` for the resolved IPs (existing connections are cut).
- **Detectors:** Cloudflare trace (IPv4 and IPv6), `api.country.is`, `ipinfo.io`, each on a fresh connection. They cannot be put on the block list.
- **Triggers:** every interval, plus network changes and wake from sleep (blocks first, then verifies, when fail closed is on).
- **Install:** one administrator prompt runs `install-helper.sh`, which puts the helper in root-owned folders and registers a LaunchDaemon. (`SMJobBless`, Network Extensions and notarization need a paid Apple account.)
- **Security:** the app talks to the helper over a `0600` Unix socket with a small set of typed commands; the helper checks the caller's uid, validates every input again, writes `/etc/hosts` atomically with a backup, and only runs `pfctl`, `dscacheutil` and `killall` by absolute path.

The decision logic lives in the `GeoSwitchCore` package target (`swift test`, also on Linux).

## Build and release

```bash
swift test                      # unit tests
scripts/smoke-test.sh .build/release/GeoSwitchHelper .build/release/geoswitchctl   # sudo; real hosts + pf test
```

CI runs on every pull request: unit tests, the helper smoke test, an app + DMG build, and the screenshot render. Pushing a tag `vX.Y.Z` runs the same, then publishes the DMG, its `.sha256` and the recovery script to GitHub Releases. A tag with a suffix (`v1.0.0-rc1`) is a pre-release. A release created in the GitHub web UI gets its files attached the same way.

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| *Install the helper* / *not responding* | Click **Install helper…** or **Reinstall helper…**; log: `/var/log/geoswitch-helper.log`. |
| *Location unknown*, everything blocked | All detectors failed (offline, captive portal). That is fail closed; reconnect or turn it off. |
| A site is still reachable | See [Limits](#limits); check the exact hostname is on the list. |
| Unrelated sites broke | Shared CDN address: turn the firewall layer off. |
| Stuck blocked | Run the recovery script above. |

## Licence

MIT. See [LICENSE](LICENSE).

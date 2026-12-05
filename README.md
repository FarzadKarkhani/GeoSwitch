<p align="center"><img src="docs/icon.png" width="112" alt="GeoSwitch icon"></p>

<h1 align="center">GeoSwitch</h1>

<p align="center">Keeps the websites you pick off-limits whenever your internet connection is in a country you don't want it to be.</p>

<p align="center">
  <a href="https://github.com/FarzadKarkhani/GeoSwitch/releases/latest">Download</a> ·
  <a href="#how-to-use-it">How to use it</a> ·
  <a href="#things-worth-knowing">Limits</a> ·
  <a href="#if-something-goes-wrong">Recovery</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/hero-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png">
    <img src="docs/screenshots/hero-light.png" width="760" alt="GeoSwitch showing the current country, the country list, the domain list and the settings">
  </picture>
</p>

## What it does

Say your VPN drops and your connection quietly moves to another country. GeoSwitch notices within seconds and blocks the sites on your list until you're back where you should be. Then it lets them through again.

It looks up your public IP address with a few independent services. If **any** of them says you're in a country you've ruled out, the block goes on. It stays on after you quit the app, after a crash and after a restart. You get a notification whenever your IP, your country or the block changes.

There are no accounts and no servers, and nothing is sent anywhere except the location lookups, the DNS lookups for your domains and the update check described below. It runs on **Apple silicon Macs with macOS 13 or newer**. On macOS 26 the window uses Apple's Liquid Glass; on older versions you get a frosted-glass look.

## Get it

1. Download `GeoSwitch-<version>.dmg` from the [latest release](https://github.com/FarzadKarkhani/GeoSwitch/releases/latest), open it, and drag GeoSwitch into Applications.
2. Open GeoSwitch. macOS will refuse the first time, because the app isn't notarized (that needs a paid Apple account). Go to **System Settings › Privacy & Security**, click **Open Anyway** next to GeoSwitch, and confirm.
3. Click **Install helper…** in the window and type your administrator password. This happens once. A small helper does the actual blocking, because only a process with admin rights can edit the hosts file and the firewall.
4. Say yes when macOS asks about notifications.

Want to check the download first? `shasum -a 256 -c GeoSwitch-<version>.dmg.sha256` with the `.sha256` file from the release.

## How to use it

The window is one page.

- **The top card** shows where you are (flag, country, IP), whether anything is blocked and why, a **Protection** switch, and **Check now**.
- **Countries:** choose *Block these* (block while you're in a listed country) or *Allow only these* (block everywhere else), then add countries.
- **What to block:** *Listed domains* blocks just the sites you add. *All internet* cuts everything except your own network, which is the one setting that still works when a VPN or proxy is in use (see below).
- **Domains:** add the sites to protect, like `example.com`. The `www.` version is covered too.
- **Settings** and **Activity** are folded away. Settings has the options and the helper controls. Activity shows what each lookup service answered and a log of changes.

Leave **Fail closed** on in Settings. It means "if I can't tell where I am, block anyway", which is the safe choice.

**Try it safely:** pick *Allow only these*, add a country you are *not* in, and add `example.com`. Within a few seconds the card turns red, and `curl https://example.com` stops working. Switch back and it clears.

## Using a VPN or proxy

A VPN or proxy asks its server to look the site up and connect for you, so the address of the site never passes through your Mac. That makes *Listed domains* easy to walk around, and GeoSwitch tells you so with a banner as soon as it sees a VPN tunnel or a system proxy.

Choose **All internet** for that case. While the rule applies, everything is blocked except your local network and this Mac itself, plus a few addresses GeoSwitch needs to check your location.

Blocking everything also cuts the VPN's own connection. That is deliberate, but it means the VPN can't reconnect or switch country while blocked. When you need that, press **Pause 60 s** (or use the menu bar item). Blocking lifts for the time you chose, then comes back by itself, and you can end the pause early with **Resume now**.

## Updates

GeoSwitch asks GitHub a few times a day whether there's a newer release. If there is, a banner appears at the top of the window (and in the menu bar menu) with a **Download** button. Download the new DMG and drag the app over the old one. Your settings and blocks are kept. You can turn the check off under Settings › Check for updates.

## Things worth knowing

GeoSwitch does its best, but it isn't a guarantee.

- **A VPN or proxy can slip past *Listed domains*.** Use *All internet* in that case. GeoSwitch warns you when it sees a VPN tunnel or a system proxy, but it can't see a proxy configured inside a single app.
- **Under a system proxy, *All internet* can't check your location while it is blocking,** because the check goes through the proxy too. Pause to let it recheck. If the check fails, Fail closed keeps the block on.
- **Browser "Secure DNS" and iCloud Private Relay can skip the hosts file.** Turn them off for sites you really need blocked.
- **No wildcards.** `example.com` and `www.example.com` are covered; add `api.example.com` yourself if you need it.
- **The firewall layer can catch bystanders.** It blocks IP addresses, and a CDN may share one with other sites. If that bites, turn the firewall layer off in Settings and rely on the hosts file alone.
- **Location data is sometimes wrong,** and the lookup services don't always agree. GeoSwitch blocks if any one of them says "forbidden".
- **If a VPN changes its exit country mid-connection,** GeoSwitch notices at the next check (every 10 seconds by default), not the instant it happens.
- **Notifications only appear while the app is open.** The helper keeps blocking either way, so turn on *Launch at login*.

## If something goes wrong

In the app: **Settings › Unblock all** removes every block. **Uninstall…** removes the helper too. After that, delete the app.

If the app won't open, or the helper is stuck, use the recovery script. It's in the DMG and on every release page, and it doesn't need the app at all:

```bash
sudo bash geoswitch-recovery.sh              # remove every block and stop the helper
sudo bash geoswitch-recovery.sh --uninstall  # the same, then delete GeoSwitch's files
```

It only touches the section GeoSwitch added to `/etc/hosts` (marked `# BEGIN GeoSwitch`) and its own firewall rules.

| What you see | What to try |
| --- | --- |
| "Install the helper" or "not responding" | Click **Install helper…** or **Reinstall helper…**. The log is `/var/log/geoswitch-helper.log`. |
| "Location unknown" and everything is blocked | Every lookup failed (offline, hotel Wi-Fi login page). That's Fail closed doing its job. Reconnect, or turn it off. |
| A site still opens | A VPN or proxy is probably in the way: switch to *All internet*. Otherwise check the exact hostname is on your list. |
| My VPN won't connect while blocked | *All internet* blocks the VPN too. Press **Pause 60 s**, connect, and blocking comes back. |
| "Helper update needed" after updating the app | Click **Reinstall helper…**. This release changed how the app talks to the helper. |
| Other sites stopped working | A shared CDN address. Turn the firewall layer off. |

## How it works (short version)

GeoSwitch blocks in two ways: it adds a marked section to `/etc/hosts`, and it loads firewall rules (in the pf anchor `com.apple/geoswitch`) for the addresses those domains resolve to, cutting open connections. It checks your location through Cloudflare, `api.country.is` and `ipinfo.io`, each on a fresh connection, and again whenever the network changes or the Mac wakes up.

The app itself never runs with admin rights. It talks to the root helper through a private socket using a small set of fixed commands, and the helper re-checks every input, only runs a few system tools by their full path, and edits `/etc/hosts` safely with a backup. The decision logic is a separate Swift package (`GeoSwitchCore`) with unit tests.

## Building it yourself

You'll need macOS 13+ and Xcode 15 or newer. Xcode 26 is what gives you the system Liquid Glass; older Xcode builds the frosted-glass look.

```bash
swift test                         # unit tests
scripts/build-app.sh 1.0.0         # builds dist/GeoSwitch.app
scripts/make-dmg.sh 1.0.0          # builds the DMG and its checksum
```

GitHub Actions builds and tests every pull request. Publishing a release with a tag like `v1.2.0` builds the DMG and attaches it, together with the checksum and the recovery script. The app icon is drawn by `scripts/make-icon.py`.

## Licence

MIT. See [LICENSE](LICENSE).

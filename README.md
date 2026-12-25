<p align="center">
  <img src=".github/assets/app-icon.png" alt="Online Indicator" width="120" />
</p>

<h1 align="center">Online Indicator</h1>

<p align="center">
A macOS menu bar app that shows real internet connectivity at a glance.
</p>
<br>
<p align="center">
  <a href="#"><img src="https://img.shields.io/badge/platform-macOS-lightgrey?logo=apple&style=flat&color=%23FF5C60"></a>
  <a href="https://github.com/munr/mac-online-indicator/releases" target="_blank"><img src="https://img.shields.io/github/v/release/munr/mac-online-indicator?style=flat&color=%23FAC800"></a>
  <a href="https://github.com/munr/mac-online-indicator/blob/main/LICENSE" target="_blank"><img src="https://img.shields.io/github/license/munr/mac-online-indicator?style=flat&color=%2334C759"></a>
</p>
<br>

<img src=".github/assets/app-preview.png" alt="Online Indicator Preview" />

## Why Online Indicator?

The macOS WiFi icon only shows that you are connected to a router, not whether your internet is actually working or being blocked. Online Indicator replaces it with a live status icon that verifies real internet connectivity at the network level, so you can instantly see if you are online, offline, or blocked without opening any apps, giving you a smarter and slightly geekier way to understand your connection at a glance.

<br>

## Features

🛜 **Ditch the boring Wi-Fi icon** <br>
Your menu bar deserves better than a grey Wi-Fi symbol that tells you nothing. Online Indicator replaces it with a live status icon that actually means something:

- Green when you're online
- Yellow when something's off
- Red when there's no network

🎨 **Choose your icon set** <br>
Pick from 15 ready-made icon sets — WiFi, Lock, Signals, Globe, Network, and more — applied in one tap. Every state has its own shape as well as its own colour, so the icon reads without relying on colour. The active set is shown at a glance in Settings.

📋 **At-a-glance connection overview** <br>
A card-style dropdown gives you a full picture of your connection the moment you click:

- **Hero header** — your Wi-Fi network name, ISP name, and external IP address, all in one place
- **Speed & latency bar** — live download speed, upload speed, and latency, with a small trend line of recent latency
- **Network details** — your local IPv4 and IPv6 addresses, one tap to copy either
- **Router & DNS** — your default gateway (router) IP and active DNS server addresses
- **Diagnostics** — DNS lookup time, probe results, your last outage, and a one-click **Copy Diagnostics** summary to paste into a support ticket (it leaves out your IP addresses and Wi-Fi name)
- **Settings & Quit** — a clean two-button footer to jump straight to preferences or exit

🕒 **Outage history** <br>
Every outage of 10 seconds or more is remembered across restarts. The menu shows the latest one and how many happened today; Settings → Monitoring lists the last 20.

⌨️ **Keyboard shortcut** <br>
Turn on ⌃⌥⌘O in Settings → General to open the menu from anywhere.

📶 **Wi-Fi signal ring** <br>
A colour-coded ring around the menu bar icon reflects your Wi-Fi signal strength in real time — green for strong, yellow, orange, or red as signal drops.

🔒 **VPN indicator** <br>
When a VPN is active, a styled pill badge appears next to your external IP in the menu header so you always know when you're tunnelled.

📡 **Flexible monitoring** <br>
Choose up to five URLs to check and how often the check runs, every 30 seconds or longer.

👀 **Quick IP peek** <br>
Your local IPv4, IPv6, and external IP are always one click away in the menu — tap to copy instantly.

<br>

## Download & Install

### 1 · Download

Head to the [**Latest Release**](../../releases/latest) page and grab the latest `.dmg` file.

### 2 · Install

Open the `.dmg` and drag **Online Indicator** into your **Applications** folder. Done.

### 3 · First Launch

#### Option A — System Settings

1. Go to **System Settings → Privacy & Security**
2. Scroll down until you see Online Indicator listed as blocked
3. Click **Open Anyway** and enter your password

#### Option B — Terminal

Paste this into Terminal and press Enter:

```bash
xattr -dr com.apple.quarantine /Applications/Online\ Indicator.app
```

Then open the app normally.

> 💡 **Why does this happen?**
> Apple requires a $99/year developer certificate to "notarise" apps. Online Indicator is free and independent, so it skips that. The warning is Apple's way of flagging uncertified apps, not a sign that anything is wrong.

<br>

## Reporting a Problem

Online Indicator writes what it sees (status changes, failed checks, DNS failures, speed test results) to the macOS log. To include the last hour in a bug report, run this in Terminal and attach the output:

```bash
/usr/bin/log show --last 1h --info --predicate 'subsystem == "com.munr.onlineindicator"'
```

IP addresses, Wi-Fi names and the URLs you check are redacted as `<private>`.

<br>

## Privacy Policy

Online Indicator collects no data. Period.

- No analytics, crash reporting or usage tracking
- No data is sent to the developer or to any analytics service
- All preferences are stored locally on your Mac

The app does make network requests to the services below. Your public IP address is visible to the ones that serve it, as it is to any site you visit. Nothing else about you or your Mac is sent. The external IP/ISP lookups and the speed tests can each be turned off in Settings → Monitoring → Online Lookups.

| Service | Purpose | When |
|---------|---------|------|
| `captive.apple.com` (or your custom URLs) | Connectivity probe, identical to what macOS does internally | Every refresh interval |
| A random subdomain of `captive.apple.com` | Times your DNS resolver | Every refresh interval |
| `api.ipify.org` | Shows your external IP in the menu | When the menu opens, cached for 60 s |
| `ipinfo.io` | Shows your ISP in the menu | When the menu opens, cached for 60 s |
| `speed.cloudflare.com` | Download/upload speed test (about 30 MB) | At launch, on a Wi-Fi or VPN change, and when you tap the stats bar. Automatic runs are skipped on personal hotspots and in Low Data Mode |
| `raw.githubusercontent.com` | Sparkle update check (the appcast file) | Periodically, while automatic update checks are on |

<br>

## Acknowledgements

Online Indicator was forked from and inspired by [bornexplorer/OnlineIndicator](https://github.com/bornexplorer/OnlineIndicator). This project has since diverged significantly, but the original work provided the foundation and the idea.

<br>

## License

[MIT License](LICENSE)

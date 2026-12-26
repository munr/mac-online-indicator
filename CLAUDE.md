# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Git Workflow

- **Never commit directly to `main`.** Always create a feature branch before starting any work, even small changes.
- Branch naming: `feature/<short-description>` for new features, `fix/<short-description>` for bug fixes.
- Open a pull request to merge into `main`.

## Build & Run

Open `Online Indicator.xcodeproj` in Xcode and use the standard Run/Build commands, or from the command line:

```bash
# Debug build
xcodebuild build \
 -project "Online Indicator.xcodeproj" \
 -scheme "Online Indicator" \
 -configuration Debug

# Release archive (used by CI)
xcodebuild archive \
 -project "Online Indicator.xcodeproj" \
 -scheme "Online Indicator" \
 -configuration Release \
 -archivePath build/OnlineIndicator.xcarchive \
 CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual PROVISIONING_PROFILE_SPECIFIER=""

# Run tests
xcodebuild test \
 -project "Online Indicator.xcodeproj" \
 -scheme "OnlineIndicatorTests"
```

Releases are built automatically by `.github/workflows/build-dmg.yml` on `v*` tags. `MARKETING_VERSION` is injected from the git tag at build time — do not hard-code it.

## Architecture

This is a **menu bar only** SwiftUI + AppKit macOS app (no main window). The entry point is `Online-IndicatorApp.swift`, which defines the `@main` struct `OnlineIndicatorApp` that uses `@NSApplicationDelegateAdaptor(AppDelegate.self)`. `AppDelegate` owns the `NSStatusItem` and wires all handlers.

### Core status flow

```
NetworkMonitor (NWPathMonitor)
 └─► AppState.checkConnection()
 ├─► .noNetwork (if no path)
 ├─► ConnectivityChecker.measureDNSLookup() ─► AppState.dnsLookupHandler ─► MenuBuilder.updateDNSLookup
 └─► ConnectivityChecker.checkOutboundConnection()  (probes all targets in parallel → ProbeResult)
 ├─► AppState.probeResultHandler ─► MenuBuilder.updateProbe (Probes row + captive-portal row)
 ├─► .connected (any target OK: HTTP 200–399, plus body contains "Success" for captive.apple.com)
 └─► .blocked (no target OK)
 └─► AppDelegate.statusUpdateHandler (all statuses)
 ├─► StatusNotifier / ConnectionHistory.record (notifications, last-outage row)
 ├─► AppDelegate.applyIcon(for:wifiName:isVPNActive:)
 │ └─► StatusIconRenderer.render(for:wifiName:isVPNActive:)
 └─► MenuBuilder.updateConnectionStatus(_:)
```

`AppState` also owns a `NetworkSpeedMonitor` (download/upload/ping) and tracks `isVPNActive`.
`NetworkMonitor` is not read until its first path update (`currentPath` is `unsatisfied` right after `start()`), so the startup check runs from that first callback. `AppState` owns the timer (default 30 s, configurable) and debounces rapid `NetworkMonitor` path changes (1 s); waking from sleep (`NSWorkspace.didWakeNotification`) goes through the same debounce. Settings changes call `AppState.restart()` to reset the timer and probe immediately.

**Probe targets:** the `pingURL` setting holds up to 5 comma/whitespace-separated URLs (`ConnectivityChecker.parseTargets`); empty means `captive.apple.com`. All are probed in parallel; the app is *connected* if any succeeds, and `ProbeResult` records which failed. A 2xx/3xx answer from any `captive.apple.com` URL (matched by host) without "Success" in the body is flagged as a captive portal (`ProbeResult.captivePortal`). `checkOutboundConnection` must be called on the main thread and delivers its result on the main thread.

**DNS timing:** `ConnectivityChecker.measureDNSLookup` resolves a random subdomain of `captive.apple.com` (never cached, so it measures the resolver, not the local cache). It blocks, so it runs off the main thread and `AppState` skips a cycle if the previous lookup hasn't returned.

### Menu

The menu is a custom card-style layout built entirely with view-backed `NSMenuItem`s:

1. **Hero header** (`MenuHeroHeaderView`) — the current status icon (same symbol and colour as the menu bar, from `StatusIconRenderer.symbol(for:)`) inside the RSSI ring, network name, status in words + VPN badge, ISP, external IP. Clicking the IP copies it; anywhere else opens Wi-Fi settings
2. **Stats bar** (`MenuStatsBarView`) — ping, download Mbps, upload Mbps, a hint about speed tests under the two speeds (`speedHint`, from `AppState.speedTestMode`), and a latency `SparklineView` fed by `Snapshot.pingHistory` (last 20 pings, cleared on a Wi-Fi network change); while a test runs, `SpeedActivityView` chevrons replace the speed being measured (`setStage`); tapping triggers a manual refresh
3. **NETWORK section** — Internal IPv4, Internal IPv6, Gateway (static rows, updated via stored `MenuInfoRowView?` references), DNS entries (dynamic, tag = `dnsTag = 800`)
4. **DIAGNOSTICS section** — DNS Lookup, Probes (per-target summary), Last Outage (static rows with nothing to click), and a Copy button in the section header. It copies `DiagnosticsReport.text`, built by `AppDelegate` from the latest probe, DNS, speed and address values via `MenuBuilder.diagnosticsText`. The report deliberately omits external/internal IPs and the SSID; timestamps are ISO 8601 UTC so the golden test is stable.
5. **Footer** (`MenuFooterView`) — Settings and Quit buttons

All horizontal dividers are `NSMenuItem.separator()`, so they line up; don't draw them inside views.

A hidden-by-default "Network login required → Sign in" row sits under the stats bar and is shown when a captive portal is detected. `MenuInfoRowView.onCopy` is the generic click action (copy for IP rows, open login page for the portal row); set `helpText` and `hoverSymbol` to match. A row without `onCopy`, or with an unavailable value, is plain text: no hover highlight, not a button to VoiceOver.

`MenuBuilder` builds the `NSMenu` once. Static rows are updated via stored view references. DNS uses integer tag `dnsTag = 800` so rows can be removed and re-inserted without rebuilding the full menu. There is no `knownNetworksTag`.

`IPAddressProvider.current()` is called on every connectivity check cycle, again when a probe completes (so the icon reflects the latest SSID/VPN state), and on every menu open (`menuWillOpen`). Addresses come from the interface carrying the primary route (`State:/Network/Global/IPv4`), falling back to any non-virtual interface. The gateway is that same interface's router (`IPAddressProvider.gateway`), not the VPN tunnel's; DNS is whatever resolver the system is using.

### External data

`AppDelegate` holds two `CachedFetcher` instances (TTL 60 s):
- `CachedFetcher.externalIP` — fetches public IP from `api.ipify.org`
- `CachedFetcher.isp` — fetches ISP/ASN from `ipinfo.io/org`

Caches are invalidated on WiFi drop or VPN state change.

### VPN detection

`IPAddressProvider.current()` detects active VPN tunnels by scanning for `utun*`/`ipsec*` interfaces that are UP + RUNNING with an IPv4 address. `AppState` tracks `isVPNActive` and fires `vpnStatusChangedHandler` on changes.

### Speed monitoring

`NetworkSpeedMonitor` is owned by `AppState`. Speed tests run against Cloudflare (`__down`/`__up` endpoints), download then upload (run together they share the link and both read low). `NetworkSpeedMonitor.Stage` reports which is running (`nil` when idle); the upload stage carries the download result so the menu can show it early. Tests are triggered on app start (after a 5 s delay), on WiFi SSID change, on VPN change, and on explicit user refresh. The automatic triggers go through `AppState.refreshSpeedAutomatically()`, which skips metered paths (`NetworkMonitor.isMetered`: personal hotspot or Low Data Mode) because a run moves about 30 MB; a user tap always runs. Both can be turned off (`runSpeedTests`; the external IP/ISP fetchers have `fetchExternalInfo`) in Settings → Monitoring → Online Lookups. The monitor is main-thread only and is cancelled when the network drops; turning `runSpeedTests` off cancels a run and blanks the speeds (`AppState.stopSpeedTests`). Ping latency is measured on every connectivity check via the `ConnectivityChecker` elapsed time.

### Icon customisation

`IconPreferences` stores per-status slots (SF Symbol name, color, text label, label-enabled flag) in `UserDefaults` under composite keys like `iconSymbol.connected`. Keys are built from registered prefixes in `UserDefaultsKeys.swift` plus a per-status suffix (`connected`, `blocked`, `noNetwork`). Every icon set (`iconSets` in `SymbolBrowserView.swift`) must give each state its own symbol, not just its own colour; a test enforces it. When a set's symbols change, add the old→new mapping to `IconPreferences.retiredSets` so saved choices migrate at launch (`migrateRetiredSets`).

`StatusIconRenderer.render(for:wifiName:isVPNActive:)` is stateless — it reads `IconPreferences` and returns an `Output` with a tinted `NSImage` (and an optional `NSAttributedString` for text-label mode), a tooltip, and an accessibility label. When `isVPNActive` is true, a `lock.shield.fill` badge is composited onto the icon. `AppDelegate.applyIcon` consumes this output and sets it on the `NSStatusItem.button`.

### Settings & persistence

All `UserDefaults` keys are defined in `UserDefaultsKeys.swift` as `UserDefaults.Key` enum cases — always add new keys there. Settings UI is in `SettingsView.swift` and uses `SettingsSection` / `SettingsRow` components throughout; follow that pattern for new settings.

`WindowCoordinator` manages opening/closing the Settings and Onboarding windows (both `NSWindow`-backed SwiftUI). The app uses Sparkle for auto-updates; `WindowCoordinator` holds a callback wired to `SPUStandardUpdaterController`.

### Notifications & outage history

`StatusNotifier` posts local notifications (connectivity change, VPN drop) when the opt-in `notifyOnStatusChange` setting is on. `StatusChangeTracker` decides what counts as a change: going online counts at once, going offline only after two results in a row agree (so one failed probe or a Wi-Fi switch doesn't notify), and the first confirmed status after launch is a baseline. `ConnectionHistory.shared` saves the last 20 outages (10 s or more) in `UserDefaults` (`outageHistory`, newest first). It feeds the Last Outage row, refreshed on every status and every menu open, and the Outage History section in Settings → Monitoring, which can clear it. Tests pass their own `UserDefaults` suite.

### Global shortcut

`HotKey` registers ⌃⌥⌘O with Carbon's `RegisterEventHotKey` (no Accessibility permission needed) and opens the menu via `statusItem.button?.performClick`. It's off by default (`globalShortcutEnabled`, Settings → General). `AppDelegate.updateHotKey()` runs on every `UserDefaults.didChangeNotification` and only acts when the setting changes.

### Logging

`Log.swift` defines `os.Logger` channels (`status`, `probe`, `speed`, `dns`) under subsystem `com.munr.onlineindicator`. Log state changes and failures, not every cycle. IP addresses, SSIDs and probe hosts are `privacy: .private`; mark only non-identifying values `.public`. Files that log need `import os` (`MemberImportVisibility` is on).

### Tests

`OnlineIndicatorTests/` is a synchronized-folder unit-test target hosted by the app (`@testable import Online_Indicator`); `AppDelegate` returns early from `applicationDidFinishLaunching` when running under XCTest. Console noise about `com.apple.linkd.autoShortcut` is harmless. `ConnectivityChecker`, `NetworkSpeedMonitor` and `CachedFetcher` take an injectable `URLSession` (and `CachedFetcher` a clock); tests use `StubURLProtocol` in `OnlineIndicatorTests.swift` to fake responses. `AppState` takes its monitor, checker, speed monitor, `UserDefaults`, address reader and DNS lookup in `init`, and `NetworkMonitor.apply(isConnected:isMetered:)` sets path state without starting the real monitor, so `AppStateTests` drive the whole check flow. The app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`: default arguments run outside the main actor, so resolve main-actor defaults inside `init` (see `AppState.init`). New code with real logic gets a test here. `.github/workflows/test.yml` runs the suite on every pull request and push to `main`.

### Key files

| File | Purpose |
|------|---------|
| `AppState.swift` | Single source of truth for `ConnectionStatus`; owns timer, speed monitor, VPN state, and monitoring |
| `ConnectivityChecker.swift` | Parallel HTTP probes to one or more targets (default `captive.apple.com`); returns a `ProbeResult`; also the DNS lookup timer |
| `ConnectionHistory.swift` | Saved list of recent outages (last 20) and the Last Outage summary |
| `DiagnosticsReport.swift` | Plain-text "Copy Diagnostics" summary (pure function, golden-tested) |
| `HotKey.swift` | Global ⌃⌥⌘O shortcut via Carbon `RegisterEventHotKey` |
| `Log.swift` | `os.Logger` channels (status, probe, speed, dns) |
| `StatusNotifier.swift` | Opt-in local notifications for status and VPN changes |
| `NetworkSpeedMonitor.swift` | Measures download/upload Mbps and ping; triggered explicitly, no background timer |
| `CachedFetcher.swift` | Generic TTL-cached URL fetcher; shared instances for external IP and ISP |
| `MenuBuilder.swift` | Builds and dynamically updates the `NSMenu` with view-backed items |
| `StatusIconRenderer.swift` | Stateless icon rendering from preferences; supports VPN badge overlay |
| `IconPreferences.swift` | Read/write per-status icon slots; posts `iconPreferencesChanged` notification |
| `IPAddressProvider.swift` | Reads live IPv4/IPv6/gateway/DNS/WiFi name+RSSI/VPN state |
| `UserDefaultsKeys.swift` | Central registry of all `UserDefaults` keys |
| `StatusPopover.swift` | Transient popovers under the status item ("Copied", launch tooltip) |
| `WindowCoordinator.swift` | Manages Settings and Onboarding `NSWindow` lifecycle |

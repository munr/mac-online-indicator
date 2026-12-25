import os
import SwiftUI
import AppKit
import CoreLocation
import Sparkle

@main
struct OnlineIndicatorApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, CLLocationManagerDelegate {

    private var statusItem: NSStatusItem!
    private let menuBuilder       = MenuBuilder()
    private let windowCoordinator = WindowCoordinator()
    private lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    private let externalIPFetcher = CachedFetcher.externalIP
    private let ispFetcher        = CachedFetcher.isp

    private var currentStatus: AppState.ConnectionStatus = .noNetwork
    private var statusChanges = StatusChangeTracker()
    private let history = ConnectionHistory.shared
    private var hotKey: HotKey?
    // Latest results, kept for "Copy Diagnostics".
    private var lastProbe: ProbeResult?
    private var lastDNSLookup: Double??   // nil: not measured; .some(nil): failed
    private var lastSpeed = NetworkSpeedMonitor.Snapshot()
    private var lastKnownWifiName: String? = nil
    private var lastAddresses = IPAddressProvider.Addresses()
    private var locationManager: CLLocationManager?
    private var lastLocationAuthorization: CLAuthorizationStatus?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The unit-test host launches the full app; don't start monitoring or show UI then.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        if UserDefaults.standard.object(for: .refreshInterval) == nil {
            windowCoordinator.showOnboarding { [weak self] in
                self?.windowCoordinator.dismissOnboarding()
                self?.startApp()
            }
        } else {
            startApp()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    // MARK: - Setup

    private func startApp() {
        // The controller is lazy (to stay out of unit tests), so touch it here or the
        // updater, and its automatic checks, wouldn't start until the first manual check.
        _ = updaterController
        windowCoordinator.onCheckForSparkleUpdates = { [weak self] in
            self?.updaterController.checkForUpdates(nil)
        }
        IconPreferences.migrateRetiredSets()
        setupStatusItem()

        AppState.shared.statusUpdateHandler = { [weak self] status, addresses in
            self?.handleStatusUpdate(status, addresses)
        }

        AppState.shared.probeResultHandler = { [weak self] result in
            self?.lastProbe = result
            self?.menuBuilder.updateProbe(result)
        }

        AppState.shared.dnsLookupHandler = { [weak self] ms in
            self?.lastDNSLookup = .some(ms)
            self?.menuBuilder.updateDNSLookup(ms: ms)
        }

        AppState.shared.speedSnapshotHandler = { [weak self] snapshot in
            self?.lastSpeed = snapshot
            self?.menuBuilder.updateSpeedSnapshot(snapshot)
        }

        AppState.shared.speedMeasuringChangedHandler = { [weak self] measuring in
            self?.menuBuilder.setSpeedMeasuring(measuring)
        }

        AppState.shared.speedResetHandler = { [weak self] in
            self?.lastSpeed = NetworkSpeedMonitor.Snapshot()
            self?.menuBuilder.clearSpeedSnapshot()
        }

        AppState.shared.vpnStatusChangedHandler = { [weak self] addresses in
            guard let self else { return }
            if !addresses.isVPNActive { StatusNotifier.vpnDropped() }
            self.menuBuilder.updateVPNState(addresses.isVPNActive)
            self.updateMenuAddresses(addresses)
            self.invalidateExternalCaches()
            self.fetchExternalData()
            // No ping refresh here: this handler runs inside AppState.checkConnection, which
            // goes on to probe as soon as it returns.
            AppState.shared.refreshSpeedAutomatically()
        }

        AppState.shared.networkAddressesChangedHandler = { [weak self] addresses in
            self?.updateMenuAddresses(addresses)
            self?.menuBuilder.updateSpeedTestMode(AppState.shared.speedTestMode)
        }

        AppState.shared.start()

        requestLocationPermissionIfNeeded()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.showLaunchTooltip()
        }

        NotificationCenter.default.addObserver(
            forName: .iconPreferencesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let addresses = self.lastAddresses
            self.applyIcon(for: self.currentStatus, wifiName: addresses.wifiName, isVPNActive: addresses.isVPNActive)
            self.menuBuilder.updateConnectionStatus(self.currentStatus)
        }

        // Settings writes the shortcut toggle straight to UserDefaults; updateHotKey() is a no-op
        // unless the setting actually changed.
        updateHotKey()
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateHotKey()
        }
    }

    // MARK: - Global shortcut

    private func updateHotKey() {
        let enabled = UserDefaults.standard.bool(for: .globalShortcutEnabled)
        guard enabled != (hotKey != nil) else { return }
        guard enabled else { hotKey = nil; return }
        hotKey = HotKey(keyCode: HotKey.openMenuKeyCode, modifiers: HotKey.openMenuModifiers) { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }
        if hotKey == nil {
            Log.status.notice("Couldn't register \(HotKey.openMenuDisplay, privacy: .public); another app may be using it")
        }
    }

    // MARK: - Diagnostics

    private func diagnosticsReport() -> String {
        DiagnosticsReport.text(.init(
            appVersion: AppInfo.fullVersionString,
            osVersion: "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            generated: Date(),
            status: currentStatus,
            isVPNActive: lastAddresses.isVPNActive,
            probe: lastProbe,
            dnsLookupMs: lastDNSLookup,
            gateway: lastAddresses.gateway,
            dnsServers: lastAddresses.dnsServers,
            speed: lastSpeed,
            outages: history.outages
        ))
    }

    /// Applies a new connection status everywhere it shows: notification, icon, menu and outage history.
    private func handleStatusUpdate(_ status: AppState.ConnectionStatus, _ addresses: IPAddressProvider.Addresses) {
        if status != currentStatus {
            Log.status.notice("Status: \(String(describing: self.currentStatus), privacy: .public) → \(String(describing: status), privacy: .public)")
        }
        if statusChanges.isChange(to: status) {
            StatusNotifier.statusChanged(to: status)
        }
        currentStatus = status
        lastAddresses = addresses
        applyIcon(for: status, wifiName: addresses.wifiName, isVPNActive: addresses.isVPNActive)
        menuBuilder.updateConnectionStatus(status)
        history.record(status)
        menuBuilder.updateLastOutage(history.summary())
        if status == .noNetwork {
            lastProbe = nil
            lastDNSLookup = nil
            menuBuilder.updateProbe(nil)
            menuBuilder.resetDNSLookup()
            menuBuilder.updateAddresses(IPAddressProvider.Addresses())
            menuBuilder.updateExternalIP(nil)
            menuBuilder.updateISP(nil)
            menuBuilder.updateVPNState(false)
        } else {
            menuBuilder.updateVPNState(addresses.isVPNActive)
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        menuBuilder.onCopyIPv4    = { [weak self] _ in self?.showCopiedTooltip(text: "IPv4 Copied") }
        menuBuilder.onCopyIPv6    = { [weak self] _ in self?.showCopiedTooltip(text: "IPv6 Copied") }
        menuBuilder.onCopyGateway = { [weak self] _ in self?.showCopiedTooltip(text: "Gateway Copied") }
        menuBuilder.onCopyDNS     = { [weak self] _ in self?.showCopiedTooltip(text: "DNS Copied") }
        menuBuilder.onCopyExternalIP = { [weak self] _ in self?.showCopiedTooltip(text: "External IP Copied") }
        menuBuilder.onCopyDiagnostics = { [weak self] _ in self?.showCopiedTooltip(text: "Diagnostics Copied") }
        menuBuilder.diagnosticsText = { [weak self] in self?.diagnosticsReport() ?? "" }
        // Opening the Apple probe URL makes the portal redirect the browser to its login page.
        menuBuilder.onOpenCaptivePortal = {
            if let url = URL(string: ConnectivityChecker.defaultURLString) { NSWorkspace.shared.open(url) }
        }
        menuBuilder.onRefreshPing = { AppState.shared.forceRefreshPing() }
        menuBuilder.onRefreshSpeed = { AppState.shared.forceRefreshSpeed() }
        menuBuilder.onOpenSettings = { [weak self] in self?.windowCoordinator.openSettings() }
        menuBuilder.onQuit         = { NSApplication.shared.terminate(nil) }

        let menu = menuBuilder.build()
        menu.delegate = self
        statusItem.menu = menu

        applyIcon(for: .noNetwork, wifiName: nil, isVPNActive: false)
    }

    // MARK: - Location Permission (required for Wi-Fi SSID on macOS)

    private func requestLocationPermissionIfNeeded() {
        let lm = CLLocationManager()
        // CLLocationManager reports the current status as soon as a delegate is set; remember it so
        // that initial callback doesn't trigger a second check right after start().
        lastLocationAuthorization = lm.authorizationStatus
        lm.delegate = self
        locationManager = lm
        if lm.authorizationStatus == .notDetermined {
            lm.requestWhenInUseAuthorization()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != lastLocationAuthorization else { return }
        lastLocationAuthorization = manager.authorizationStatus
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            AppState.shared.restart()
        default:
            break
        }
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        // Menu open always gets a fresh snapshot — this is a user-initiated action.
        let addresses = IPAddressProvider.current()
        updateMenuAddresses(addresses)
        fetchExternalData()
        menuBuilder.applyVisibilityPreferences()
        menuBuilder.updateSpeedTestMode(AppState.shared.speedTestMode)
        // Picks up a Clear in Settings and keeps the "today" count right across midnight.
        menuBuilder.updateLastOutage(history.summary())
    }

    func menuDidClose(_ menu: NSMenu) {
        // NSMenu does not dispatch mouseExited to custom-view items on close, so hover
        // highlights can persist as stale state. Reset them all here.
        menu.items.compactMap(\.view).forEach { resetHoverViews(in: $0) }
    }

    private func resetHoverViews(in view: NSView) {
        (view as? MenuHoverView)?.setHighlighted(false)
        view.subviews.forEach { resetHoverViews(in: $0) }
    }

    /// Updates address rows, clearing everything when there is no real connectivity
    /// (no WiFi and no routable IPv4 or IPv6). Detects WiFi drop to immediately clear EXT/ISP.
    private func updateMenuAddresses(_ addresses: IPAddressProvider.Addresses) {
        let hasConnectivity = IPAddressProvider.hasConnectivity(addresses)
        if lastKnownWifiName != nil && addresses.wifiName == nil {
            invalidateExternalCaches()
            menuBuilder.updateExternalIP(nil)
            menuBuilder.updateISP(nil)
        }
        lastKnownWifiName = addresses.wifiName
        menuBuilder.updateAddresses(hasConnectivity ? addresses : IPAddressProvider.Addresses())
    }

    // MARK: - External data helpers

    private func invalidateExternalCaches() {
        externalIPFetcher.invalidateCache()
        ispFetcher.invalidateCache()
    }

    private func fetchExternalData() {
        guard UserDefaults.standard.bool(for: .fetchExternalInfo, default: true) else {
            menuBuilder.updateExternalIP(nil)
            menuBuilder.updateISP(nil)
            return
        }
        externalIPFetcher.fetch { [weak self] ip in self?.menuBuilder.updateExternalIP(ip) }
        ispFetcher.fetch { [weak self] isp in self?.menuBuilder.updateISP(isp) }
    }

    // MARK: - Icon

    private func applyIcon(for status: AppState.ConnectionStatus,
                            wifiName: String?,
                            isVPNActive: Bool) {
        guard let button = statusItem.button else { return }

        guard let output = StatusIconRenderer.render(
            for: status,
            wifiName: wifiName,
            isVPNActive: isVPNActive
        ) else { return }

        button.toolTip = output.toolTip
        button.setAccessibilityLabel(output.accessibilityLabel)

        if let label = output.attributedLabel {
            button.image           = nil
            button.imagePosition   = .noImage
            button.attributedTitle = label
        } else {
            let barHeight  = NSStatusBar.system.thickness
            let iconSize   = output.tintedImage.size
            let finalImage = NSImage(size: NSSize(width: barHeight, height: barHeight),
                                     flipped: false) { rect in
                let ox = (rect.width  - iconSize.width)  / 2
                let oy = (rect.height - iconSize.height) / 2
                output.tintedImage.draw(in: NSRect(x: ox, y: oy,
                                                   width: iconSize.width, height: iconSize.height))
                return true
            }
            finalImage.isTemplate  = false
            button.image           = finalImage
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition   = .imageOnly
        }
    }

    // MARK: - Popovers

    private func showCopiedTooltip(text: String) {
        let content = HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(text).font(.system(size: 13))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        StatusPopover.show(content, from: statusItem.button, autoDismissAfter: 1.5)
    }

    private func showLaunchTooltip() {
        let content = Text("\(AppInfo.appName) is running")
            .font(.system(size: 13))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        StatusPopover.show(content, from: statusItem.button, autoDismissAfter: 2.0)
    }
}

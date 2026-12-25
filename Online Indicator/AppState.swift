import AppKit

final class AppState {

    static let shared = AppState()

    private let networkMonitor = NetworkMonitor()
    private let connectivityChecker = ConnectivityChecker()
    private let speedMonitor = NetworkSpeedMonitor()

    private var refreshTimer: Timer?
    private var debounceTimer: Timer?
    private var lastWifiSSID: String?
    private var dnsLookupInFlight = false
    private var hasChecked = false

    enum ConnectionStatus {
        case connected
        case blocked
        case noNetwork
    }

    private(set) var isVPNActive: Bool = false

    /// Called when the connection status changes. Receives the new status and the
    /// current network addresses snapshot so callers don't need to re-query.
    var statusUpdateHandler: ((ConnectionStatus, IPAddressProvider.Addresses) -> Void)?
    /// Called when the VPN state changes. Receives the current addresses snapshot.
    var vpnStatusChangedHandler: ((IPAddressProvider.Addresses) -> Void)?
    /// Called on every connectivity check cycle. Receives the current addresses snapshot.
    var networkAddressesChangedHandler: ((IPAddressProvider.Addresses) -> Void)?
    /// Called after each probe cycle with per-target results and captive-portal detection.
    var probeResultHandler: ((ProbeResult) -> Void)?
    /// Called with the DNS lookup time in ms, or nil if the resolver didn't answer.
    var dnsLookupHandler: ((Double?) -> Void)?
    var speedSnapshotHandler: ((NetworkSpeedMonitor.Snapshot) -> Void)?
    var speedMeasuringChangedHandler: ((Bool) -> Void)?
    var speedResetHandler: (() -> Void)?

    var refreshInterval: TimeInterval {
        let saved = UserDefaults.standard.double(for: .refreshInterval)
        return saved == 0 ? 30 : saved
    }

    private var speedTestsEnabled: Bool { UserDefaults.standard.bool(for: .runSpeedTests, default: true) }

    // MARK: - Public Start

    func start() {

        // Listen for network interface changes (WiFi off, Ethernet unplugged)
        networkMonitor.pathChangedHandler = { [weak self] in
            guard let self else { return }
            if self.hasChecked {
                self.debouncedImmediateCheck()
            } else {
                // First path update: the monitor now knows the real state, so run the startup check.
                self.checkConnection()
            }
        }

        networkMonitor.startMonitoring()

        // After sleep the icon would show the pre-sleep status until the next path update or timer
        // tick. Debounced, since the network often changes right at wake too.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.debouncedImmediateCheck()
        }

        speedMonitor.snapshotHandler = { [weak self] snapshot in
            self?.speedSnapshotHandler?(snapshot)
        }

        speedMonitor.measuringChangedHandler = { [weak self] measuring in
            self?.speedMeasuringChangedHandler?(measuring)
        }

        lastWifiSSID = IPAddressProvider.current().wifiName

        startTimer()

        // The startup connectivity check runs on the first path update (see pathChangedHandler);
        // checking now would read the monitor before it knows the real state.

        // Short delay before speed test to avoid cold-start DNS/TCP/TLS overhead
        // skewing the first measurement lower than actual throughput.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.refreshSpeedAutomatically()
        }
    }

    // MARK: - Restart (when settings change)

    func restart() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        startTimer()
        checkConnection()
    }

    // MARK: - On-demand refresh (e.g. user clicked a speed row)

    func forceRefreshPing() {
        checkConnection()
    }

    /// User-initiated: runs even on a metered connection.
    func forceRefreshSpeed() {
        guard speedTestsEnabled else { return }
        speedMonitor.runNow()
    }

    /// Speed tests were turned off: stop any run and blank the old numbers.
    func stopSpeedTests() {
        speedMonitor.clearSpeeds()
    }

    /// For speed tests the app starts itself (launch, Wi-Fi or VPN change): skipped on a metered
    /// connection, since each run transfers about 30 MB.
    func refreshSpeedAutomatically() {
        guard !networkMonitor.isMetered else { return }
        forceRefreshSpeed()
    }

    // MARK: - Timer

    private func startTimer() {

        refreshTimer?.invalidate()

        refreshTimer = Self.commonModeTimer(interval: refreshInterval, repeats: true) { [weak self] in
            self?.checkConnection()
        }
    }

    /// Scheduled in `.common` modes so it keeps firing while the menu is open (event tracking mode).
    private static func commonModeTimer(interval: TimeInterval, repeats: Bool, block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: - Debounce for rapid network changes

    private func debouncedImmediateCheck() {

        debounceTimer?.invalidate()

        debounceTimer = Self.commonModeTimer(interval: 1.0, repeats: false) { [weak self] in
            self?.checkConnection()
        }
    }

    // MARK: - Core Logic

    private func checkConnection() {

        hasChecked = true

        // One snapshot for the synchronous handlers below; the async probe result re-reads.
        let addresses = IPAddressProvider.current()

        let ssidChanged = addresses.wifiName != lastWifiSSID
        lastWifiSSID = addresses.wifiName

        if ssidChanged {
            speedResetHandler?()
        }

        let previousVPNActive = isVPNActive
        isVPNActive = addresses.isVPNActive
        if isVPNActive != previousVPNActive {
            vpnStatusChangedHandler?(addresses)
        }

        networkAddressesChangedHandler?(addresses)

        if !networkMonitor.isConnected {
            connectivityChecker.cancelPending()
            speedMonitor.cancel()
            statusUpdateHandler?(.noNetwork, addresses)
            return
        }

        measureDNSLookup()

        // Attempt outbound requests (delivered on the main thread)
        connectivityChecker.checkOutboundConnection { [weak self] result in
            self?.probeResultHandler?(result)
            // The probe can take up to 5 s; re-read so the icon doesn't show a stale SSID/VPN state.
            self?.statusUpdateHandler?(result.reachable ? .connected : .blocked, IPAddressProvider.current())
            if let ms = result.latencyMs {
                self?.speedMonitor.updatePing(ms)
            }
            if ssidChanged && result.reachable {
                self?.refreshSpeedAutomatically()
            }
        }
    }

    /// Skipped while a previous lookup is still pending, so a dead resolver can't pile up threads.
    private func measureDNSLookup() {
        guard !dnsLookupInFlight else { return }
        dnsLookupInFlight = true
        ConnectivityChecker.measureDNSLookup { [weak self] ms in
            DispatchQueue.main.async {
                self?.dnsLookupInFlight = false
                self?.dnsLookupHandler?(ms)
            }
        }
    }
}

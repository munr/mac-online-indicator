import os
import AppKit

final class AppState {

    static let shared = AppState()

    private let networkMonitor: NetworkMonitor
    private let connectivityChecker: ConnectivityChecker
    private let speedMonitor: NetworkSpeedMonitor
    private let defaults: UserDefaults
    private let readAddresses: () -> IPAddressProvider.Addresses
    private let lookUpDNS: (@escaping (Double?) -> Void) -> Void

    /// Everything that touches the system or the network is injectable so tests can drive the flow.
    init(networkMonitor: NetworkMonitor = NetworkMonitor(),
         connectivityChecker: ConnectivityChecker = ConnectivityChecker(),
         speedMonitor: NetworkSpeedMonitor = NetworkSpeedMonitor(),
         defaults: UserDefaults = .standard,
         readAddresses: (() -> IPAddressProvider.Addresses)? = nil,
         lookUpDNS: ((@escaping (Double?) -> Void) -> Void)? = nil) {
        self.networkMonitor      = networkMonitor
        self.connectivityChecker = connectivityChecker
        self.speedMonitor        = speedMonitor
        self.defaults            = defaults
        // Resolved here, not as default arguments: those are evaluated outside the main actor.
        self.readAddresses       = readAddresses ?? { IPAddressProvider.current() }
        self.lookUpDNS           = lookUpDNS ?? { ConnectivityChecker.measureDNSLookup(completion: $0) }

        speedMonitor.snapshotHandler = { [weak self] snapshot in
            self?.speedSnapshotHandler?(snapshot)
        }
        speedMonitor.stageChangedHandler = { [weak self] stage in
            self?.speedStageChangedHandler?(stage)
        }
    }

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
    var speedStageChangedHandler: ((NetworkSpeedMonitor.Stage?) -> Void)?
    var speedResetHandler: (() -> Void)?

    var refreshInterval: TimeInterval {
        let saved = defaults.double(for: .refreshInterval)
        return saved == 0 ? 30 : saved
    }

    private var speedTestsEnabled: Bool { defaults.bool(for: .runSpeedTests, default: true) }

    /// What the menu's speed-test hint should say about tests the app would start itself.
    enum SpeedTestMode {
        case automatic
        case metered
        case offline
        case off
    }

    var speedTestMode: SpeedTestMode {
        if !speedTestsEnabled { return .off }
        if !networkMonitor.isConnected { return .offline }
        return networkMonitor.isMetered ? .metered : .automatic
    }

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
            Log.status.info("Woke from sleep; re-checking")
            self?.debouncedImmediateCheck()
        }

        lastWifiSSID = readAddresses().wifiName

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
        guard !networkMonitor.isMetered else {
            Log.speed.info("Skipped automatic speed test on a metered connection")
            return
        }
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
        let addresses = readAddresses()

        let ssidChanged = addresses.wifiName != lastWifiSSID
        lastWifiSSID = addresses.wifiName

        if ssidChanged {
            Log.status.info("Wi-Fi network changed to \(addresses.wifiName ?? "none", privacy: .private)")
            // Otherwise the next ping would bring the old network's speeds back into the menu.
            speedMonitor.reset()
            speedResetHandler?()
        }

        let previousVPNActive = isVPNActive
        isVPNActive = addresses.isVPNActive
        if isVPNActive != previousVPNActive {
            Log.status.notice("VPN \(self.isVPNActive ? "connected" : "disconnected", privacy: .public)")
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
            guard let self else { return }
            self.probeResultHandler?(result)
            // The probe can take up to 5 s; re-read so the icon doesn't show a stale SSID/VPN state.
            self.statusUpdateHandler?(result.reachable ? .connected : .blocked, self.readAddresses())
            if let ms = result.latencyMs {
                self.speedMonitor.updatePing(ms)
            }
            if ssidChanged && result.reachable {
                self.refreshSpeedAutomatically()
            }
        }
    }

    /// Skipped while a previous lookup is still pending, so a dead resolver can't pile up threads.
    private func measureDNSLookup() {
        guard !dnsLookupInFlight else { return }
        dnsLookupInFlight = true
        lookUpDNS { [weak self] ms in
            DispatchQueue.main.async {
                if ms == nil { Log.dns.notice("DNS lookup failed: the resolver didn't answer") }
                self?.dnsLookupInFlight = false
                self?.dnsLookupHandler?(ms)
            }
        }
    }
}

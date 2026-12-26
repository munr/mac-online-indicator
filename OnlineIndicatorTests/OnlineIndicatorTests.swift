import XCTest
import AppKit
@testable import Online_Indicator

// MARK: - UserDefaults.Key

final class UserDefaultsKeyTests: XCTestCase {

    private let suiteName = "com.OnlineIndicator.tests.\(UUID().uuidString)"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testStringRoundTrip() {
        defaults.set("https://example.com", for: .pingURL)
        XCTAssertEqual(defaults.string(for: .pingURL), "https://example.com")
    }

    func testDoubleRoundTrip() {
        defaults.set(120.0, for: .refreshInterval)
        XCTAssertEqual(defaults.double(for: .refreshInterval), 120.0)
    }

    func testRemoveObject() {
        defaults.set("hello", for: .pingURL)
        defaults.removeObject(for: .pingURL)
        XCTAssertNil(defaults.string(for: .pingURL))
    }

    func testRawValuesAreStable() {
        XCTAssertEqual(UserDefaults.Key.refreshInterval.rawValue, "refreshInterval")
        XCTAssertEqual(UserDefaults.Key.pingURL.rawValue,         "pingURL")
    }
}

// MARK: - ConnectivityChecker (URL validation)

final class ConnectivityCheckerURLTests: XCTestCase {

    func testDefaultTargetIsValid() {
        XCTAssertTrue(ConnectivityChecker.isValidTarget(ConnectivityChecker.defaultURLString))
    }

    func testAcceptsHTTPS() {
        XCTAssertTrue(ConnectivityChecker.isValidTarget("https://example.com/health"))
    }

    func testRejectsOtherSchemes() {
        XCTAssertFalse(ConnectivityChecker.isValidTarget("ftp://example.com"))
    }

    func testRejectsMissingSchemeHostOrEmpty() {
        XCTAssertFalse(ConnectivityChecker.isValidTarget("example.com"))
        XCTAssertFalse(ConnectivityChecker.isValidTarget("http://"))
        XCTAssertFalse(ConnectivityChecker.isValidTarget(""))
    }
}

// MARK: - Probe targets

final class ProbeTargetTests: XCTestCase {

    func testParseTargetsSplitsOnCommasAndWhitespace() {
        XCTAssertEqual(
            ConnectivityChecker.parseTargets("https://a.com, https://b.com  http://c.com"),
            ["https://a.com", "https://b.com", "http://c.com"]
        )
    }

    func testParseTargetsEmpty() {
        XCTAssertTrue(ConnectivityChecker.parseTargets("  ").isEmpty)
    }

    func testSummaryAllOK() {
        let r = ProbeResult(reachable: true, latencyMs: 20, total: 3, failedHosts: [], captivePortal: false)
        XCTAssertEqual(r.summary, "3/3 OK")
    }

    func testSummaryNamesFirstFailureAndCountsRest() {
        let r = ProbeResult(reachable: true, latencyMs: 20, total: 3, failedHosts: ["a.com", "b.com"], captivePortal: false)
        XCTAssertEqual(r.summary, "1/3 OK · a.com +1")
    }
}

// MARK: - ConnectionHistory

final class ConnectionHistoryTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let suiteName = "com.OnlineIndicator.tests.history.\(UUID().uuidString)"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeHistory() -> ConnectionHistory { ConnectionHistory(defaults: defaults) }

    /// Records one outage of `minutes` starting `offset` seconds after t0.
    private func addOutage(_ h: ConnectionHistory, at offset: TimeInterval, minutes: Double = 1) {
        h.record(.blocked, at: t0.addingTimeInterval(offset))
        h.record(.connected, at: t0.addingTimeInterval(offset + minutes * 60))
    }

    func testNoOutageYet() {
        let h = makeHistory()
        h.record(.connected, at: t0)
        XCTAssertNil(h.summary())
    }

    func testOngoingOutageThenRecovery() {
        let h = makeHistory()
        h.record(.connected, at: t0)
        h.record(.blocked, at: t0.addingTimeInterval(60))
        XCTAssertTrue(h.summary()?.hasPrefix("Since") == true)
        h.record(.noNetwork, at: t0.addingTimeInterval(90))          // still the same outage
        h.record(.connected, at: t0.addingTimeInterval(60 + 180))
        XCTAssertTrue(h.summary()?.hasSuffix("· 3 min") == true)
    }

    func testBlipsUnderMinimumAreIgnored() {
        let h = makeHistory()
        h.record(.noNetwork, at: t0)
        h.record(.connected, at: t0.addingTimeInterval(3))
        XCTAssertNil(h.summary())
        XCTAssertEqual(h.outages, [])
    }

    func testDurationFormatting() {
        XCTAssertEqual(ConnectionHistory.duration(45), "45 s")
        XCTAssertEqual(ConnectionHistory.duration(180), "3 min")
        XCTAssertEqual(ConnectionHistory.duration(3900), "1 h 5 min")
    }

    func testOutagesSurviveARelaunchNewestFirst() {
        let h = makeHistory()
        addOutage(h, at: 0)
        addOutage(h, at: 1000, minutes: 2)
        let reloaded = makeHistory()
        XCTAssertEqual(reloaded.outages, h.outages)
        XCTAssertEqual(reloaded.outages.first?.duration, 120)
    }

    func testDescribeSaysTodayYesterdayOrAShortDate() {
        let calendar = Calendar.current
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12))!
        let outage = Outage(start: start, end: start.addingTimeInterval(25))
        func text(daysLater days: Int) -> String {
            ConnectionHistory.describe(outage, now: calendar.date(byAdding: .day, value: days, to: start)!)
        }
        let today = text(daysLater: 0)
        XCTAssertTrue(today.hasSuffix(" · 25 s"))
        XCTAssertEqual(text(daysLater: 1), "Yesterday \(today)")
        let older = text(daysLater: 2)
        XCTAssertTrue(older.hasSuffix(" \(today)"))
        XCTAssertTrue(older.contains("14"))
        XCTAssertFalse(older.contains("2026"))
    }

    func testKeepsOnlyTheMostRecent() {
        let h = makeHistory()
        for i in 0..<(ConnectionHistory.maxOutages + 5) { addOutage(h, at: TimeInterval(i) * 1000) }
        XCTAssertEqual(h.outages.count, ConnectionHistory.maxOutages)
        XCTAssertEqual(makeHistory().outages.count, ConnectionHistory.maxOutages)
        XCTAssertEqual(h.outages.first?.start, t0.addingTimeInterval(TimeInterval(ConnectionHistory.maxOutages + 4) * 1000))
    }

    func testClearEmptiesTheSavedList() {
        let h = makeHistory()
        addOutage(h, at: 0)
        h.clear()
        XCTAssertEqual(h.outages, [])
        XCTAssertEqual(makeHistory().outages, [])
        XCTAssertNil(h.summary())
    }

    func testSummaryCountsTodaysOutages() {
        let h = makeHistory()
        addOutage(h, at: 0)
        addOutage(h, at: 600)
        XCTAssertTrue(h.summary(now: t0.addingTimeInterval(700))?.hasSuffix("(2 today)") == true)
        XCTAssertFalse(h.summary(now: t0.addingTimeInterval(86_400 * 3))?.contains("today") == true)
    }
}

// MARK: - IPAddressProvider

final class IPv6PreferenceTests: XCTestCase {

    func testPrefersGlobalOverLinkLocal() {
        XCTAssertEqual(IPAddressProvider.preferredIPv6(from: ["fe80::1", "fd7b::2", "2001:db8::3"]), "fd7b::2")
    }

    func testFallsBackToLinkLocal() {
        XCTAssertEqual(IPAddressProvider.preferredIPv6(from: ["FE80::1"]), "FE80::1")
    }

    func testNoAddresses() {
        XCTAssertNil(IPAddressProvider.preferredIPv6(from: []))
    }
}

final class CandidateInterfaceTests: XCTestCase {

    func testPrimaryInterfaceWinsOverOthers() {
        XCTAssertEqual(IPAddressProvider.candidateInterfaces(from: ["lo0", "en0", "en5"], primary: "en5"), ["en5"])
    }

    func testTunnelPrimaryFallsBackToAllRealInterfaces() {
        XCTAssertEqual(IPAddressProvider.candidateInterfaces(from: ["lo0", "en0", "utun3", "en5"], primary: "utun3"), ["en0", "en5"])
    }

    func testNoPrimaryKeepsAllRealInterfaces() {
        XCTAssertEqual(IPAddressProvider.candidateInterfaces(from: ["lo0", "awdl0", "bridge0", "en0"], primary: nil), ["awdl0", "en0"])
    }
}

final class GatewayTests: XCTestCase {

    private let services: [[String: Any]] = [
        ["InterfaceName": "utun7", "Router": "192.168.6.2"],
        ["InterfaceName": "en0", "Router": "172.20.10.1"],
    ]

    private func gateway(_ interface: String?, primary: String?) -> String? {
        IPAddressProvider.gateway(for: interface, primary: primary, primaryRouter: "192.168.6.2", services: services)
    }

    func testVPNPrimaryShowsTheRouterOfTheShownInterface() {
        XCTAssertEqual(gateway("en0", primary: "utun7"), "172.20.10.1")
    }

    func testPrimaryInterfaceOrNoIPv4UsesThePrimaryRouter() {
        XCTAssertEqual(gateway("en5", primary: "en5"), "192.168.6.2")
        XCTAssertEqual(gateway(nil, primary: "utun7"), "192.168.6.2")
    }

    func testUnknownRouterIsNotReplacedByTheTunnels() {
        XCTAssertNil(gateway("en5", primary: "utun7"))
    }
}

final class ConnectivityPresenceTests: XCTestCase {

    func testNothingMeansNoConnectivity() {
        XCTAssertFalse(IPAddressProvider.hasConnectivity(.init()))
        XCTAssertFalse(IPAddressProvider.hasConnectivity(.init(ipv6: "fe80::1")))
    }

    func testIPv4WifiOrGlobalIPv6Count() {
        XCTAssertTrue(IPAddressProvider.hasConnectivity(.init(ipv4: "10.0.0.2")))
        XCTAssertTrue(IPAddressProvider.hasConnectivity(.init(wifiName: "Home")))
        XCTAssertTrue(IPAddressProvider.hasConnectivity(.init(ipv6: "2001:db8::3")))
    }
}

// MARK: - Network stub

/// Answers every request from `replies`, keyed by host. Hosts with no reply get a 599.
final class StubURLProtocol: URLProtocol {

    struct Reply { var status = 200; var body = "" }

    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    nonisolated(unsafe) static var requestCount = 0
    /// Paths in the order requests started, e.g. ["/__down", "/__up"].
    nonisolated(unsafe) static var requestedPaths: [String] = []

    static func reset() { replies = [:]; requestCount = 0; requestedPaths = [] }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        Self.requestedPaths.append(request.url?.path ?? "")
        let reply = Self.replies[request.url?.host ?? ""] ?? Reply(status: 599)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - ConnectivityChecker (probing)

final class ConnectivityProbeTests: XCTestCase {

    override func setUp() { super.setUp(); StubURLProtocol.reset() }

    private func probe(_ targets: [String], file: StaticString = #filePath, line: UInt = #line) -> ProbeResult? {
        let checker = ConnectivityChecker(session: StubURLProtocol.session())
        let done = expectation(description: "probe")
        var result: ProbeResult?
        checker.checkOutboundConnection(targets: targets) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return result
    }

    func testDefaultProbeWithSuccessBodyIsReachable() {
        StubURLProtocol.replies["captive.apple.com"] = .init(body: "<HTML><BODY>Success</BODY></HTML>")
        let r = probe([ConnectivityChecker.defaultURLString])
        XCTAssertEqual(r?.reachable, true)
        XCTAssertEqual(r?.captivePortal, false)
    }

    func testDefaultProbeWithoutSuccessBodyIsACaptivePortal() {
        StubURLProtocol.replies["captive.apple.com"] = .init(body: "<html>Please log in</html>")
        let r = probe([ConnectivityChecker.defaultURLString])
        XCTAssertEqual(r?.reachable, false)
        XCTAssertEqual(r?.captivePortal, true)
        XCTAssertEqual(r?.failedHosts, ["captive.apple.com"])
    }

    func testAppleProbeIsCheckedForSuccessInAnyURLForm() {
        StubURLProtocol.replies["captive.apple.com"] = .init(body: "<html>Please log in</html>")
        for target in ["http://captive.apple.com/", "https://captive.apple.com", "http://captive.apple.com/hotspot-detect.html"] {
            let r = probe([target])
            XCTAssertEqual(r?.reachable, false, target)
            XCTAssertEqual(r?.captivePortal, true, target)
        }
    }

    func testReachableWhenAnyTargetAnswersAndFailuresAreNamed() {
        StubURLProtocol.replies["ok.example"] = .init(status: 204)
        StubURLProtocol.replies["down.example"] = .init(status: 500)
        let r = probe(["https://ok.example", "https://down.example"])
        XCTAssertEqual(r?.reachable, true)
        XCTAssertEqual(r?.failedHosts, ["down.example"])
        XCTAssertEqual(r?.summary, "1/2 OK · down.example")
    }

    func testBlockedWhenEveryTargetFails() {
        let r = probe(["https://a.example", "https://b.example"])
        XCTAssertEqual(r?.reachable, false)
        XCTAssertEqual(r?.failedHosts.count, 2)
    }

    func testCancelPendingSuppressesTheCompletion() {
        StubURLProtocol.replies["ok.example"] = .init()
        let checker = ConnectivityChecker(session: StubURLProtocol.session())
        let never = expectation(description: "completion must not run")
        never.isInverted = true
        checker.checkOutboundConnection(targets: ["https://ok.example"]) { _ in never.fulfill() }
        checker.cancelPending()
        wait(for: [never], timeout: 0.5)
    }
}

// MARK: - CachedFetcher

@MainActor
final class CachedFetcherTests: XCTestCase {

    private var clock = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() { super.setUp(); StubURLProtocol.reset() }

    private func makeFetcher() -> CachedFetcher {
        CachedFetcher(url: URL(string: "https://ip.example")!,
                      session: StubURLProtocol.session(),
                      now: { [unowned self] in self.clock }) { data in
            String(data: data, encoding: .utf8)
        }
    }

    private func fetch(_ fetcher: CachedFetcher) -> String? {
        let done = expectation(description: "fetch")
        var value: String?
        fetcher.fetch { value = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return value
    }

    func testCachesWithinTTLAndRefetchesAfter() {
        StubURLProtocol.replies["ip.example"] = .init(body: "203.0.113.7")
        let fetcher = makeFetcher()

        XCTAssertEqual(fetch(fetcher), "203.0.113.7")
        clock.addTimeInterval(59)
        XCTAssertEqual(fetch(fetcher), "203.0.113.7")
        XCTAssertEqual(StubURLProtocol.requestCount, 1)

        clock.addTimeInterval(2)
        XCTAssertEqual(fetch(fetcher), "203.0.113.7")
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
    }

    func testNon200IsNilAndNotCached() {
        StubURLProtocol.replies["ip.example"] = .init(status: 429, body: "rate limited")
        let fetcher = makeFetcher()

        XCTAssertNil(fetch(fetcher))
        StubURLProtocol.replies["ip.example"] = .init(body: "203.0.113.7")
        XCTAssertEqual(fetch(fetcher), "203.0.113.7")
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
    }

    func testInvalidateCacheForcesARefetch() {
        StubURLProtocol.replies["ip.example"] = .init(body: "203.0.113.7")
        let fetcher = makeFetcher()

        _ = fetch(fetcher)
        fetcher.invalidateCache()
        _ = fetch(fetcher)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
    }
}

// MARK: - StatusChangeTracker

final class StatusChangeTrackerTests: XCTestCase {

    func testFirstStatusIsABaseline() {
        var t = StatusChangeTracker()
        XCTAssertFalse(t.isChange(to: .noNetwork))
    }

    func testRepeatedStatusIsNotAChange() {
        var t = StatusChangeTracker()
        _ = t.isChange(to: .connected)
        XCTAssertFalse(t.isChange(to: .connected))
    }

    func testRealChangesAreReportedEachTime() {
        var t = StatusChangeTracker()
        _ = t.isChange(to: .noNetwork)
        _ = t.isChange(to: .noNetwork)
        XCTAssertTrue(t.isChange(to: .connected))
        XCTAssertFalse(t.isChange(to: .blocked))   // first offline result: unconfirmed
        XCTAssertTrue(t.isChange(to: .blocked))    // second agrees: confirmed
        XCTAssertFalse(t.isChange(to: .blocked))
        XCTAssertTrue(t.isChange(to: .connected))  // back online counts at once
    }

    func testSingleOfflineBlipIsIgnored() {
        var t = StatusChangeTracker()
        _ = t.isChange(to: .connected)
        XCTAssertFalse(t.isChange(to: .noNetwork))  // e.g. switching Wi-Fi networks
        XCTAssertFalse(t.isChange(to: .connected))
        XCTAssertFalse(t.isChange(to: .blocked))    // one failed probe
        XCTAssertFalse(t.isChange(to: .connected))
    }

    func testUnconfirmedOfflineLaunchIsNotABaseline() {
        var t = StatusChangeTracker()
        XCTAssertFalse(t.isChange(to: .blocked))    // launch race
        XCTAssertFalse(t.isChange(to: .connected))  // so no "Back online"
    }
}

// MARK: - Icon sets

final class IconSetTests: XCTestCase {

    func testEverySymbolExists() {
        for set in iconSets {
            for symbol in [set.connectedSymbol, set.blockedSymbol, set.noNetworkSymbol] {
                XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "\(set.name): \(symbol)")
            }
        }
    }

    /// Colour alone can't tell the states apart for colour-blind users, so each needs its own shape.
    func testEachStateHasItsOwnSymbol() {
        for set in iconSets {
            XCTAssertEqual(Set([set.connectedSymbol, set.blockedSymbol, set.noNetworkSymbol]).count, 3, set.name)
        }
        let d = IconPreferences.self
        XCTAssertEqual(Set([.connected, .blocked, .noNetwork].map { d.defaultSlot(for: $0).symbolName }).count, 3)
    }

    func testRetiredSetsMigrateToCurrentSets() {
        XCTAssertEqual(IconPreferences.migratedSymbols(for: ["wifi", "wifi", "wifi.slash"]),
                       ["wifi", "wifi.exclamationmark", "wifi.slash"])
        XCTAssertNil(IconPreferences.migratedSymbols(for: ["wifi", "wifi.exclamationmark", "wifi.slash"]))
        XCTAssertNil(IconPreferences.migratedSymbols(for: ["lock.open.fill", "lock.fill", "lock.slash"]))

        // Every migration target must be a set that exists today, or the picker shows "Custom".
        let current = iconSets.map { [$0.connectedSymbol, $0.blockedSymbol, $0.noNetworkSymbol] }
        for old in [["wifi", "wifi", "wifi.slash"], ["bolt.fill", "bolt.fill", "bolt.slash"],
                    ["globe", "globe", "wifi.slash"], ["circle.fill", "circle.fill", "circle.fill"],
                    ["cloud.fill", "cloud", "cloud.fill"], ["heart.fill", "heart.fill", "heart.slash"],
                    ["flag.fill", "flag.fill", "flag.slash"]] {
            let new = IconPreferences.migratedSymbols(for: old)
            XCTAssertNotNil(new, "\(old)")
            XCTAssertTrue(current.contains(new ?? []), "\(old)")
        }
    }
}

// MARK: - AppState (check flow)

final class AppStateTests: XCTestCase {

    private let suiteName = "com.OnlineIndicator.tests.appstate.\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private var monitor: NetworkMonitor!
    private var addresses = IPAddressProvider.Addresses()

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        StubURLProtocol.replies["captive.apple.com"] = .init(body: "Success")
        StubURLProtocol.replies["speed.cloudflare.com"] = .init()
        defaults = UserDefaults(suiteName: suiteName)!
        monitor = NetworkMonitor()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeState() -> AppState {
        AppState(networkMonitor: monitor,
                 connectivityChecker: ConnectivityChecker(session: StubURLProtocol.session(),
                                                          targets: { [ConnectivityChecker.defaultURLString] }),
                 speedMonitor: NetworkSpeedMonitor(session: StubURLProtocol.session()),
                 defaults: defaults,
                 readAddresses: { [unowned self] in self.addresses },
                 lookUpDNS: { $0(12) })
    }

    /// Runs one connectivity check and returns the status it reports.
    private func check(_ state: AppState) -> AppState.ConnectionStatus? {
        let done = expectation(description: "status")
        var status: AppState.ConnectionStatus?
        state.statusUpdateHandler = { s, _ in status = s; done.fulfill() }
        state.forceRefreshPing()
        wait(for: [done], timeout: 5)
        state.statusUpdateHandler = nil
        return status
    }

    /// Runs `start`, then waits until a speed test it triggered has finished.
    private func waitForSpeedTest(_ state: AppState, after start: () -> Void) {
        let done = expectation(description: "speed test")
        state.speedStageChangedHandler = { if $0 == nil { done.fulfill() } }
        start()
        wait(for: [done], timeout: 5)
        state.speedStageChangedHandler = nil
    }

    private var speedTestPaths: [String] { StubURLProtocol.requestedPaths.filter { $0.hasPrefix("/__") } }

    func testNoNetworkReportsNoNetworkWithoutProbing() {
        monitor.apply(isConnected: false, isMetered: false)
        XCTAssertEqual(check(makeState()), .noNetwork)
        XCTAssertEqual(StubURLProtocol.requestCount, 0)
    }

    func testProbeResultMapsToConnectedOrBlocked() {
        monitor.apply(isConnected: true, isMetered: false)
        let state = makeState()
        XCTAssertEqual(check(state), .connected)
        StubURLProtocol.replies["captive.apple.com"] = nil
        XCTAssertEqual(check(state), .blocked)
    }

    func testNewWiFiNetworkResetsSpeedsThenRunsDownloadBeforeUpload() {
        monitor.apply(isConnected: true, isMetered: false)
        addresses.wifiName = "Home"
        let state = makeState()
        var resets = 0
        var last: NetworkSpeedMonitor.Snapshot?
        state.speedResetHandler = { resets += 1 }
        state.speedSnapshotHandler = { last = $0 }

        waitForSpeedTest(state) { XCTAssertEqual(check(state), .connected) }

        XCTAssertEqual(resets, 1)
        XCTAssertEqual(speedTestPaths, ["/__down", "/__up"])
        XCTAssertNotNil(last?.downloadMbps)
        XCTAssertNotNil(last?.uploadMbps)
    }

    func testMeteredSkipsAutomaticSpeedTestButNotAUserTap() {
        monitor.apply(isConnected: true, isMetered: true)
        addresses.wifiName = "iPhone"
        let state = makeState()

        XCTAssertEqual(check(state), .connected)
        XCTAssertEqual(speedTestPaths, [])
        guard case .metered = state.speedTestMode else { return XCTFail("\(state.speedTestMode)") }

        waitForSpeedTest(state) { state.forceRefreshSpeed() }
        XCTAssertEqual(speedTestPaths, ["/__down", "/__up"])
    }

    func testSpeedTestsSettingOffMeansNoSpeedTest() {
        defaults.set(false, for: .runSpeedTests)
        makeState().forceRefreshSpeed()
        XCTAssertEqual(speedTestPaths, [])
    }

    func testTurningSpeedTestsOffBlanksTheSpeeds() {
        let state = makeState()
        var last: NetworkSpeedMonitor.Snapshot?
        state.speedSnapshotHandler = { last = $0 }
        waitForSpeedTest(state) { state.forceRefreshSpeed() }
        XCTAssertNotNil(last?.downloadMbps)

        state.stopSpeedTests()
        XCTAssertNil(last?.downloadMbps)
        XCTAssertNil(last?.uploadMbps)
    }

    func testSpeedTestReportsDownloadThenUploadWithTheDownloadResult() {
        let state = makeState()
        var stages: [NetworkSpeedMonitor.Stage?] = []
        var last: NetworkSpeedMonitor.Snapshot?
        let done = expectation(description: "speed test")
        state.speedStageChangedHandler = { stages.append($0) }
        state.speedSnapshotHandler = { last = $0; done.fulfill() }
        state.forceRefreshSpeed()
        wait(for: [done], timeout: 5)
        XCTAssertNotNil(last?.downloadMbps)
        XCTAssertEqual(stages, [.download, .upload(download: last?.downloadMbps), nil])
    }

    func testCancellingDuringUploadClearsBothSpeeds() {
        let state = makeState()
        var last: NetworkSpeedMonitor.Snapshot?
        var sawDownload = false
        let done = expectation(description: "cancelled")
        state.speedSnapshotHandler = { last = $0 }
        state.speedStageChangedHandler = { stage in
            if case .upload(let download) = stage {
                sawDownload = download != nil
                DispatchQueue.main.async { state.stopSpeedTests() }
            } else if stage == nil {
                DispatchQueue.main.async { done.fulfill() }  // after the final snapshot
            }
        }
        state.forceRefreshSpeed()
        wait(for: [done], timeout: 5)
        XCTAssertTrue(sawDownload)
        XCTAssertNotNil(last)
        XCTAssertNil(last?.downloadMbps)
        XCTAssertNil(last?.uploadMbps)
    }

    func testVPNChangeIsReportedOnce() {
        monitor.apply(isConnected: false, isMetered: false)
        addresses.isVPNActive = true
        let state = makeState()
        var changes = 0
        state.vpnStatusChangedHandler = { _ in changes += 1 }
        _ = check(state)
        _ = check(state)
        XCTAssertEqual(changes, 1)
    }
}

// MARK: - DiagnosticsReport

final class DiagnosticsReportTests: XCTestCase {

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testFullReport() {
        let input = DiagnosticsReport.Input(
            appVersion: "v1.7.0",
            osVersion: "macOS Version 26.2",
            generated: date("2026-12-24T19:00:00Z"),
            status: .blocked,
            isVPNActive: true,
            probe: ProbeResult(reachable: false, latencyMs: nil, total: 2,
                               failedHosts: ["captive.apple.com", "example.com"], captivePortal: true),
            dnsLookupMs: .some(12.4),
            gateway: "192.168.1.1",
            dnsServers: ["1.1.1.1", "8.8.8.8"],
            speed: .init(downloadMbps: 512.34, uploadMbps: 40.06, pingMs: 23.4),
            outages: [Outage(start: date("2026-12-24T18:00:00Z"), end: date("2026-12-24T18:03:00Z"))]
        )
        XCTAssertEqual(DiagnosticsReport.text(input), """
            Online Indicator v1.7.0 on macOS Version 26.2
            Generated: 2026-12-24T19:00:00Z

            Status: blocked (network present, no internet)
            VPN: on
            Probes: 0/2 OK · captive.apple.com +1
            Captive portal: yes
            DNS lookup: 12 ms
            Gateway: 192.168.1.1
            DNS servers: 1.1.1.1, 8.8.8.8
            Latency: 23 ms
            Download: 512.3 Mbps
            Upload: 40.1 Mbps

            Recent outages:
              2026-12-24T18:00:00Z · 3 min
            """)
    }

    func testMissingValuesAndFailedDNS() {
        let input = DiagnosticsReport.Input(
            appVersion: "v1.7.0", osVersion: "macOS", generated: date("2026-12-24T19:00:00Z"),
            status: .connected, isVPNActive: false, probe: nil, dnsLookupMs: .some(nil),
            gateway: nil, dnsServers: [], speed: .init(), outages: [])
        let text = DiagnosticsReport.text(input)
        XCTAssertTrue(text.contains("DNS lookup: failed"))
        XCTAssertTrue(text.contains("Gateway: —"))
        XCTAssertTrue(text.contains("Download: —"))
        XCTAssertTrue(text.hasSuffix("Recent outages: none"))
    }

    func testListsOnlyTheMostRecentOutages() {
        let outages = (0..<8).map { i in
            Outage(start: Date(timeIntervalSince1970: Double(i) * 1000), end: Date(timeIntervalSince1970: Double(i) * 1000 + 60))
        }
        let input = DiagnosticsReport.Input(
            appVersion: "", osVersion: "", generated: Date(), status: .connected, isVPNActive: false,
            probe: nil, dnsLookupMs: nil, gateway: nil, dnsServers: [], speed: .init(), outages: outages)
        let listed = DiagnosticsReport.text(input).split(separator: "\n").filter { $0.hasPrefix("  ") }
        XCTAssertEqual(listed.count, DiagnosticsReport.maxOutages)
    }
}

// MARK: - NetworkSpeedMonitor (ping history)

final class PingHistoryTests: XCTestCase {

    func testKeepsTheMostRecentPingsOldestFirst() {
        let monitor = NetworkSpeedMonitor(session: StubURLProtocol.session())
        for ms in 1...25 { monitor.updatePing(Double(ms)) }
        XCTAssertEqual(monitor.snapshot.pingHistory.count, NetworkSpeedMonitor.pingHistoryLength)
        XCTAssertEqual(monitor.snapshot.pingHistory.first, 6)
        XCTAssertEqual(monitor.snapshot.pingHistory.last, 25)
    }

    func testResetForgetsTheOldNetwork() {
        let monitor = NetworkSpeedMonitor(session: StubURLProtocol.session())
        monitor.updatePing(20)
        monitor.reset()
        XCTAssertNil(monitor.snapshot.pingMs)
        XCTAssertEqual(monitor.snapshot.pingHistory, [])
    }
}

// MARK: - Menu views

final class MenuViewTests: XCTestCase {

    /// Puts `view` in a window, so clicks go through the same coordinate conversions as in the menu.
    private func host(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()
        return window
    }

    private func click(at point: NSPoint, in window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testClickingTheExternalIPCopiesItAndElsewhereOpensWiFiSettings() {
        let hero = MenuHeroHeaderView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        hero.updateISP("Charter")
        hero.updateExternalIP("203.0.113.9")
        let window = host(hero)
        var copies = 0, opens = 0
        hero.onCopyExternalIP = { copies += 1 }
        hero.onOpenWiFiSettings = { opens += 1 }

        let ip = hero.extIPLabel.convert(hero.extIPLabel.bounds, to: nil)
        hero.mouseDown(with: click(at: NSPoint(x: ip.midX, y: ip.midY), in: window))
        XCTAssertEqual([copies, opens], [1, 0])

        hero.mouseDown(with: click(at: NSPoint(x: 40, y: 50), in: window))
        XCTAssertEqual([copies, opens], [1, 1])
    }

    func testHeroReadsStatusVPNAndAddressAloud() {
        let hero = MenuHeroHeaderView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        hero.updateNetwork(name: "Home")
        hero.updateStatus(.blocked)
        XCTAssertEqual(hero.accessibilityLabel(), "Home, No internet access")
        hero.updateStatus(.connected)
        hero.updateVPN(active: true)
        hero.updateISP("Charter")
        hero.updateExternalIP("203.0.113.9")
        XCTAssertEqual(hero.accessibilityLabel(), "Home, Connected, VPN active, Charter, external IP 203.0.113.9")
    }

    func testOnlyRowsWithSomethingToCopyAreInteractive() {
        let row = MenuInfoRowView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        row.configure(label: "Probes", value: "1/1 OK", available: true)
        XCTAssertFalse(row.isInteractive)
        row.onCopy = {}
        XCTAssertTrue(row.isInteractive)
        row.configure(label: "Gateway", value: menuUnavailable, available: false)
        XCTAssertFalse(row.isInteractive)
    }

    func testStatsBarColumnsAreAllFullHeight() {
        let bar = MenuStatsBarView(frame: NSRect(x: 0, y: 0, width: MenuLayout.menuWidth, height: 68))
        bar.updateSpeed(download: 55.3, upload: 22)
        bar.layoutSubtreeIfNeeded()
        let heights = bar.subviews.compactMap { $0 as? NSStackView }.map(\.frame.height)
        XCTAssertEqual(heights.count, 3)
        XCTAssertGreaterThan(heights.min() ?? 0, 30, "A squashed column hides its header and value")
    }

    func testOnlyTheSpeedBeingMeasuredAnimates() {
        let bar = MenuStatsBarView(frame: NSRect(x: 0, y: 0, width: MenuLayout.menuWidth, height: 68))
        var active: [Bool] { bar.subviews.compactMap { $0 as? SpeedActivityView }.map(\.isActive) }
        XCTAssertEqual(active, [false, false])
        bar.setStage(.download)
        XCTAssertEqual(active, [true, false])
        bar.setStage(.upload(download: 55.3))
        XCTAssertEqual(active, [false, true])
        XCTAssertTrue(bar.accessibilityLabel()?.contains("download 55.3 Mbps") ?? false)
        bar.setStage(nil)
        XCTAssertEqual(active, [false, false])
    }

    func testSpeedHintExplainsEmptySpeeds() {
        func hint(_ mode: AppState.SpeedTestMode, measuring: Bool = false, speeds: Bool = false) -> String {
            MenuStatsBarView.speedHint(mode, isMeasuring: measuring, hasSpeeds: speeds)
        }
        XCTAssertEqual(hint(.automatic), "Click to test")
        XCTAssertEqual(hint(.metered), "Paused to save data · Click to test")
        XCTAssertEqual(hint(.metered, measuring: true), "Testing…")
        XCTAssertEqual(hint(.metered, speeds: true), "Click to test again")
        XCTAssertEqual(hint(.off), "Speed tests are off")
        XCTAssertEqual(hint(.offline), "")
    }
}

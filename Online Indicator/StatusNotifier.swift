import UserNotifications

/// Posts a local notification when connectivity or VPN state changes.
/// Opt-in via `UserDefaults.Key.notifyOnStatusChange`.
enum StatusNotifier {

    static var isEnabled: Bool { UserDefaults.standard.bool(for: .notifyOnStatusChange) }

    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func statusChanged(to status: AppState.ConnectionStatus) {
        switch status {
        case .connected: post("Back online", "Internet connection restored.")
        case .blocked:   post("No internet access", "Connected to a network, but outbound requests are failing.")
        case .noNetwork: post("Network lost", "No network connection.")
        }
    }

    static func vpnDropped() {
        post("VPN disconnected", "Your traffic is no longer going through the VPN.")
    }

    private static func post(_ title: String, _ body: String) {
        guard isEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body  = body
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }
}

/// Tells real status changes from repeats and blips. Going online counts at once; going offline
/// only once two results in a row agree, so one failed probe or a Wi-Fi switch doesn't notify.
/// The first confirmed status after launch is a baseline, not a change.
struct StatusChangeTracker {

    private var confirmed: AppState.ConnectionStatus?
    private var last: AppState.ConnectionStatus?

    mutating func isChange(to status: AppState.ConnectionStatus) -> Bool {
        defer { last = status }
        guard status == .connected || status == last else { return false }
        defer { confirmed = status }
        return confirmed != nil && confirmed != status
    }
}

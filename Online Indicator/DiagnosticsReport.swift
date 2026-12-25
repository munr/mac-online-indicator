import Foundation

/// Plain-text summary for bug reports and IT tickets ("Copy Diagnostics" in the menu).
/// Leaves out the external IP, internal IPs and the Wi-Fi name, since the text is meant to be pasted to others.
enum DiagnosticsReport {

    struct Input {
        var appVersion: String
        var osVersion: String
        var generated: Date
        var status: AppState.ConnectionStatus
        var isVPNActive: Bool
        var probe: ProbeResult?
        /// nil: not measured yet; .some(nil): the resolver didn't answer; .some(ms): lookup time.
        var dnsLookupMs: Double??
        var gateway: String?
        var dnsServers: [String]
        var speed: NetworkSpeedMonitor.Snapshot
        var outages: [Outage]
    }

    static let maxOutages = 5

    static func text(_ i: Input) -> String {
        let none = "—"
        let dns: String
        switch i.dnsLookupMs {
        case .none:                dns = none
        case .some(.none):         dns = "failed"
        case .some(.some(let ms)): dns = "\(Int(ms.rounded())) ms"
        }

        var lines = [
            "Online Indicator \(i.appVersion) on \(i.osVersion)",
            "Generated: \(timestamp(i.generated))",
            "",
            "Status: \(statusText(i.status))",
            "VPN: \(i.isVPNActive ? "on" : "off")",
            "Probes: \(i.probe?.summary ?? none)",
            "Captive portal: \(i.probe.map { $0.captivePortal ? "yes" : "no" } ?? none)",
            "DNS lookup: \(dns)",
            "Gateway: \(i.gateway ?? none)",
            "DNS servers: \(i.dnsServers.isEmpty ? none : i.dnsServers.joined(separator: ", "))",
            "Latency: \(i.speed.pingMs.map { "\(Int($0.rounded())) ms" } ?? none)",
            "Download: \(i.speed.downloadMbps.map { mbps($0) } ?? none)",
            "Upload: \(i.speed.uploadMbps.map { mbps($0) } ?? none)",
            "",
        ]
        if i.outages.isEmpty {
            lines.append("Recent outages: none")
        } else {
            lines.append("Recent outages:")
            lines += i.outages.prefix(maxOutages).map {
                "  \(timestamp($0.start)) · \(ConnectionHistory.duration($0.duration))"
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func statusText(_ status: AppState.ConnectionStatus) -> String {
        switch status {
        case .connected: return "connected"
        case .blocked:   return "blocked (network present, no internet)"
        case .noNetwork: return "no network"
        }
    }

    private static func mbps(_ value: Double) -> String { String(format: "%.1f Mbps", value) }

    /// UTC and ISO 8601, so the text reads the same whoever receives it.
    private static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

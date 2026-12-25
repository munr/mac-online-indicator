import os

/// Unified-log channels, so users can send what happened with:
/// `log show --last 1h --predicate 'subsystem == "com.munr.onlineindicator"' --info`
/// IP addresses, SSIDs and probe hosts are logged as private and appear redacted.
enum Log {
    private static let subsystem = "com.munr.onlineindicator"

    static let status = Logger(subsystem: subsystem, category: "status")
    static let probe  = Logger(subsystem: subsystem, category: "probe")
    static let speed  = Logger(subsystem: subsystem, category: "speed")
    static let dns    = Logger(subsystem: subsystem, category: "dns")
}

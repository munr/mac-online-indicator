import Foundation

/// A stretch where the status wasn't `.connected`.
struct Outage: Equatable {
    let start: Date
    let end: Date
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

/// Remembers recent outages, newest first, across launches.
final class ConnectionHistory {

    static let shared = ConnectionHistory()

    /// Outages shorter than this are ignored: they're usually the launch race or a flapping link.
    static let minimumOutage: TimeInterval = 10
    static let maxOutages = 20

    private let defaults: UserDefaults
    private var outageStart: Date?
    private(set) var outages: [Outage]

    /// `defaults` is injectable so tests don't touch the real history.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.object(for: .outageHistory) as? [[Double]] ?? []
        outages = saved.compactMap { pair in
            guard pair.count == 2 else { return nil }
            return Outage(start: Date(timeIntervalSince1970: pair[0]), end: Date(timeIntervalSince1970: pair[1]))
        }
    }

    /// Feed every status result; repeated identical statuses are harmless.
    func record(_ status: AppState.ConnectionStatus, at date: Date = Date()) {
        if status == .connected {
            if let start = outageStart, date.timeIntervalSince(start) >= Self.minimumOutage {
                outages.insert(Outage(start: start, end: date), at: 0)
                outages = Array(outages.prefix(Self.maxOutages))
                save()
            }
            outageStart = nil
        } else if outageStart == nil {
            outageStart = date
        }
    }

    func clear() {
        outages = []
        save()
    }

    /// Menu text: "Since 14:02" while offline, "14:02 · 3 min" after recovery (with a count when
    /// there was more than one today), nil if none yet.
    func summary(now: Date = Date()) -> String? {
        if let start = outageStart { return "Since \(Self.time(start, now: now))" }
        guard let last = outages.first else { return nil }
        let today = outages.filter { Calendar.current.isDate($0.start, inSameDayAs: now) }.count
        return Self.describe(last, now: now) + (today > 1 ? " (\(today) today)" : "")
    }

    /// "14:02 · 3 min", with "Yesterday" or the date when it wasn't today.
    static func describe(_ outage: Outage, now: Date = Date()) -> String {
        "\(time(outage.start, now: now)) · \(duration(outage.duration))"
    }

    static func duration(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded())
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func save() {
        defaults.set(outages.map { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }, for: .outageHistory)
    }

    private static func time(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday \(time)" }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())) \(time)"
    }
}

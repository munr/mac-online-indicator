import AppKit

/// Three-column stats bar: DOWN | UP | LATENCY. Under the values, a hint about speed tests spans
/// the first two columns and a latency sparkline fills the third.
/// Clicking anywhere refreshes speed and ping.
final class MenuStatsBarView: MenuHoverView {

    var onRefresh: (() -> Void)?

    var speedTestMode: AppState.SpeedTestMode = .automatic {
        didSet { updateHint() }
    }

    private let downLabel     = NSTextField(labelWithString: "")
    private let upLabel       = NSTextField(labelWithString: "")
    private let pingLabel     = NSTextField(labelWithString: "")
    private let hintLabel     = NSTextField(labelWithString: "")
    private let pingSparkline = SparklineView()
    private let downActivity  = SpeedActivityView(direction: .down)
    private let upActivity    = SpeedActivityView(direction: .up)

    private var isMeasuring = false
    private var hasSpeeds   = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
        reset()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        autoresizingMask = .width

        hintLabel.font      = .systemFont(ofSize: 10)
        hintLabel.textColor = .secondaryLabelColor

        let down = makeColumn(header: "DOWN", value: downLabel)
        let up   = makeColumn(header: "UP", value: upLabel)
        let ping = makeColumn(header: "LATENCY", value: pingLabel)
        let speedDivider = makeDivider()
        let pingDivider  = makeDivider()

        [highlightView, down, up, ping, speedDivider, pingDivider, hintLabel, pingSparkline, downActivity, upActivity].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        NSLayoutConstraint.activate([
            highlightView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            highlightView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            highlightView.topAnchor.constraint(equalTo: topAnchor),
            highlightView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // Three equal columns
            down.leadingAnchor.constraint(equalTo: leadingAnchor),
            down.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 1.0 / 3.0),
            up.leadingAnchor.constraint(equalTo: down.trailingAnchor),
            up.widthAnchor.constraint(equalTo: down.widthAnchor),
            ping.leadingAnchor.constraint(equalTo: up.trailingAnchor),
            ping.trailingAnchor.constraint(equalTo: trailingAnchor),
            down.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            up.topAnchor.constraint(equalTo: down.topAnchor),
            ping.topAnchor.constraint(equalTo: down.topAnchor),

            // The first divider stops above the hint, which spans both speed columns.
            speedDivider.centerXAnchor.constraint(equalTo: down.trailingAnchor),
            speedDivider.topAnchor.constraint(equalTo: down.topAnchor, constant: 2),
            speedDivider.bottomAnchor.constraint(equalTo: down.bottomAnchor),
            speedDivider.widthAnchor.constraint(equalToConstant: 1),
            pingDivider.centerXAnchor.constraint(equalTo: up.trailingAnchor),
            pingDivider.topAnchor.constraint(equalTo: speedDivider.topAnchor),
            pingDivider.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            pingDivider.widthAnchor.constraint(equalToConstant: 1),

            hintLabel.centerXAnchor.constraint(equalTo: down.trailingAnchor),
            hintLabel.centerYAnchor.constraint(equalTo: pingSparkline.centerYAnchor),
            downActivity.centerXAnchor.constraint(equalTo: downLabel.centerXAnchor),
            downActivity.centerYAnchor.constraint(equalTo: downLabel.centerYAnchor),
            upActivity.centerXAnchor.constraint(equalTo: upLabel.centerXAnchor),
            upActivity.centerYAnchor.constraint(equalTo: upLabel.centerYAnchor),
            pingSparkline.centerXAnchor.constraint(equalTo: ping.centerXAnchor),
            pingSparkline.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
    }

    private func makeColumn(header: String, value: NSTextField) -> NSStackView {
        let headerLabel = NSTextField(labelWithString: header)
        headerLabel.font      = .systemFont(ofSize: 10, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor

        let column = NSStackView(views: [headerLabel, value])
        column.orientation = .vertical
        column.alignment   = .centerX
        column.spacing     = 1
        return column
    }

    private func makeDivider() -> NSView {
        // Not `.separator`: that can take itself for a horizontal line 1 pt tall, and the divider pinned
        // to the DOWN column then squashes the column out of sight.
        let line = NSBox()
        line.boxType     = .custom
        line.borderWidth = 0
        line.fillColor   = .separatorColor
        return line
    }

    // MARK: - Updates

    func reset() {
        updateSpeed(download: nil, upload: nil)
        updatePing(nil)
        updatePingHistory([])
    }

    /// The speed being measured animates; one still waiting its turn is a dimmed dash.
    func setStage(_ stage: NetworkSpeedMonitor.Stage?) {
        isMeasuring = stage != nil
        switch stage {
        case .download:
            show("…", in: downLabel)
            show(menuNoValue, in: upLabel)
        case .upload(let download):
            showSpeed(download, in: downLabel)
            show("…", in: upLabel)
        case nil:
            break
        }
        let isDownloading = stage == .download
        let isUploading   = isMeasuring && !isDownloading
        // Transparent, not hidden: a stack view collapses around hidden views.
        downLabel.alphaValue  = isDownloading ? 0 : 1
        upLabel.alphaValue    = isUploading ? 0 : (isDownloading ? 0.4 : 1)
        downActivity.isActive = isDownloading
        upActivity.isActive   = isUploading
        updateHint()
    }

    func updatePingHistory(_ values: [Double]) {
        pingSparkline.values = values
    }

    func updatePing(_ ms: Double?) {
        if let ms { show(String(format: "%.0f", ms), "ms", in: pingLabel) } else { show(menuNoValue, in: pingLabel) }
    }

    func updateSpeed(download: Double?, upload: Double?) {
        showSpeed(download, in: downLabel)
        showSpeed(upload, in: upLabel)
        hasSpeeds = download != nil || upload != nil
        updateHint()
    }

    private func showSpeed(_ mbps: Double?, in label: NSTextField) {
        guard let mbps else { return show(menuNoValue, in: label) }
        let (value, unit) = formatSpeed(mbps)
        show(value, unit, in: label)
    }

    /// Value and unit on one line, e.g. "243 ms".
    private func show(_ value: String, _ unit: String = "", in label: NSTextField) {
        let text = NSMutableAttributedString(string: value, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        if !unit.isEmpty {
            text.append(NSAttributedString(string: " \(unit)", attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        label.attributedStringValue = text
    }

    private func updateHint() {
        hintLabel.stringValue = Self.speedHint(speedTestMode, isMeasuring: isMeasuring, hasSpeeds: hasSpeeds)
    }

    /// Says why the speeds are empty and what a click does.
    static func speedHint(_ mode: AppState.SpeedTestMode, isMeasuring: Bool, hasSpeeds: Bool) -> String {
        switch mode {
        case .off:                      return "Speed tests are off"
        case .offline:                  return ""
        case _ where isMeasuring:       return "Testing…"
        case _ where hasSpeeds:         return "Click to test again"
        case .metered:                  return "Paused to save data · Click to test"
        case .automatic:                return "Click to test"
        }
    }

    private func formatSpeed(_ mbps: Double) -> (String, String) {
        switch mbps {
        case 100...:  return (String(format: "%.0f", mbps), "Mbps")
        case 10...:   return (String(format: "%.1f", mbps), "Mbps")
        case 1...:    return (String(format: "%.2f", mbps), "Mbps")
        default:      return (String(format: "%.0f", mbps * 1000), "Kbps")
        }
    }

    override func mouseDown(with event: NSEvent) { onRefresh?() }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? {
        let values = [("download", downLabel), ("upload", upLabel), ("latency", pingLabel)].map { name, label in
            "\(name) \(label.stringValue == menuNoValue ? "unavailable" : label.stringValue)"
        }
        return (values + [hintLabel.stringValue]).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    override func accessibilityHelp() -> String? { "Click to refresh speed and latency" }
    override func accessibilityPerformPress() -> Bool {
        onRefresh?()
        return true
    }
}

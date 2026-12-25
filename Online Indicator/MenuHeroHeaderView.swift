import AppKit

/// Card-style hero header: the current status icon in a circle on the left; network name,
/// status in words (plus VPN badge), and ISP + external IP stacked on the right.
final class MenuHeroHeaderView: NSView {

    var onOpenWiFiSettings: (() -> Void)?
    var onCopyExternalIP: (() -> Void)?

    private let nameLabel    = NSTextField(labelWithString: "")
    private let statusLabel  = NSTextField(labelWithString: "")
    private let ispLabel     = NSTextField(labelWithString: "")
    private let ispDivider   = NSTextField(labelWithString: "·")
    let extIPLabel           = NSTextField(labelWithString: "")
    private let iconImageView = NSImageView()
    private let vpnBadgeView = VPNBadgeView()
    private weak var statusDotView: NSView?
    private weak var iconBgView: NSView?
    private var ringLayer: CAShapeLayer?
    private var status: AppState.ConnectionStatus = .noNetwork
    private var externalIP: String?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer       = true
        autoresizingMask = .width

        // ── Circular icon ──────────────────────────────────────────────────
        let iconSize = MenuLayout.heroIconSize
        let iconBg = NSView()
        iconBg.wantsLayer = true
        iconBg.translatesAutoresizingMaskIntoConstraints = false
        iconBg.layer?.cornerRadius    = iconSize / 2
        iconBg.layer?.masksToBounds   = true
        addSubview(iconBg)
        iconBgView = iconBg

        // Partial-arc ring layer drawn on top of iconBg, parented to self.layer
        // so it isn't clipped by iconBg's masksToBounds.
        // Path is set/updated in layout() once Auto Layout has resolved iconBg.frame.
        let ring = CAShapeLayer()
        ring.fillColor   = nil
        ring.lineWidth   = MenuLayout.ringStrokeWidth
        ring.lineCap     = .round
        ring.strokeStart = 0
        ring.strokeEnd   = 0
        // Disable all implicit animations on this layer
        ring.actions = ["strokeEnd": NSNull(), "strokeColor": NSNull(), "path": NSNull()]
        ringLayer = ring

        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.imageScaling  = .scaleProportionallyDown
        iconImageView.symbolConfiguration = .init(pointSize: 24, weight: .medium)
        iconBg.addSubview(iconImageView)

        // ── Status dot ─────────────────────────────────────────────────────
        let dot = NSView()
        dot.wantsLayer = true
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer?.cornerRadius  = 5
        dot.layer?.masksToBounds = true
        addSubview(dot)
        statusDotView = dot

        // ── Text labels ────────────────────────────────────────────────────
        nameLabel.font      = .systemFont(ofSize: 15, weight: .bold)
        nameLabel.textColor = .labelColor
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font      = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .labelColor

        for label in [ispLabel, ispDivider, extIPLabel] {
            label.font      = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
        }

        // Long network and ISP names give way; the external IP always shows in full.
        for label in [nameLabel, ispLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        vpnBadgeView.isHidden = true
        vpnBadgeView.translatesAutoresizingMaskIntoConstraints = false

        // ── Rows ───────────────────────────────────────────────────────────
        let statusRow = NSStackView(views: [dot, statusLabel, vpnBadgeView])
        statusRow.spacing = 6

        let detailRow = NSStackView(views: [ispLabel, ispDivider, extIPLabel])
        detailRow.spacing = 4

        // Vertical stack of the three rows, centered on the icon
        let textStack = NSStackView(views: [nameLabel, statusRow, detailRow])
        textStack.orientation = .vertical
        textStack.spacing     = 3
        textStack.alignment   = .leading
        textStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textStack)

        // ── Layout ─────────────────────────────────────────────────────────
        NSLayoutConstraint.activate([
            iconBg.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuLayout.heroLeadingPadding),
            iconBg.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBg.widthAnchor.constraint(equalToConstant: iconSize),
            iconBg.heightAnchor.constraint(equalToConstant: iconSize),

            iconImageView.centerXAnchor.constraint(equalTo: iconBg.centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),

            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),

            textStack.leadingAnchor.constraint(equalTo: iconBg.trailingAnchor, constant: 14),
            textStack.centerYAnchor.constraint(equalTo: iconBg.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -MenuLayout.heroLeadingPadding),
        ])

        updateNetwork(name: nil)
        updateISP(nil)
        updateExternalIP(nil)
        updateStatus(status)

        // Add ring as sublayer of self after wantsLayer = true ensures self.layer exists
        if let ring = ringLayer { layer?.addSublayer(ring) }
    }

    override func layout() {
        super.layout()
        updateRingPath()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateStatus(status)   // layer colours don't follow the appearance by themselves
    }

    private func updateRingPath() {
        guard let ring = ringLayer, let iconBg = iconBgView else { return }
        guard iconBg.frame.width > 0 else { return }
        // Slightly outside the circle so the stroke doesn't overlap the icon background
        let radius = iconBg.frame.width / 2 + MenuLayout.ringStrokeWidth
        let center = CGPoint(x: iconBg.frame.midX, y: iconBg.frame.midY)
        let path   = CGMutablePath()
        // Start at 12 o'clock (π/2 in macOS Y-up coords) and go clockwise
        path.addArc(center: center, radius: radius,
                    startAngle: .pi / 2,
                    endAngle:   .pi / 2 - 2 * .pi,
                    clockwise:  true)
        ring.path = path
    }

    // MARK: - Updates

    /// Same symbol and colour as the menu bar icon. Call again when the icon preferences change.
    func updateStatus(_ status: AppState.ConnectionStatus) {
        self.status = status
        statusLabel.stringValue = Self.statusText(status)
        let symbol = StatusIconRenderer.symbol(for: status)
        iconImageView.image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)
        iconImageView.contentTintColor = symbol.color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            statusDotView?.layer?.backgroundColor = symbol.color.cgColor
            iconBgView?.layer?.backgroundColor = symbol.color.withAlphaComponent(0.18).cgColor
        }
    }

    static func statusText(_ status: AppState.ConnectionStatus) -> String {
        switch status {
        case .connected: return "Connected"
        case .blocked:   return "No internet access"
        case .noNetwork: return "No network"
        }
    }

    func updateNetwork(name: String?) {
        nameLabel.stringValue = name ?? Host.current().localizedName ?? "Mac"
    }

    func updateISP(_ isp: String?) {
        ispLabel.stringValue = isp ?? ""
        ispLabel.isHidden    = isp == nil
        ispDivider.isHidden  = isp == nil || externalIP == nil
    }

    func updateExternalIP(_ ip: String?) {
        externalIP = ip
        extIPLabel.stringValue = ip ?? ""
        extIPLabel.isHidden    = ip == nil
        ispDivider.isHidden    = ip == nil || ispLabel.isHidden
    }

    func updateVPN(active: Bool) {
        vpnBadgeView.isHidden = !active
    }

    func updateWiFiStrength(_ rssi: Int?) {
        guard let ring = ringLayer else { return }
        if let rssi {
            // Map RSSI to a 0–1 coverage fraction.
            // -50 dBm (excellent) → 1.0, -90 dBm (unusable) → 0.0
            let fraction = CGFloat((Double(rssi) + WiFiThreshold.rssiOffset) / WiFiThreshold.rssiRange).clamped(to: 0...1)
            let color: NSColor
            switch rssi {
            case WiFiThreshold.excellent...: color = .systemGreen
            case WiFiThreshold.good...:      color = .systemYellow
            case WiFiThreshold.fair...:      color = .systemOrange
            default:                         color = .systemRed
            }
            ring.strokeColor = color.cgColor
            ring.strokeEnd   = fraction
        } else {
            ring.strokeEnd = 0
        }
    }

    // MARK: - Click → open WiFi settings

    override func mouseDown(with event: NSEvent) {
        // Clicking the external IP copies it; anywhere else opens WiFi settings.
        // The label sits inside nested stacks, so test in its own coordinates.
        let point = extIPLabel.convert(event.locationInWindow, from: nil)
        if externalIP != nil, extIPLabel.bounds.contains(point) {
            onCopyExternalIP?()
        } else {
            onOpenWiFiSettings?()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        [nameLabel.stringValue,
         statusLabel.stringValue,
         vpnBadgeView.isHidden ? nil : "VPN active",
         ispLabel.isHidden ? nil : ispLabel.stringValue,
         externalIP.map { "external IP \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
    }
    override func accessibilityHelp() -> String? { "Open WiFi settings" }
    override func accessibilityPerformPress() -> Bool {
        onOpenWiFiSettings?()
        return true
    }
    // The IP isn't an element of its own, so VoiceOver gets copying as an extra action.
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard externalIP != nil else { return nil }
        return [NSAccessibilityCustomAction(name: "Copy external IP") { [weak self] in
            self?.onCopyExternalIP?()
            return true
        }]
    }
}

// MARK: - VPNBadgeView

/// A small pill-shaped badge displaying "VPN" in system blue.
private final class VPNBadgeView: NSView {

    private var cornerRadiusSet = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth       = 0.5
        layer?.borderColor       = NSColor.systemBlue.withAlphaComponent(0.5).cgColor
        layer?.backgroundColor   = NSColor.systemBlue.withAlphaComponent(0.18).cgColor

        let label = NSTextField(labelWithString: "VPN")
        label.font      = .monospacedSystemFont(ofSize: 9, weight: .semibold)
        label.textColor = .systemBlue
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard !cornerRadiusSet, bounds.height > 0 else { return }
        layer?.cornerRadius = bounds.height / 2
        cornerRadiusSet = true
    }
}

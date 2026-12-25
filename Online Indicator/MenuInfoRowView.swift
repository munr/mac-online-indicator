import AppKit

/// A menu row: left-aligned label (secondary color) + right-aligned value (primary color).
/// With an `onCopy` action and an available value it highlights on hover, shows `hoverSymbol`
/// and fires `onCopy` on click; otherwise it's plain text.
final class MenuInfoRowView: MenuHoverView {

    var onCopy: (() -> Void)? {
        didSet { valueGap.constant = onCopy == nil ? 8 : 28 }   // 28 leaves room for the hover icon
    }
    /// Accessibility hint for the click action (defaults to the copy behaviour).
    var helpText = "Click to copy"
    /// Shown beside the value on hover, to say what a click does.
    var hoverSymbol = "doc.on.doc" {
        didSet { hoverIcon.image = NSImage(systemSymbolName: hoverSymbol, accessibilityDescription: nil) }
    }

    private var isAvailable = false
    override var isInteractive: Bool { onCopy != nil && isAvailable }

    private let labelField = NSTextField(labelWithString: "")
    private let valueField = NSTextField(labelWithString: "")
    private let hoverIcon  = NSImageView()
    private lazy var valueGap = valueField.leadingAnchor.constraint(greaterThanOrEqualTo: labelField.trailingAnchor, constant: 8)

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        autoresizingMask = .width

        addSubview(highlightView)
        NSLayoutConstraint.activate([
            highlightView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            highlightView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            highlightView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            highlightView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
        ])

        // Label: secondary (gray) — matches the mockup's dimmed left-side labels
        labelField.font      = .systemFont(ofSize: 13, weight: .regular)
        labelField.textColor = .secondaryLabelColor
        labelField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labelField)

        // Value: primary (bright), with fixed-width digits so changing numbers don't shift
        valueField.font      = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        valueField.textColor = .labelColor
        valueField.alignment = .right
        valueField.lineBreakMode = .byTruncatingMiddle
        valueField.translatesAutoresizingMaskIntoConstraints = false
        valueField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(valueField)

        hoverIcon.image = NSImage(systemSymbolName: hoverSymbol, accessibilityDescription: nil)
        hoverIcon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        hoverIcon.contentTintColor = .labelColor
        hoverIcon.isHidden = true
        hoverIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hoverIcon)

        NSLayoutConstraint.activate([
            labelField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuLayout.heroLeadingPadding),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor),
            valueGap,

            valueField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -MenuLayout.heroLeadingPadding),
            valueField.centerYAnchor.constraint(equalTo: centerYAnchor),

            hoverIcon.trailingAnchor.constraint(equalTo: valueField.leadingAnchor, constant: -5),
            hoverIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(label: String, value: String, available: Bool) {
        isAvailable = available
        labelField.stringValue = label
        valueField.stringValue = value
        valueField.textColor   = available ? .labelColor : .tertiaryLabelColor
        setAccessibilityLabel(label.isEmpty ? nil : "\(label): \(value)")
    }

    override func setHighlighted(_ highlighted: Bool) {
        super.setHighlighted(highlighted)
        hoverIcon.isHidden = !highlighted
    }

    override func mouseDown(with event: NSEvent) {
        if isInteractive { onCopy?() }
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { isInteractive ? .button : .staticText }
    override func accessibilityHelp() -> String? { isInteractive ? helpText : nil }
    // Static text is read by its value, not its label.
    override func accessibilityValue() -> Any? { isInteractive ? nil : accessibilityLabel() }
    override func accessibilityPerformPress() -> Bool {
        guard isInteractive else { return false }
        onCopy?()
        return true
    }
}

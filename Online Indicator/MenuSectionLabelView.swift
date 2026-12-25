import AppKit

/// Section header — e.g. "NETWORK" — with an optional action button on the right.
final class MenuSectionLabelView: NSView {

    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = .width
        label.font      = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: MenuLayout.heroLeadingPadding),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String) { label.stringValue = title }

    func addAction(symbolName: String, title: String, help: String, action: @escaping () -> Void) {
        let button = MenuTextButtonView(symbolName: symbolName, title: title, tintColor: .labelColor, fontSize: 11)
        button.onTap = action
        button.setAccessibilityHelp(help)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            // The button pads its title by 10 pt a side, so the text itself lines up with the values below.
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 10 - MenuLayout.heroLeadingPadding),
            button.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    /// Only the action button takes clicks; the header itself doesn't.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self || hit === label ? nil : hit
    }
}

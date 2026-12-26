import AppKit

/// Three chevrons that light up in turn, flowing down or up, while a speed test runs.
/// Still when Reduce Motion is on. Hidden unless `isActive`.
final class SpeedActivityView: NSView {

    enum Direction { case down, up }

    var isActive = false {
        didSet {
            isHidden = !isActive
            updateAnimation()
        }
    }

    private static let chevron = NSSize(width: 14, height: 5)
    private static let step: CGFloat = 6
    private static let count = 3
    private static let period: CFTimeInterval = 0.9

    private let replicator = CAReplicatorLayer()
    private let shape      = CAShapeLayer()

    init(direction: Direction) {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden   = true

        let size = Self.chevron
        let tipY: CGFloat  = direction == .down ? 0 : size.height
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: size.height - tipY))
        path.addLine(to: CGPoint(x: size.width / 2, y: tipY))
        path.addLine(to: CGPoint(x: size.width, y: size.height - tipY))
        shape.path      = path
        shape.fillColor = nil
        shape.lineWidth = 2.5
        shape.lineCap   = .round
        shape.lineJoin  = .round

        // The first chevron is where the flow starts: the top one going down, the bottom one going up.
        let startY = direction == .down ? Self.step * CGFloat(Self.count - 1) : 0
        shape.frame = CGRect(origin: CGPoint(x: 1, y: startY + 1), size: size)
        replicator.instanceCount     = Self.count
        replicator.instanceDelay     = Self.period / Double(Self.count)
        replicator.instanceTransform = CATransform3DMakeTranslation(0, direction == .down ? -Self.step : Self.step, 0)
        replicator.addSublayer(shape)
        layer?.addSublayer(replicator)
        updateColor()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.chevron.width + 2, height: Self.step * CGFloat(Self.count - 1) + Self.chevron.height + 2)
    }

    // Layers drop their animations when the menu closes, so start again each time it opens.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    /// Same colour as the speeds: the accent colour is hard to see on a dark, translucent menu.
    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            shape.strokeColor = NSColor.labelColor.cgColor
        }
    }

    private func updateAnimation() {
        shape.removeAllAnimations()
        guard isActive, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue   = 1
        fade.toValue     = 0.3
        fade.duration    = Self.period
        fade.repeatCount = .infinity
        shape.add(fade, forKey: "flow")
    }
}

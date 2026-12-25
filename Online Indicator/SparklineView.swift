import AppKit

/// A small trend line of recent values (latency in the stats bar). Draws nothing with fewer than two.
final class SparklineView: NSView {

    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 64, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        guard values.count >= 2, let low = values.min(), let high = values.max() else { return }
        // At least 1 ms of range, so a steady connection draws a flat line instead of noise.
        let span = max(high - low, 1)
        let area = bounds.insetBy(dx: 1, dy: 2)
        let path = NSBezierPath()
        for (i, value) in values.enumerated() {
            let point = NSPoint(x: area.minX + area.width * CGFloat(i) / CGFloat(values.count - 1),
                                y: area.minY + area.height * CGFloat((value - low) / span))
            if i == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        path.lineWidth = 1.25
        path.lineJoinStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        path.stroke()
    }
}

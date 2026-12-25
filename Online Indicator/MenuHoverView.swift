import AppKit

/// Base class for interactive menu rows that show a selection highlight on hover.
/// Subclasses inherit the highlight view, tracking area management, and enter/exit
/// handlers — they only need to add `highlightView` to their layout and handle `mouseDown`.
class MenuHoverView: NSView {

    let highlightView: NSVisualEffectView = {
        let v = NSVisualEffectView()
        v.material         = .selection
        v.state            = .active
        v.isEmphasized     = true
        v.wantsLayer       = true
        v.layer?.cornerRadius = MenuLayout.highlightCornerRadius
        v.isHidden         = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    /// Views with nothing to click return false, so they don't light up as if they had.
    var isInteractive: Bool { true }

    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) { setHighlighted(isInteractive) }
    override func mouseExited(with event: NSEvent)  { setHighlighted(false) }

    func setHighlighted(_ highlighted: Bool) {
        highlightView.isHidden = !highlighted
    }
}

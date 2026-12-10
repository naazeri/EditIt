import AppKit

/// A plain, opaque background for the window's bars, the banner and the palette, with an
/// optional hairline on one edge. Colors are resolved when drawing, so they follow light/dark.
final class SolidBox: NSView {
    var contentView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let contentView { addSubview(contentView) }
            needsLayout = true
        }
    }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var fillColor: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    /// Edge that gets a separator line (in this view's coordinates; not flipped, so maxY is the top).
    var separatorEdge: NSRectEdge?

    override var isOpaque: Bool { cornerRadius == 0 }

    override func layout() {
        super.layout()
        contentView?.frame = bounds
    }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        if cornerRadius > 0 {
            NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            NSColor.separatorColor.setStroke()
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
            border.lineWidth = 1
            border.stroke()
        } else {
            dirtyRect.intersection(bounds).fill()
        }
        if let separatorEdge {
            NSColor.separatorColor.setFill()
            switch separatorEdge {
            case .maxY: NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
            case .minY: NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
            default: break
            }
        }
    }
}

import AppKit

/// The small round button that comes up next to selected text and reads just that.
final class SelectionSpeakButton: NSView {
    static let size: CGFloat = 38

    var onClick: (() -> Void)?
    var isReading = false { didSet { if isReading != oldValue { updateIcon() } } }
    private let button = NSButton()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.4)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        self.shadow = shadow
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.target = self
        button.action = #selector(clicked)
        button.frame = bounds
        button.autoresizingMask = [.width, .height]
        addSubview(button)
        updateIcon()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateIcon() {
        let title = isReading ? "Stop Reading" : "Read Selection Aloud"
        button.image = NSImage(systemSymbolName: isReading ? "stop.fill" : "speaker.wave.2.fill", accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .semibold))
        button.contentTintColor = .white
        button.toolTip = title
        button.setAccessibilityLabel(title)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
        NSColor.controlAccentColor.setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.6).setStroke()
        circle.stroke()
    }

    // The text behind it would show its I-beam.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func clicked() { onClick?() }
}

import AppKit
import EditItCore

/// Two joined buttons, Raw and Preview, floating over a Markdown document. The chosen one is
/// highlighted. At rest the whole control is faint and slightly transparent; it comes forward
/// while the pointer is over it.
final class MarkdownModeSwitch: NSView {
    var onSelect: ((MarkdownMode) -> Void)?
    var mode: MarkdownMode = .source { didSet { if mode != oldValue { refresh() } } }

    private let raw = Segment(title: "Raw", symbol: "chevron.left.forwardslash.chevron.right", mode: .source)
    private let preview = Segment(title: "Preview", symbol: "eye", mode: .preview)
    private var hovered = false
    private var area: NSTrackingArea?

    private static let restAlpha: CGFloat = 0.45

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        alphaValue = Self.restAlpha
        for segment in [raw, preview] {
            segment.onClick = { [weak self] in self?.onSelect?($0) }
            addSubview(segment)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Markdown view")
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        let height: CGFloat = 24
        return NSSize(width: raw.width + preview.width + 4, height: height)
    }

    override func layout() {
        super.layout()
        let h = bounds.height - 4
        raw.frame = NSRect(x: 2, y: 2, width: raw.width, height: h)
        preview.frame = NSRect(x: 2 + raw.width, y: 2, width: preview.width, height: h)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let new = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(new)
        area = new
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setHovered(_ value: Bool) {
        hovered = value
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = value ? 1 : Self.restAlpha
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor
            layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
        }
        raw.isSelected = mode == .source || mode == .split
        preview.isSelected = mode == .preview || mode == .split
    }
}

private final class Segment: NSView {
    let mode: MarkdownMode
    var onClick: ((MarkdownMode) -> Void)?
    var isSelected = false { didSet { refresh() } }
    let width: CGFloat
    private let icon = NSImageView()
    private let label: NSTextField

    init(title: String, symbol: String, mode: MarkdownMode) {
        self.mode = mode
        label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        width = 10 + 14 + 4 + ceil(label.intrinsicContentSize.width) + 10
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        addSubview(icon)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 10, y: (bounds.height - 14) / 2, width: 14, height: 14)
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 28, y: (bounds.height - h) / 2, width: bounds.width - 28 - 8, height: h)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelected ? NSColor.labelColor.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        }
        let color: NSColor = isSelected ? .labelColor : NSColor.secondaryLabelColor.withAlphaComponent(0.55)
        label.textColor = color
        icon.contentTintColor = color
        setAccessibilityValue(isSelected)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?(mode) }
    }
    override func accessibilityPerformPress() -> Bool { onClick?(mode); return true }
}

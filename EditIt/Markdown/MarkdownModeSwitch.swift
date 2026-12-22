import AppKit
import EditItCore

/// Two joined buttons, Raw and Preview, in the bottom bar of a Markdown document. The chosen one
/// is highlighted; side by side, both are.
final class MarkdownModeSwitch: NSView {
    var onSelect: ((MarkdownMode) -> Void)?
    var mode: MarkdownMode = .source { didSet { if mode != oldValue { refresh() } } }

    /// Icons without their names, for narrow windows.
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            raw.isCompact = isCompact
            preview.isCompact = isCompact
            needsLayout = true
        }
    }

    private let raw = Segment(title: "Raw", symbol: "chevron.left.forwardslash.chevron.right", mode: .source)
    private let preview = Segment(title: "Preview", symbol: "eye", mode: .preview)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        for segment in [raw, preview] {
            segment.onClick = { [weak self] in self?.onSelect?($0) }
            addSubview(segment)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Markdown view")
        toolTip = "Markdown preview (⇧⌘V)"
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        NSSize(width: raw.width + preview.width + 4, height: 20)
    }

    override func layout() {
        super.layout()
        let h = bounds.height - 4
        raw.frame = NSRect(x: 2, y: 2, width: raw.width, height: h)
        preview.frame = NSRect(x: 2 + raw.width, y: 2, width: preview.width, height: h)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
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
    var isCompact = false { didSet { label.isHidden = isCompact } }
    var width: CGFloat { isCompact ? 7 + 14 + 7 : 7 + 14 + 4 + ceil(label.intrinsicContentSize.width) + 7 }
    private let icon = NSImageView()
    private let label: NSTextField

    init(title: String, symbol: String, mode: MarkdownMode) {
        self.mode = mode
        label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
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
        icon.frame = NSRect(x: 7, y: (bounds.height - 14) / 2, width: 14, height: 14)
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 25, y: (bounds.height - h) / 2, width: bounds.width - 25 - 5, height: h)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh()
    }

    private func refresh() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelected ? NSColor.labelColor.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        }
        let color: NSColor = isSelected ? .labelColor : .secondaryLabelColor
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

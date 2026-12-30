import AppKit
import EditItCore

/// Three joined buttons in the bottom bar of a Markdown or subtitle document: Raw, Split (both side by side) and
/// Preview. ⌘, ⌥ or ⇧ with a click on Raw or Preview adds it to the other one, or takes it away again.
/// Settings can leave out Split; then both others are highlighted while side by side.
final class MarkdownModeSwitch: NSView {
    var onSelect: ((MarkdownMode) -> Void)?
    var mode: MarkdownMode = .source { didSet { if mode != oldValue { refresh() } } }

    var hasSplitButton = true {
        didSet {
            guard hasSplitButton != oldValue else { return }
            segments[1].isHidden = !hasSplitButton
            needsLayout = true
            refresh()
        }
    }

    /// Icons without their names, for narrow windows.
    var isCompact = false {
        didSet {
            guard isCompact != oldValue else { return }
            segments.forEach { $0.isCompact = isCompact }
            needsLayout = true
        }
    }

    private let segments = [
        Segment(title: "Raw", symbol: "chevron.left.forwardslash.chevron.right", mode: .source, tip: "The text as written. ⌘- or ⌥-click to add or remove it beside the preview"),
        Segment(title: "Split", symbol: "rectangle.split.2x1", mode: .split, tip: "Raw and Preview side by side (⌥⌘V)"),
        Segment(title: "Preview", symbol: "eye", mode: .preview, tip: "The text made easy to read (⇧⌘V). ⌘- or ⌥-click to add or remove it beside the text"),
    ]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        for segment in segments {
            segment.onClick = { [weak self] in self?.clicked($0, adding: $1) }
            addSubview(segment)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("View")
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var fittingSize: NSSize {
        NSSize(width: segments.reduce(4) { $1.isHidden ? $0 : $0 + $1.width }, height: 24)
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 2
        for segment in segments where !segment.isHidden {
            segment.frame = NSRect(x: x, y: 2, width: segment.width, height: bounds.height - 4)
            x += segment.width
        }
    }

    private func clicked(_ target: MarkdownMode, adding: Bool) {
        guard adding, target != .split, target != mode else { return onSelect?(target) ?? () }
        // Side by side, it takes the clicked one away and leaves the other.
        onSelect?(mode != .split ? .split : target == .source ? .preview : .source)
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
        let both = mode == .split && !hasSplitButton
        segments.forEach { $0.isSelected = both || $0.mode == mode }
    }
}

private final class Segment: NSView {
    let mode: MarkdownMode
    var onClick: ((MarkdownMode, _ adding: Bool) -> Void)?
    var isSelected = false { didSet { refresh() } }
    var isCompact = false { didSet { label.isHidden = isCompact } }
    var width: CGFloat { isCompact ? 7 + 14 + 7 : 7 + 14 + 4 + ceil(label.intrinsicContentSize.width) + 7 }
    private let icon = NSImageView()
    private let label: NSTextField

    init(title: String, symbol: String, mode: MarkdownMode, tip: String) {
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
        toolTip = tip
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
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?(mode, !event.modifierFlags.isDisjoint(with: [.command, .option, .shift]))
    }
    override func accessibilityPerformPress() -> Bool { onClick?(mode, false); return true }
}

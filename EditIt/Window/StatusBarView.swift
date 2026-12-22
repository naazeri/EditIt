import AppKit
import EditItCore

/// The bar at the bottom of the window: cursor position on the left; on the right the file's
/// language, encoding and line endings (each opens a picker), highlighting, Raw | Preview for Markdown and,
/// last, the text direction button.
final class StatusBarView: NSView {
    static let height: CGFloat = 26

    struct Content: Equatable {
        var position = ""
        var language = ""
        var encoding = ""
        var lineEnding = ""
        var rightToLeft = false
        var highlighting: Bool?
        /// How a Markdown document is shown; nil for other files.
        var markdownMode: MarkdownMode?
        var readOnly = false
    }

    var onLanguage: (() -> Void)?
    var onEncoding: (() -> Void)?
    var onLineEnding: (() -> Void)?
    var onDirection: (() -> Void)?
    var onHighlight: (() -> Void)?
    var onMarkdownMode: ((MarkdownMode) -> Void)?
    var onPosition: (() -> Void)?

    private let glass = SolidBox()
    private let position = StatusBarView.button("")
    private let readOnly = NSTextField(labelWithString: "Read-Only")
    private let highlight = StatusBarView.button("")
    private let markdownSwitch = MarkdownModeSwitch()
    private let language = StatusBarView.button("")
    private let encoding = StatusBarView.button("")
    private let lineEnding = StatusBarView.button("")
    private let direction = StatusBarView.button("")
    private var content = Content()

    // The editor scrolls under the bar: keep the arrow cursor here instead of its I-beam.
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorArea { removeTrackingArea(cursorArea) }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        cursorArea = area
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    /// The bar's background (a shade of the editor's).
    var barColor: NSColor {
        get { glass.fillColor }
        set { glass.fillColor = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.separatorEdge = .maxY
        let host = NSView()
        glass.contentView = host
        addSubview(glass)
        readOnly.font = .systemFont(ofSize: 11)
        readOnly.textColor = .systemOrange
        for view in [position, readOnly, highlight, markdownSwitch, language, encoding, lineEnding, direction] as [NSView] {
            host.addSubview(view)
        }
        wire(position, #selector(positionClicked), "Go to Line (⌃G)")
        wire(highlight, #selector(highlightClicked), "Syntax highlighting for this file")
        markdownSwitch.onSelect = { [weak self] in self?.onMarkdownMode?($0) }
        wire(language, #selector(languageClicked), "Select Language Mode")
        wire(encoding, #selector(encodingClicked), "Reopen or Save with Encoding")
        wire(lineEnding, #selector(lineEndingClicked), "Select End of Line Sequence")
        wire(direction, #selector(directionClicked), "Text direction (⇧⌘R)")
        direction.imagePosition = .imageLeading
        highlight.imagePosition = .imageOnly
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.isBordered = false
        button.bezelStyle = .accessoryBarAction
        button.font = .systemFont(ofSize: 11)
        button.contentTintColor = .secondaryLabelColor
        button.setButtonType(.momentaryChange)
        return button
    }

    private func wire(_ button: NSButton, _ action: Selector, _ tip: String) {
        button.target = self
        button.action = action
        button.toolTip = tip
    }

    func update(_ content: Content) {
        guard content != self.content else { return }
        self.content = content
        position.title = content.position
        readOnly.isHidden = !content.readOnly
        language.title = content.language
        encoding.title = content.encoding
        lineEnding.title = content.lineEnding
        direction.title = content.rightToLeft ? "RTL" : "LTR"
        direction.image = NSImage(systemSymbolName: content.rightToLeft ? "text.alignright" : "text.alignleft",
                                  accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
        direction.contentTintColor = content.rightToLeft ? .controlAccentColor : .secondaryLabelColor
        direction.setAccessibilityLabel(content.rightToLeft ? "Right to left. Switch to left to right" : "Left to right. Switch to right to left")
        highlight.isHidden = content.highlighting == nil
        highlight.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Syntax highlighting")?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
        highlight.contentTintColor = content.highlighting == true ? .controlAccentColor : .tertiaryLabelColor
        markdownSwitch.isHidden = content.markdownMode == nil
        if let mode = content.markdownMode { markdownSwitch.mode = mode }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.contentView?.frame = glass.bounds
        let h = bounds.height
        func place(_ view: NSView, x: CGFloat) -> CGFloat {
            let size = view.fittingSize
            view.frame = NSRect(x: x, y: floor((h - size.height) / 2), width: size.width, height: size.height)
            return size.width
        }
        var x: CGFloat = 10
        x += place(position, x: x) + 8
        if !readOnly.isHidden { _ = place(readOnly, x: x) }
        // Right side, laid out from the right edge so the direction button is always last.
        var right = bounds.width - 8
        let trailing = [direction, lineEnding, encoding, language, highlight, markdownSwitch].filter { !$0.isHidden }
        if !markdownSwitch.isHidden {
            markdownSwitch.isCompact = false
            let needed = trailing.reduce(0) { $0 + $1.fittingSize.width + 6 }
            let used = readOnly.isHidden ? position.frame.maxX : readOnly.frame.maxX
            markdownSwitch.isCompact = used + 8 + needed > right
        }
        for view in trailing {
            let width = view.fittingSize.width
            right -= width
            _ = place(view, x: right)
            right -= 6
        }
    }

    @objc private func positionClicked() { onPosition?() }
    @objc private func languageClicked() { onLanguage?() }
    @objc private func encodingClicked() { onEncoding?() }
    @objc private func lineEndingClicked() { onLineEnding?() }
    @objc private func directionClicked() { onDirection?() }
    @objc private func highlightClicked() { onHighlight?() }
}

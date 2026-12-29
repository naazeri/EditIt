import AppKit
import EditItCore

/// The bar at the bottom of the window: cursor position on the left; on the right the file's
/// language, encoding and line endings (each opens a picker), highlighting, Read Aloud, Dictate, Raw | Split | Preview for
/// Markdown and, last, the text direction button.
final class StatusBarView: NSView {
    static let height: CGFloat = 38

    /// What the Read Aloud button stands for right now.
    enum Speech: Equatable {
        case idle, reading, downloading(Int)
    }

    /// The same for the Dictate button.
    enum Dictation: Equatable {
        case off, on, downloading(Int)
    }

    struct Content: Equatable {
        var position = ""
        var language = ""
        var encoding = ""
        var lineEnding = ""
        var rightToLeft = false
        var highlighting: Bool?
        /// Whether the highlighting is that of `code` in the Markdown preview.
        var highlightsPreview = false
        /// How a Markdown document is shown; nil for other files.
        var markdownMode: MarkdownMode?
        var splitButton = true
        var readOnly = false
        var speech = Speech.idle
        var dictation = Dictation.off
    }

    var onLanguage: (() -> Void)?
    var onEncoding: (() -> Void)?
    var onLineEnding: (() -> Void)?
    var onDirection: (() -> Void)?
    var onHighlight: (() -> Void)?
    var onMarkdownMode: ((MarkdownMode) -> Void)?
    var onPosition: (() -> Void)?
    var onReadAloud: (() -> Void)?
    var onDictate: (() -> Void)?

    /// The player, next to the cursor position, while something is read and it belongs here.
    var player: PlayerControls? {
        didSet {
            oldValue?.removeFromSuperview()
            if let player { glass.contentView?.addSubview(player) }
            needsLayout = true
        }
    }

    /// Shown while the voice is being saved to a file.
    let saving = SavingAudioButton()
    private let glass = SolidBox()
    private let position = StatusBarView.button("")
    private let readOnly = NSTextField(labelWithString: "Read-Only")
    private let highlight = StatusBarView.button("")
    private let markdownSwitch = MarkdownModeSwitch()
    private let speak = StatusBarView.button("")
    private let dictate = StatusBarView.button("")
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
        readOnly.font = .systemFont(ofSize: 12)
        readOnly.textColor = .systemOrange
        for view in [position, saving, readOnly, highlight, markdownSwitch, dictate, speak, language, encoding, lineEnding, direction] as [NSView] {
            host.addSubview(view)
        }
        wire(position, #selector(positionClicked), "Go to Line (⌃G)")
        wire(highlight, #selector(highlightClicked), "Syntax highlighting for this file")
        markdownSwitch.onSelect = { [weak self] in self?.onMarkdownMode?($0) }
        wire(speak, #selector(speakClicked), "")
        wire(dictate, #selector(dictateClicked), "")
        wire(language, #selector(languageClicked), "Select Language Mode")
        wire(encoding, #selector(encodingClicked), "Reopen or Save with Encoding")
        wire(lineEnding, #selector(lineEndingClicked), "Select End of Line Sequence")
        wire(direction, #selector(directionClicked), "Text direction (⇧⌘R)")
        direction.imagePosition = .imageLeading
        highlight.title = "Highlight"
        saving.onChange = { [weak self] in self?.needsLayout = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.isBordered = false
        button.bezelStyle = .accessoryBarAction
        button.font = .systemFont(ofSize: 12)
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
                                  accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        direction.contentTintColor = content.rightToLeft ? .controlAccentColor : .secondaryLabelColor
        direction.setAccessibilityLabel(content.rightToLeft ? "Right to left. Switch to left to right" : "Left to right. Switch to right to left")
        highlight.isHidden = content.highlighting == nil
        highlight.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Syntax highlighting")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        highlight.toolTip = content.highlightsPreview ? "Highlight code in the preview" : "Syntax highlighting for this file"
        highlight.contentTintColor = content.highlighting == true ? .controlAccentColor : .secondaryLabelColor
        let (symbol, title, tip) = switch content.speech {
        case .idle: ("speaker.wave.2", "Read Aloud", "Read Aloud (⌥⌘R)")
        case .reading: ("stop.fill", "Stop", "Stop Reading (⌥⌘R)")
        case .downloading(let percent): ("arrow.down.circle", "\(percent)%", "Voice download")
        }
        speak.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        speak.title = title
        speak.contentTintColor = content.speech == .idle ? .secondaryLabelColor : .controlAccentColor
        speak.toolTip = tip
        speak.setAccessibilityLabel(tip)
        let (micSymbol, micTitle, micTip) = switch content.dictation {
        case .off: ("mic", "Dictate", "Dictate: speak and EditIt writes (⇧⌘D)")
        case .on: ("mic.fill", "Stop", "Stop Dictating (⇧⌘D)")
        case .downloading(let percent): ("arrow.down.circle", "\(percent)%", "Dictation download")
        }
        dictate.image = NSImage(systemSymbolName: micSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        dictate.title = micTitle
        dictate.contentTintColor = switch content.dictation {
        case .off: .secondaryLabelColor
        case .on: .systemRed
        case .downloading: .controlAccentColor
        }
        dictate.toolTip = micTip
        dictate.setAccessibilityLabel(micTip)
        markdownSwitch.isHidden = content.markdownMode == nil
        if let mode = content.markdownMode { markdownSwitch.mode = mode }
        markdownSwitch.hasSplitButton = content.splitButton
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
        if let player {
            // Not moved by every digit of the position.
            x = max(x, 104)
            x += place(player, x: x) + 8
        }
        if !saving.isHidden {
            x = max(x, 104)
            x += place(saving, x: x) + 8
        }
        if !readOnly.isHidden { x += place(readOnly, x: x) + 8 }
        // Right side, laid out from the right edge so the direction button is always last.
        var right = bounds.width - 8
        let gap: CGFloat = 8
        let trailing = [direction, lineEnding, encoding, language, highlight, speak, dictate, markdownSwitch].filter { !$0.isHidden }
        let used = x
        var sizes: [NSSize] = []
        // Where it gets narrow, the names go first from the buttons, then from Raw, Split and Preview.
        for step in 0...2 {
            showNames(step == 0)
            if markdownSwitch.isCompact != (step == 2) { markdownSwitch.isCompact = step == 2 }
            // Measuring is the slow part of this, so it's done once.
            sizes = trailing.map(\.fittingSize)
            if sizes.reduce(used, { $0 + $1.width + gap }) <= right { break }
        }
        for (view, size) in zip(trailing, sizes) {
            right -= size.width
            view.frame = NSRect(x: right, y: floor((h - size.height) / 2), width: size.width, height: size.height)
            right -= gap
        }
    }

    private func showNames(_ show: Bool) {
        let position: NSControl.ImagePosition = show ? .imageLeading : .imageOnly
        for button in [highlight, speak, dictate] where button.imagePosition != position { button.imagePosition = position }
    }

    @objc private func positionClicked() { onPosition?() }
    @objc private func languageClicked() { onLanguage?() }
    @objc private func encodingClicked() { onEncoding?() }
    @objc private func lineEndingClicked() { onLineEnding?() }
    @objc private func directionClicked() { onDirection?() }
    @objc private func speakClicked() { onReadAloud?() }
    @objc private func dictateClicked() { onDictate?() }
    @objc private func highlightClicked() { onHighlight?() }
}

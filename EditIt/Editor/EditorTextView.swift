import AppKit
import EditItCore

/// The text view: plain text only, no substitutions or spell checking, with current-line
/// highlight, auto-indent and soft tabs.
final class EditorTextView: MixedTextView {
    var currentLineColor: NSColor?
    var tabSize = 4
    var insertSpaces = true
    var autoIndent = true
    private var lastLineRect: NSRect = .zero

    static func make() -> EditorTextView {
        let storage = NSTextStorage()
        let layoutManager = EditorLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        layoutManager.backgroundLayoutEnabled = true
        layoutManager.usesFontLeading = false
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 4
        layoutManager.addTextContainer(container)
        let view = EditorTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        view.configure()
        return view
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        usesFontPanel = false
        usesRuler = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        smartInsertDeleteEnabled = false
        displaysLinkToolTips = false
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = NSSize(width: 6, height: 6)
        drawsBackground = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        menu?.addReadAloud()
        return menu
    }

    // MARK: Current line

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let currentLineColor, let lineRect = currentLineRect(), lineRect.intersects(rect) else { return }
        currentLineColor.setFill()
        lineRect.fill()
    }

    private func currentLineRect() -> NSRect? {
        guard let layoutManager, selectedRange().length == 0 else { return nil }
        let location = selectedRange().location
        let text = string as NSString
        let length = text.length
        var rect: NSRect
        if location >= length, length == 0 || text.character(at: length - 1) == 0x0A {
            rect = layoutManager.extraLineFragmentRect
            if rect.height == 0 { return nil }
        } else {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(location, length - 1))
            guard glyph < layoutManager.numberOfGlyphs else { return nil }
            rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        }
        rect.origin.x = 0
        rect.size.width = bounds.width
        rect.origin.y += textContainerOrigin.y
        return rect
    }

    // MARK: Keyboard selection

    /// The fixed end and the moving end of a selection made with Shift and the arrow keys.
    private var keyAnchor = 0, keyHead = 0

    /// Shift with ← or → moves the selection's end the way the arrow alone moves the caret, but
    /// selects the text between the two ends. AppKit selects what lies visually between them
    /// instead, which across Persian and English words is pieces that skip text.
    private func extendSelection(_ move: (Any?) -> Void) {
        let selection = selectedRange()
        guard selectedRanges.count == 1 else { return }
        if NSRange(location: min(keyAnchor, keyHead), length: abs(keyHead - keyAnchor)) != selection {
            keyAnchor = selection.location
            keyHead = NSMaxRange(selection)
        }
        let anchor = keyAnchor
        super.setSelectedRanges([NSValue(range: NSRange(location: keyHead, length: 0))], affinity: .downstream, stillSelecting: true)
        move(nil)
        let head = selectedRange().location
        keyAnchor = anchor
        keyHead = head
        setSelectedRange(NSRange(location: min(anchor, head), length: abs(head - anchor)))
        scrollRangeToVisible(NSRange(location: head, length: 0))
    }

    override func moveLeftAndModifySelection(_ sender: Any?) { extendSelection(moveLeft) }
    override func moveRightAndModifySelection(_ sender: Any?) { extendSelection(moveRight) }
    override func moveWordLeftAndModifySelection(_ sender: Any?) { extendSelection(moveWordLeft) }
    override func moveWordRightAndModifySelection(_ sender: Any?) { extendSelection(moveWordRight) }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard currentLineColor != nil else { return }
        let newRect = currentLineRect() ?? .zero
        if newRect != lastLineRect {
            setNeedsDisplay(lastLineRect)
            setNeedsDisplay(newRect)
            lastLineRect = newRect
        }
    }

    // MARK: Typing

    override func insertNewline(_ sender: Any?) {
        guard autoIndent else { return super.insertNewline(sender) }
        let text = string as NSString
        let location = selectedRange().location
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        var end = lineStart
        while end < location, end < text.length {
            let ch = text.character(at: end)
            guard ch == 0x20 || ch == 0x09 else { break }
            end += 1
        }
        let indent = text.substring(with: NSRange(location: lineStart, length: end - lineStart))
        insertText("\n" + indent, replacementRange: selectedRange())
    }

    override func insertTab(_ sender: Any?) {
        if selectedRange().length > 0, (string as NSString).substring(with: selectedRange()).contains("\n") {
            return shiftLines(right: true)
        }
        guard insertSpaces else { return super.insertTab(sender) }
        let text = string as NSString
        let location = selectedRange().location
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        let column = location - lineStart
        let count = tabSize - (column % tabSize)
        insertText(String(repeating: " ", count: count), replacementRange: selectedRange())
    }

    override func insertBacktab(_ sender: Any?) { shiftLines(right: false) }

    /// Indents or outdents every selected line.
    func shiftLines(right: Bool) {
        let text = string as NSString
        let lines = text.lineRange(for: selectedRange())
        let block = text.substring(with: lines)
        let unit = insertSpaces ? String(repeating: " ", count: tabSize) : "\t"
        var parts = block.components(separatedBy: "\n")
        let trailing = parts.last == "" ? parts.removeLast() : nil
        parts = parts.map { line in
            if right { return line.isEmpty ? line : unit + line }
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            let spaces = line.prefix(while: { $0 == " " }).count
            return String(line.dropFirst(min(spaces, tabSize)))
        }
        var result = parts.joined(separator: "\n")
        if trailing != nil { result += "\n" }
        replace(range: lines, with: result, select: true)
    }

    /// The document's one font, colour and direction. Text put in as a bare string would copy its
    /// neighbour's instead: none in an empty document, or a substitute font after Persian text.
    var plainAttributes: [NSAttributedString.Key: Any] = [:]

    /// Replaces text as one undoable step, optionally selecting the new text.
    func replace(range: NSRange, with replacement: String, select: Bool = false, selection: NSRange? = nil) {
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: plainAttributes))
        didChangeText()
        if let selection {
            setSelectedRange(selection)
        } else if select {
            setSelectedRange(NSRange(location: range.location, length: (replacement as NSString).length))
        }
    }

    // Pasted or dropped text keeps "\n" line endings inside the buffer.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if let text = pboard.string(forType: .string), text.utf8.contains(0x0D) {
            insertText(TextCodec.normalizeLineEndings(text), replacementRange: selectedRange())
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string, .fileURL] }

    // Files dropped on the editor open in tabs instead of pasting their paths.
    var onDropFiles: (([URL]) -> Void)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropFiles?(urls)
        return true
    }

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

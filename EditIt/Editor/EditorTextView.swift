import AppKit
import EditItCore

/// The text view: plain text only, no substitutions or spell checking, with current-line
/// highlight, auto-indent and soft tabs.
final class EditorTextView: NSTextView {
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

    // MARK: Mouse selection

    /// The text view leaves points in its inset margins to the clip view behind it, so a press
    /// at the very edge of a line, where a right-to-left line starts, selected nothing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) { return hit }
        return !isHidden && frame.contains(point) ? self : nil
    }

    /// Where a plain click-and-drag started, while the mouse is down.
    private var dragAnchor: Int?

    /// AppKit selects what lies visually between the press and the mouse, as one range per
    /// direction run. In right-to-left lines with English words those pieces overlap, leave
    /// gaps across wrapped lines, and only the last one shows and gets copied. A plain drag here
    /// selects the text from the character where the press was to the one under the mouse, as
    /// any editor does. Shift-click extends from the selection's far end; column (⌥) and ⌘
    /// selections stay AppKit's.
    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 1 && flags.isEmpty {
            dragAnchor = index
        } else if event.clickCount == 1 && flags == .shift && selectedRanges.count == 1 {
            // Shift extends the selection: its far end stays put.
            let selection = selectedRange()
            dragAnchor = index < selection.location ? NSMaxRange(selection) : selection.location
        } else {
            dragAnchor = nil
        }
        defer { dragAnchor = nil }
        super.mouseDown(with: event)
    }

    private func draggedRange() -> NSRange? {
        guard let anchor = dragAnchor, let event = NSApp.currentEvent, let window else { return nil }
        let location: NSPoint
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: location = event.locationInWindow
        case .periodic: location = window.mouseLocationOutsideOfEventStream   // autoscrolling
        default: return nil
        }
        let point = convert(location, from: nil)
        let current = min(characterIndexForInsertion(at: point), (string as NSString).length)
        return NSRange(location: min(anchor, current), length: abs(current - anchor))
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

    /// Double- and triple-click drags keep AppKit's word and line steps, as one stretch of text
    /// from the first piece it selects to the last.
    private func spannedMouseSelection(_ ranges: [NSValue]) -> [NSValue]? {
        guard ranges.count > 1, let event = NSApp.currentEvent,
              [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .periodic].contains(event.type),
              event.modifierFlags.intersection([.option, .command]).isEmpty else { return nil }
        let values = ranges.map(\.rangeValue)
        let start = values.map(\.location).min()!, end = values.map { NSMaxRange($0) }.max()!
        return [NSValue(range: NSRange(location: start, length: end - start))]
    }

    /// Ranges that overlap or touch are one selection; separate ones stay separate.
    static func merged(_ ranges: [NSValue]) -> [NSValue] {
        guard ranges.count > 1 else { return ranges }
        let sorted = ranges.map(\.rangeValue).sorted { $0.location < $1.location }
        var result: [NSRange] = [sorted[0]]
        for range in sorted.dropFirst() {
            if range.location <= NSMaxRange(result[result.count - 1]) {
                result[result.count - 1] = NSUnionRange(result[result.count - 1], range)
            } else {
                result.append(range)
            }
        }
        return result.count == ranges.count ? ranges : result.map { NSValue(range: $0) }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let chosen = draggedRange().map { [NSValue(range: $0)] } ?? spannedMouseSelection(ranges) ?? Self.merged(ranges)
        super.setSelectedRanges(chosen, affinity: affinity, stillSelecting: stillSelecting)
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

/// Mouse hit testing that knows right-to-left lines.
///
/// For a point past either end of a line, AppKit picks the nearest glyph and says the point
/// is past it, as if the line ran left to right. Beyond the right edge of a right-to-left line
/// that gives the character after the rightmost glyph: the end of an English run that starts the
/// line, or the second letter of a Persian one, instead of the line's start. Dragging a
/// selection to either edge then stopped at the wrong place. Here the right edge of a
/// right-to-left line is its start and the left edge its end.
nonisolated final class EditorLayoutManager: NSLayoutManager {
    override func glyphIndex(for point: NSPoint, in container: NSTextContainer,
                             fractionOfDistanceThroughGlyph fraction: UnsafeMutablePointer<CGFloat>?) -> Int {
        let glyph = super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: fraction)
        guard let edge = rightToLeftEdge(at: point, near: glyph, in: container) else { return glyph }
        fraction?.pointee = edge.fraction
        return edge.glyph
    }

    private func rightToLeftEdge(at point: NSPoint, near glyph: Int, in container: NSTextContainer)
        -> (glyph: Int, fraction: CGFloat)? {
        guard glyph < numberOfGlyphs, let storage = textStorage else { return nil }
        var lineGlyphs = NSRange()
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs, withoutAdditionalLayout: true)
        guard point.y >= line.minY, point.y < line.maxY else { return nil }
        var characters = characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
        let text = storage.string as NSString
        if characters.length > 0, text.character(at: NSMaxRange(characters) - 1) == 0x0A { characters.length -= 1 }
        guard characters.length > 0,
              let style = storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle,
              style.baseWritingDirection == .rightToLeft else { return nil }
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        let extent = boundingRect(forGlyphRange: glyphs, in: container)
        if point.x >= extent.maxX { return (glyphs.location, 0) }
        if point.x <= extent.minX { return (NSMaxRange(glyphs) - 1, 1) }
        return nil
    }
}

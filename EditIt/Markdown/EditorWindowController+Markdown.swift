import AppKit
import EditItCore

/// The rendered Markdown view, created the first time it's needed. Its text can't be edited in
/// place, but with all of it selected it can be deleted or replaced by pasting.
@MainActor
final class MarkdownPreview: NSObject, NSTextViewDelegate {
    let scrollView = NSScrollView()
    let textView: PreviewTextView
    let divider = NSBox()
    /// Opens a link to another local file in a tab.
    var onOpenFile: ((URL) -> Void)?
    /// The selection changed, or scrolled.
    var onSelectionMove: (() -> Void)?
    /// The document whose rendering is showing, and the text length it was rendered from.
    weak var document: Document?
    var pendingRender: DispatchWorkItem?

    override init() {
        // TextKit 1: tables and blocks (NSTextTable) need it.
        textView = PreviewTextView(usingTextLayoutManager: false)
        textView.textContainer?.replaceLayoutManager(PreviewLayoutManager())
        super.init()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.textContainerInset = NSSize(width: 28, height: 18)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        textView.delegate = self
        textView.setAccessibilityLabel("Preview")
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.drawsBackground = true
        divider.boxType = .separator
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
    }

    @objc private func scrolled() { if textView.selectedRange().length > 0 { onSelectionMove?() } }
    func textViewDidChangeSelection(_ notification: Notification) { onSelectionMove?() }

    func apply(style: EditorStyle) {
        scrollView.backgroundColor = style.background
        textView.backgroundColor = style.background
    }

    func show(_ text: NSAttributedString, rightToLeft: Bool, keepPosition: Bool) {
        // Keep the reading position across re-renders of the same document.
        let clip = scrollView.contentView
        let offset = keepPosition ? clip.bounds.origin.y : 0
        textView.textStorage?.setAttributedString(text)
        // Otherwise the selection lands at the end and AppKit scrolls there.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        scrollView.userInterfaceLayoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        clip.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(clip)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
        guard let url else { return false }
        if url.isFileURL {
            if FileManager.default.fileExists(atPath: url.path) { onOpenFile?(url) }
            return true
        }
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
        return true
    }
}

extension EditorWindowController {
    private var markdownMode: MarkdownMode {
        guard let document = activeDocument, document.language.hasPreview else { return .source }
        return document.markdownMode ?? .source
    }

    var showsOnlyPreview: Bool { markdownMode == .preview }

    /// Places the editor and, for Markdown and subtitles, the preview inside the window's content area.
    func layoutContent(in bounds: NSRect) {
        let mode = markdownMode
        guard mode != .source, let preview = markdownPreview else {
            editor.view.isHidden = false
            editor.view.frame = bounds
            markdownPreview?.scrollView.isHidden = true
            markdownPreview?.divider.isHidden = true
            return
        }
        // Room for the floating tab and status bars, as part of the text's own margins (scroll
        // view content insets fight with NSTextView's sizing here).
        let inset = NSSize(width: 28, height: 18 + max(editor.topInset, editor.bottomInset))
        if preview.textView.textContainerInset != inset { preview.textView.textContainerInset = inset }
        preview.scrollView.isHidden = false
        if mode == .preview {
            editor.view.isHidden = true
            preview.divider.isHidden = true
            preview.scrollView.frame = bounds
        } else {
            editor.view.isHidden = false
            let half = (bounds.width / 2).rounded()
            editor.view.frame = NSRect(x: bounds.minX, y: bounds.minY, width: half, height: bounds.height)
            preview.scrollView.frame = NSRect(x: bounds.minX + half + 1, y: bounds.minY,
                                              width: bounds.width - half - 1, height: bounds.height)
            preview.divider.isHidden = false
            preview.divider.frame = NSRect(x: bounds.minX + half, y: bounds.minY, width: 1, height: bounds.height)
        }
    }

    func toggleMarkdownPreview(split: Bool) {
        guard let document = activeDocument, document.language.hasPreview, document.isLoaded else {
            NSSound.beep()
            return
        }
        let current = document.markdownMode ?? .source
        let target: MarkdownMode = split ? (current == .split ? .source : .split) : (current == .preview ? .source : .preview)
        setMarkdownMode(target)
    }

    func setMarkdownMode(_ target: MarkdownMode) {
        guard let document = activeDocument, document.language.hasPreview, document.isLoaded,
              document.markdownMode != target else { return }
        document.markdownMode = target
        // The next file of its kind opens the way this one was last shown.
        AppState.shared.settings.update {
            if document.language.isSubtitles { $0.subtitleMode = target } else { $0.markdownMode = target }
        }
        applyMarkdownMode(focus: true)
        updateStatus()
        AppDelegate.shared.sessionChanged(soon: false)
    }

    /// A tab became visible: show it in its Markdown mode (new files take the last-used mode).
    func markdownDocumentShown(_ document: Document) {
        if document.language.hasPreview, document.markdownMode == nil {
            let settings = AppState.shared.settings.value
            document.markdownMode = document.language.isSubtitles ? settings.subtitleMode : settings.markdownMode
        }
        applyMarkdownMode(focus: false)
    }

    func markdownDocumentEdited(_ document: Document) {
        guard document === activeDocument, markdownMode != .source, let preview = markdownPreview else { return }
        preview.pendingRender?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.renderMarkdown() }
        preview.pendingRender = work
        // Wait for a pause in typing; long documents wait a little longer.
        // Nobody types behind a full preview: a paste, delete or undo there shows at once.
        let delay = markdownMode == .preview ? 0 : document.storage.length > 200_000 ? 0.6 : 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func markdownStyleChanged() {
        markdownPreview?.apply(style: editor.style)
        if markdownMode != .source { renderMarkdown() }
    }

    /// Keeps the preview roughly in step with the editor while side by side.
    func markdownEditorScrolled() {
        guard markdownMode == .split, let preview = markdownPreview, let document = activeDocument,
              document.storage.length > 0 else { return }
        let fraction = CGFloat(editor.topVisibleCharacter()) / CGFloat(document.storage.length)
        let clip = preview.scrollView.contentView
        let maxY = max(preview.textView.frame.height - clip.bounds.height, 0)
        clip.scroll(to: NSPoint(x: 0, y: fraction * maxY))
        preview.scrollView.reflectScrolledClipView(clip)
    }

    private func applyMarkdownMode(focus: Bool) {
        speakButton?.isHidden = true
        let mode = markdownMode
        // Hiding the view that has the keyboard would hand it to a button in the bottom bar.
        let hadFocus = contentHasFocus
        if mode != .source {
            _ = ensurePreview()
            layoutRoot()
            renderMarkdown()
        } else {
            layoutRoot()
        }
        if focus || hadFocus { focusContent() }
    }

    private var contentHasFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === editor.textView || responder === markdownPreview?.textView
    }

    /// Gives the keyboard to the text on screen: the preview when it covers the editor.
    func focusContent() {
        let target = markdownMode == .preview ? markdownPreview?.textView ?? editor.textView : editor.textView
        if window?.firstResponder !== target { window?.makeFirstResponder(target) }
    }

    private func ensurePreview() -> MarkdownPreview {
        if let markdownPreview { return markdownPreview }
        let preview = MarkdownPreview()
        preview.apply(style: editor.style)
        preview.onOpenFile = { [weak self] url in self?.open([url]) }
        preview.textView.source = self
        preview.onSelectionMove = { [weak self, weak preview] in
            if let preview { self?.selectionMoved(in: preview.textView) }
        }
        // Below the floating tab and status bars.
        rootView.addSubview(preview.scrollView, positioned: .above, relativeTo: editor.view)
        rootView.addSubview(preview.divider, positioned: .above, relativeTo: preview.scrollView)
        markdownPreview = preview
        return preview
    }

    /// Whether deleting or pasting in the preview would act on the whole document.
    fileprivate func canReplaceAll(from view: PreviewTextView) -> Bool {
        guard let document = activeDocument, document.isLoaded, !document.isReadOnly else { return false }
        return document.isEmpty || view.selectsEverything
    }

    /// Swaps the whole document for `text`, as one undoable edit.
    fileprivate func replaceAllFromPreview(with text: String) {
        guard let document = activeDocument else { return }
        // A new text is read from its top.
        markdownPreview?.document = nil
        editor.textView.replace(range: NSRange(location: 0, length: document.storage.length), with: text,
                                selection: NSRange(location: 0, length: 0))
    }

    fileprivate var documentUndoManager: UndoManager? { activeDocument?.undoManager }

    private func renderMarkdown() {
        guard let preview = markdownPreview, let document = activeDocument, document.isLoaded else { return }
        preview.pendingRender?.cancel()
        let renderer = MarkdownRenderer(style: editor.style, rightToLeft: document.rightToLeft,
                                        baseURL: document.fileURL?.deletingLastPathComponent())
        let text = document.storage.string
        preview.show(document.language.isSubtitles ? renderer.renderSubtitles(text) : renderer.render(text), rightToLeft: document.rightToLeft,
                     keepPosition: preview.document === document)
        preview.document = document
    }
}


/// NSTextView scrolls its caret into view whenever its frame changes (window resize, scroller
/// appearing); a read-only preview should keep its reading position instead.
final class PreviewTextView: MixedTextView {
    fileprivate weak var source: EditorWindowController?

    /// Rendered text has no exact place in the Markdown, so only a full selection can be edited.
    fileprivate var selectsEverything: Bool {
        let text = string as NSString
        let selection = selectedRange()
        guard selection.length > 0 else { return false }
        // A drag over everything may miss the blank end.
        let rest = text.substring(from: NSMaxRange(selection)) + text.substring(to: selection.location)
        return rest.allSatisfy(\.isWhitespace)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        menu?.addReadAloud()
        return menu
    }

    /// Across Persian and English words AppKit selects what lies visually between two points, as
    /// pieces that skip text; reading or copying needs one stretch.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let whole = ranges.dropFirst().reduce(ranges[0].rangeValue) { NSUnionRange($0, $1.rangeValue) }
        super.setSelectedRanges([NSValue(range: whole)], affinity: affinity, stillSelecting: stillSelecting)
    }

    override var undoManager: UndoManager? { source?.documentUndoManager ?? super.undoManager }

    // A text view that isn't editable refuses these, so they go to the document's history here.
    @objc func undo(_ sender: Any?) { undoManager?.undo() }
    @objc func redo(_ sender: Any?) { undoManager?.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(paste(_:)):
            source?.canReplaceAll(from: self) == true && NSPasteboard.general.availableType(from: [.string]) != nil
        case #selector(delete(_:)):
            source?.canReplaceAll(from: self) == true
        case #selector(undo(_:)):
            undoManager?.canUndo == true
        case #selector(redo(_:)):
            undoManager?.canRedo == true
        default:
            super.validateUserInterfaceItem(item)
        }
    }

    override func paste(_ sender: Any?) { replaceAll(from: .general) }

    func replaceAll(from pasteboard: NSPasteboard) {
        guard let source, source.canReplaceAll(from: self), let text = pasteboard.string(forType: .string) else {
            return NSSound.beep()
        }
        source.replaceAllFromPreview(with: TextCodec.normalizeLineEndings(text))
    }

    override func delete(_ sender: Any?) {
        guard let source, source.canReplaceAll(from: self) else { return NSSound.beep() }
        source.replaceAllFromPreview(with: "")
    }

    override func keyDown(with event: NSEvent) {
        let isDelete = event.specialKey == .delete || event.specialKey == .deleteForward || event.specialKey == .backspace
        guard isDelete, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return super.keyDown(with: event) }
        delete(nil)
    }

    /// Responsive scrolling draws ahead of the visible area; with table cells laid out
    /// right to left it can leave rows partly undrawn. The preview is cheap to draw as it scrolls.
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        guard let clip = enclosingScrollView?.contentView else { return super.setFrameSize(newSize) }
        let origin = clip.bounds.origin
        super.setFrameSize(newSize)
        if clip.bounds.origin != origin {
            clip.scroll(to: origin)
            enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }
}

/// Finds the glyphs to draw for a rectangle in a way that holds for tables.
///
/// AppKit searches for them by line position, assuming lines further on in the text sit further
/// down. In a table row that isn't so: every cell starts at the row's top, so after a tall cell
/// the next cell's lines are higher up again. Scrolling then asked to draw a band inside a tall
/// cell and got nothing back, leaving rows half drawn. Here every line of a table row counts as
/// the whole row, which does go down with the text.
nonisolated private final class PreviewLayoutManager: EditorLayoutManager {
    override func glyphRange(forBoundingRect bounds: NSRect, in container: NSTextContainer) -> NSRange {
        let range = super.glyphRange(forBoundingRect: bounds, in: container)
        return range.union(rowAwareRange(bounds, laidOut: numberOfGlyphs) ?? range)
    }

    override func glyphRange(forBoundingRectWithoutAdditionalLayout bounds: NSRect, in container: NSTextContainer) -> NSRange {
        let range = super.glyphRange(forBoundingRectWithoutAdditionalLayout: bounds, in: container)
        return range.union(rowAwareRange(bounds, laidOut: firstUnlaidGlyphIndex()) ?? range)
    }

    private func rowAwareRange(_ bounds: NSRect, laidOut: Int) -> NSRange? {
        guard laidOut > 0, let storage = textStorage else { return nil }
        // The vertical extent a glyph stands for: its table row, or its line outside tables.
        func extent(_ glyph: Int) -> (top: CGFloat, bottom: CGFloat) {
            let character = characterIndexForGlyph(at: glyph)
            if character < storage.length,
               let style = storage.attribute(.paragraphStyle, at: character, effectiveRange: nil) as? NSParagraphStyle,
               let cell = style.textBlocks.last as? NSTextTableBlock {
                let rect = boundsRect(for: cell, at: character, effectiveRange: nil)
                return (rect.minY, rect.maxY)
            }
            let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
            return (line.minY, line.maxY)
        }
        // First glyph whose extent reaches down into the rectangle.
        var low = 0, high = laidOut
        while low < high {
            let middle = (low + high) / 2
            if extent(middle).bottom < bounds.minY { low = middle + 1 } else { high = middle }
        }
        let first = low
        // First glyph whose extent starts below the rectangle.
        high = laidOut
        while low < high {
            let middle = (low + high) / 2
            if extent(middle).top <= bounds.maxY { low = middle + 1 } else { high = middle }
        }
        return first < low ? NSRange(location: first, length: low - first) : nil
    }
}

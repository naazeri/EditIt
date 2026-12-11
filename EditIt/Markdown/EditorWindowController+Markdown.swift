import AppKit
import EditItCore

/// The rendered Markdown view: a read-only text view, created the first time it's needed.
@MainActor
final class MarkdownPreview: NSObject, NSTextViewDelegate {
    let scrollView = NSScrollView()
    let textView: NSTextView
    let divider = NSBox()
    /// Opens a link to another local file in a tab.
    var onOpenFile: ((URL) -> Void)?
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
        textView.setAccessibilityLabel("Markdown Preview")
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.drawsBackground = true
        divider.boxType = .separator
    }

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
        guard let document = activeDocument, document.language.id == "markdown" else { return .source }
        return document.markdownMode ?? .source
    }

    /// Places the editor and, for Markdown, the preview inside the window's content area.
    func layoutContent(in bounds: NSRect) {
        let mode = markdownMode
        defer { layoutMarkdownSwitch(in: bounds, mode: mode) }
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
        guard let document = activeDocument, document.language.id == "markdown", document.isLoaded else {
            NSSound.beep()
            return
        }
        let current = document.markdownMode ?? .source
        let target: MarkdownMode = split ? (current == .split ? .source : .split) : (current == .preview ? .source : .preview)
        setMarkdownMode(target)
    }

    func setMarkdownMode(_ target: MarkdownMode) {
        guard let document = activeDocument, document.language.id == "markdown", document.isLoaded,
              document.markdownMode != target else { return }
        document.markdownMode = target
        // The next Markdown file opens the way this one was last shown.
        AppState.shared.settings.update { $0.markdownMode = target }
        applyMarkdownMode(focus: true)
        updateStatus()
        AppDelegate.shared.sessionChanged(soon: false)
    }

    /// A tab became visible: show it in its Markdown mode (new files take the last-used mode).
    func markdownDocumentShown(_ document: Document) {
        if document.language.id == "markdown", document.markdownMode == nil {
            document.markdownMode = settingsMarkdownMode
        }
        applyMarkdownMode(focus: false)
    }

    private var settingsMarkdownMode: MarkdownMode { AppState.shared.settings.value.markdownMode }

    func markdownDocumentEdited(_ document: Document) {
        guard document === activeDocument, markdownMode == .split, let preview = markdownPreview else { return }
        preview.pendingRender?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.renderMarkdown() }
        preview.pendingRender = work
        // Wait for a pause in typing; long documents wait a little longer.
        let delay = document.storage.length > 200_000 ? 0.6 : 0.25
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
        let mode = markdownMode
        if mode != .source {
            _ = ensurePreview()
            layoutRoot()
            renderMarkdown()
        } else {
            layoutRoot()
        }
        guard focus else { return }
        if mode == .preview, let preview = markdownPreview {
            window?.makeFirstResponder(preview.textView)
        } else {
            window?.makeFirstResponder(editor.textView)
        }
    }

    /// The Raw | Preview switch floating at the top corner of a Markdown document
    /// (top right for left-to-right text, top left for right-to-left).
    private func layoutMarkdownSwitch(in bounds: NSRect, mode: MarkdownMode) {
        guard let document = activeDocument, document.language.id == "markdown", document.isLoaded else {
            markdownSwitch?.isHidden = true
            return
        }
        let control: MarkdownModeSwitch
        if let markdownSwitch {
            control = markdownSwitch
        } else {
            control = MarkdownModeSwitch()
            control.onSelect = { [weak self] in self?.setMarkdownMode($0) }
            rootView.addSubview(control, positioned: .below, relativeTo: tabBar)
            markdownSwitch = control
        }
        control.isHidden = false
        control.mode = mode
        let size = control.fittingSize
        // Clear of the vertical scroller on the trailing side.
        let margin: CGFloat = 22
        let x = document.rightToLeft ? bounds.minX + margin : bounds.maxX - size.width - margin
        control.frame = NSRect(x: x, y: bounds.maxY - editor.topInset - 10 - size.height, width: size.width, height: size.height)
    }

    private func ensurePreview() -> MarkdownPreview {
        if let markdownPreview { return markdownPreview }
        let preview = MarkdownPreview()
        preview.apply(style: editor.style)
        preview.onOpenFile = { [weak self] url in self?.open([url]) }
        // Below the floating tab and status bars.
        rootView.addSubview(preview.scrollView, positioned: .above, relativeTo: editor.view)
        if let markdownSwitch { rootView.addSubview(markdownSwitch, positioned: .below, relativeTo: tabBar) }
        rootView.addSubview(preview.divider, positioned: .above, relativeTo: preview.scrollView)
        markdownPreview = preview
        return preview
    }

    private func renderMarkdown() {
        guard let preview = markdownPreview, let document = activeDocument, document.isLoaded else { return }
        preview.pendingRender?.cancel()
        let renderer = MarkdownRenderer(style: editor.style, rightToLeft: document.rightToLeft,
                                        baseURL: document.fileURL?.deletingLastPathComponent())
        preview.show(renderer.render(document.storage.string), rightToLeft: document.rightToLeft,
                     keepPosition: preview.document === document)
        preview.document = document
    }
}


/// NSTextView scrolls its caret into view whenever its frame changes (window resize, scroller
/// appearing); a read-only preview should keep its reading position instead.
private final class PreviewTextView: NSTextView {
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
nonisolated private final class PreviewLayoutManager: NSLayoutManager {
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

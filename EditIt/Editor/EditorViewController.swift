import AppKit
import EditItCore

/// The editing area of a window: line-number gutter plus the scrolling text view. One per
/// window; switching tabs swaps the document's text storage in.
final class EditorViewController: NSViewController, NSTextViewDelegate {
    let textView = EditorTextView.make()
    let scrollView = NSScrollView()
    let gutter = LineNumberGutterView()
    private(set) var document: Document?
    private(set) var style: EditorStyle
    /// Space taken by the glass bars floating over the text.
    var topInset: CGFloat = 0 { didSet { updateInsets() } }
    var bottomInset: CGFloat = 0 { didSet { updateInsets() } }
    var showsLineNumbers = true { didSet { view.needsLayout = true } }

    var onSelectionChange: (() -> Void)?
    var onTextChange: (() -> Void)?
    var onVisibleRangeChange: (() -> Void)?
    var onDropFiles: (([URL]) -> Void)? {
        get { textView.onDropFiles }
        set { textView.onDropFiles = newValue }
    }

    init(style: EditorStyle) {
        self.style = style
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let container = EditorContainerView()
        container.controller = self
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.scrollerStyle = .overlay
        scrollView.contentView.postsBoundsChangedNotifications = true
        textView.delegate = self
        gutter.textView = textView
        gutter.onWidthChange = { [weak self] in self?.view.needsLayout = true }
        container.addSubview(scrollView)
        container.addSubview(gutter)
        view = container
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        applyStyle(style)
    }

    // MARK: Layout

    fileprivate func layoutSubviews(in bounds: NSRect) {
        let rtl = document?.rightToLeft ?? false
        let gutterWidth = showsLineNumbers ? gutter.requiredWidth : 0
        gutter.isHidden = !showsLineNumbers
        if rtl {
            scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width - gutterWidth, height: bounds.height)
            gutter.frame = NSRect(x: bounds.width - gutterWidth, y: 0, width: gutterWidth, height: bounds.height)
        } else {
            gutter.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
            scrollView.frame = NSRect(x: gutterWidth, y: 0, width: bounds.width - gutterWidth, height: bounds.height)
        }
    }

    private func updateInsets() {
        scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        gutter.needsDisplay = true
    }

    // MARK: Documents

    /// Shows a loaded document, restoring its selection and scroll position.
    func show(_ document: Document) {
        if let current = self.document, current !== document { captureViewState() }
        self.document = document
        textView.layoutManager?.replaceTextStorage(document.storage)
        gutter.document = document
        configureForDocument()
        let length = document.storage.length
        let selection = NSRange(location: min(document.selection.location, length),
                                length: min(document.selection.length, max(length - min(document.selection.location, length), 0)))
        textView.setSelectedRange(selection)
        scrollToCharacter(document.topCharacter)
        gutter.updateWidth()
        view.needsLayout = true
        gutter.needsDisplay = true
    }

    /// Detaches the current document, e.g. before its tab closes.
    func clear() {
        captureViewState()
        document = nil
        gutter.document = nil
        textView.layoutManager?.replaceTextStorage(NSTextStorage())
    }

    /// Remembers selection and scroll position in the document while its tab isn't showing.
    func captureViewState() {
        guard let document, document.isLoaded else { return }
        document.selection = textView.selectedRange()
        document.topCharacter = topVisibleCharacter()
    }

    func topVisibleCharacter() -> Int {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer,
              textView.string.utf16.count > 0 else { return 0 }
        let visible = scrollView.contentView.bounds
        let point = NSPoint(x: 0, y: max(visible.minY + topInset, 0) - textView.textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: point, in: container)
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    func scrollToCharacter(_ character: Int) {
        guard let layoutManager = textView.layoutManager else { return }
        let length = textView.string.utf16.count
        guard character > 0, character < length else {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: -topInset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: character)
        layoutManager.ensureLayout(forGlyphRange: NSRange(location: 0, length: min(glyph + 1, layoutManager.numberOfGlyphs)))
        let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let y = rect.minY + textView.textContainerOrigin.y - topInset
        scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Wrap, direction, read-only state and colours for the current document.
    func configureForDocument() {
        guard let document else { return }
        let rtl = document.rightToLeft
        textView.isEditable = !document.isReadOnly
        textView.typingAttributes = style.attributes(for: document)
        textView.plainAttributes = textView.typingAttributes
        textView.defaultParagraphStyle = style.paragraphStyle(rightToLeft: rtl)
        textView.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        scrollView.userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
        gutter.rightToLeft = rtl
        setWrap(style.wraps(document))
        view.needsLayout = true
    }

    private func setWrap(_ wrap: Bool) {
        guard let container = textView.textContainer else { return }
        if wrap {
            scrollView.hasHorizontalScroller = false
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            container.widthTracksTextView = true
            let width = scrollView.contentSize.width
            textView.setFrameSize(NSSize(width: width, height: textView.frame.height))
            container.containerSize = NSSize(width: max(width - textView.textContainerInset.width * 2, 10),
                                             height: CGFloat.greatestFiniteMagnitude)
        } else {
            scrollView.hasHorizontalScroller = true
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = []
        }
    }

    // MARK: Style

    func applyStyle(_ style: EditorStyle) {
        self.style = style
        let theme = style.theme
        textView.backgroundColor = style.background
        textView.insertionPointColor = theme.cursor.color
        textView.selectedTextAttributes = [.backgroundColor: theme.selection.color]
        textView.currentLineColor = style.settings.highlightCurrentLine ? theme.currentLine.color : nil
        textView.tabSize = style.settings.tabSize
        textView.insertSpaces = style.settings.insertSpaces
        textView.autoIndent = style.settings.autoIndent
        scrollView.backgroundColor = style.background
        gutter.backgroundColor = style.background
        gutter.textColor = theme.gutterForeground.color
        gutter.activeColor = theme.gutterActiveForeground.color
        gutter.font = NSFont.monospacedDigitSystemFont(ofSize: max(style.font.pointSize - 1, 8), weight: .regular)
        showsLineNumbers = style.settings.showLineNumbers
        textView.needsDisplay = true
        if document != nil { configureForDocument() }
        gutter.updateWidth()
        gutter.needsDisplay = true
    }

    // MARK: Text view delegate

    func undoManager(for view: NSTextView) -> UndoManager? { document?.undoManager }

    func textViewDidChangeSelection(_ notification: Notification) {
        gutter.needsDisplay = true
        onSelectionChange?()
    }

    func textDidChange(_ notification: Notification) {
        gutter.updateWidth()
        gutter.needsDisplay = true
        onTextChange?()
    }

    @objc private func boundsChanged(_ notification: Notification) {
        gutter.needsDisplay = true
        onVisibleRangeChange?()
    }

    /// Characters currently on screen (plus a margin), for highlighting.
    func visibleCharacterRange(margin: CGFloat = 0) -> NSRange {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return NSRange() }
        var rect = scrollView.contentView.bounds.insetBy(dx: 0, dy: -margin)
        rect.origin.y -= textView.textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = max(container.containerSize.width, rect.width)
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: container)
        return layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }
}

private final class EditorContainerView: NSView {
    weak var controller: EditorViewController?

    override func layout() {
        super.layout()
        controller?.layoutSubviews(in: bounds)
    }
}

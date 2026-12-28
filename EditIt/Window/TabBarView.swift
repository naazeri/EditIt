import AppKit

struct TabItem: Equatable {
    let id: UUID
    var title: String
    var toolTip: String
    var isDirty: Bool
}

/// The tab strip at the top of the window, on a solid bar, sharing the title bar with the
/// window buttons. Tabs can be clicked, closed (button or middle click) and dragged: along the
/// strip to reorder, out of it to a window of their own.
final class TabBarView: NSView {
    static let height: CGFloat = 38

    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onMove: ((Int, Int) -> Void)?
    var onNewTab: (() -> Void)?
    /// A tab was dragged off the strip: its index, and where on the tab it's held.
    var onTearOff: ((Int, CGFloat) -> Void)?
    /// Room left for the window buttons (less in full screen).
    var leadingInset: CGFloat = 78 { didSet { needsLayout = true } }

    private let glass = SolidBox()
    private let strip = TabStripView()
    private let scroll = NSScrollView()
    private var tabViews: [TabItemView] = []
    private(set) var items: [TabItem] = []
    private(set) var selectedIndex = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.separatorEdge = .minY
        let content = NSView()
        glass.contentView = content
        addSubview(glass)
        scroll.drawsBackground = false
        // Under the transparent title bar AppKit would inset the strip by the title bar's height,
        // leaving the scroll view itself (not the tabs) under most of each tab, eating the clicks.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        scroll.documentView = strip
        content.addSubview(scroll)
        strip.bar = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { true }

    // The editor scrolls under the bar: without this its I-beam cursor shows over the tabs.
    private var cursorArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorArea { removeTrackingArea(cursorArea) }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        cursorArea = area
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    // The strip lies in the title bar, where macOS itself moves the window for any drag, whatever
    // the views there say: the window went along with a dragged tab. It can't while the pointer is
    // over a tab. (Programs that post events straight to the app don't show this; a mouse does.)
    override func mouseEntered(with event: NSEvent) { holdWindow(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { holdWindow(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { if NSEvent.pressedMouseButtons == 0 { window?.isMovable = true } }

    /// Looks again at what is under the pointer, after the tabs moved or a drag ended.
    func pointerSettled() {
        if let window { holdWindow(window.mouseLocationOutsideOfEventStream) }
    }

    private func holdWindow(_ point: NSPoint) {
        guard let window, NSEvent.pressedMouseButtons == 0 else { return }
        let onStrip = strip.convert(point, from: nil)
        let overTab = bounds.contains(convert(point, from: nil)) && tabViews.contains { $0.frame.contains(onStrip) }
        if window.isMovable == overTab { window.isMovable = !overTab }
    }

    /// The bar's background (a shade of the editor's).
    var barColor: NSColor {
        get { glass.fillColor }
        set { glass.fillColor = newValue }
    }

    func update(items: [TabItem], selected: Int) {
        let structureChanged = items.map(\.id) != self.items.map(\.id)
        self.items = items
        selectedIndex = selected
        if structureChanged {
            dragIndex = nil
            tabViews.forEach { $0.removeFromSuperview() }
            tabViews = items.indices.map { _ in
                let view = TabItemView()
                view.bar = self
                strip.addSubview(view)
                return view
            }
        }
        for (index, item) in items.enumerated() {
            tabViews[index].configure(item, selected: index == selected)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        scrollSelectedIntoView()
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.contentView?.frame = glass.bounds
        let available = bounds.width - leadingInset - 8
        scroll.frame = NSRect(x: leadingInset, y: 0, width: max(available, 0), height: bounds.height)
        let count = CGFloat(max(tabViews.count, 1))
        let width = min(max(available / count, 110), 220)
        let height: CGFloat = 28
        let y = floor((bounds.height - height) / 2)
        // A dragged tab stays under the pointer.
        for (index, view) in tabViews.enumerated() where index != dragIndex {
            view.frame = NSRect(x: CGFloat(index) * (width + 2), y: y, width: width, height: height)
        }
        pointerSettled()
        strip.frame = NSRect(x: 0, y: 0, width: max(CGFloat(tabViews.count) * (width + 2), scroll.bounds.width), height: bounds.height)
    }

    private func scrollSelectedIntoView() {
        guard tabViews.indices.contains(selectedIndex) else { return }
        strip.scrollToVisible(tabViews[selectedIndex].frame)
    }

    fileprivate func index(of view: TabItemView) -> Int? { tabViews.firstIndex(of: view) }

    // MARK: Dragging

    private var dragIndex: Int?
    private var dragOffset: CGFloat = 0

    fileprivate func beginDrag(_ view: TabItemView, at point: NSPoint) {
        dragIndex = index(of: view)
        dragOffset = point.x - view.frame.minX
        view.layer?.zPosition = 1
    }

    fileprivate func continueDrag(_ view: TabItemView, at point: NSPoint) {
        guard let from = dragIndex else { return }
        let width = view.frame.width + 2
        view.setFrameOrigin(NSPoint(x: min(max(point.x - dragOffset, 0), strip.bounds.width - view.frame.width), y: view.frame.minY))
        let target = min(max(Int((view.frame.midX) / width), 0), tabViews.count - 1)
        if target != from {
            tabViews.remove(at: from)
            tabViews.insert(view, at: target)
            items.insert(items.remove(at: from), at: target)
            dragIndex = target
            onMove?(from, target)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                for (i, other) in tabViews.enumerated() where other !== view {
                    other.animator().setFrameOrigin(NSPoint(x: CGFloat(i) * width, y: other.frame.minY))
                }
            }
        }
    }

    fileprivate func endDrag(_ view: TabItemView) {
        dragIndex = nil
        view.layer?.zPosition = 0
        needsLayout = true
    }

    /// Whether a point (in window coordinates) is far enough from the strip to take the tab off it.
    /// The only tab has nowhere to go on the strip: it takes its window along at once.
    fileprivate func isOff(_ point: NSPoint) -> Bool {
        tabViews.count == 1 || !bounds.insetBy(dx: -30, dy: -24).contains(convert(point, from: nil))
    }

    fileprivate func tearOff(_ view: TabItemView) {
        guard let index = dragIndex else { return }
        endDrag(view)
        layoutSubtreeIfNeeded()
        onTearOff?(index, dragOffset)
    }

    // MARK: Dropping a tab from another window

    private let dropMark = NSView()

    /// Where a tab dropped at `point` (in window coordinates) would go; nil away from the strip.
    func dropIndex(at point: NSPoint) -> Int? {
        guard bounds.contains(convert(point, from: nil)) else { return nil }
        let x = strip.convert(point, from: nil).x
        return tabViews.firstIndex { x < $0.frame.midX } ?? tabViews.count
    }

    /// Shows where a tab would land, or nothing.
    func showDrop(at index: Int?) {
        guard let index else { return dropMark.removeFromSuperview() }
        dropMark.wantsLayer = true
        dropMark.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        dropMark.layer?.cornerRadius = 1.5
        if dropMark.superview !== strip { strip.addSubview(dropMark) }
        let x = tabViews.indices.contains(index) ? tabViews[index].frame.minX - 2 : (tabViews.last?.frame.maxX ?? 0)
        dropMark.frame = NSRect(x: max(x, 0), y: 6, width: 3, height: bounds.height - 12)
    }

    fileprivate func stripDoubleClicked() { onNewTab?() }
}

private final class TabStripView: NSView {
    weak var bar: TabBarView?
    override var isFlipped: Bool { false }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { bar?.stripDoubleClicked() } else { super.mouseUp(with: event) }
    }
}

private final class TabItemView: NSView {
    weak var bar: TabBarView?
    private let label = NSTextField(labelWithString: "")
    private let closeButton = NSImageView()
    private var closeHovered = false
    private var pressedOnClose = false
    private let dirtyDot = NSView()
    private var isSelected = false
    private var isDirty = false
    private var isHovered = false
    private var trackingArea: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        label.alignment = .center
        addSubview(label)
        // Drawn, not an NSButton: the tab handles the click itself, so it always lands.
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.imageScaling = .scaleNone
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 4
        addSubview(closeButton)
        dirtyDot.wantsLayer = true
        dirtyDot.layer?.cornerRadius = 4
        dirtyDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
        addSubview(dirtyDot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var mouseDownCanMoveWindow: Bool { false }

    // VoiceOver (and other accessibility clients) see each tab as a button that selects it.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .radioButton }
    override func accessibilityPerformPress() -> Bool {
        guard let bar, let index = bar.index(of: self) else { return false }
        bar.onSelect?(index)
        return true
    }
    override func accessibilityValue() -> Any? { isSelected }

    func configure(_ item: TabItem, selected: Bool) {
        label.stringValue = item.title
        toolTip = item.toolTip
        isSelected = selected
        isDirty = item.isDirty
        label.textColor = selected ? .labelColor : .secondaryLabelColor
        label.font = .systemFont(ofSize: 12, weight: selected ? .medium : .regular)
        setAccessibilityLabel(item.title + (item.isDirty ? ", edited" : ""))
        refresh()
    }

    private func refresh() {
        layer?.backgroundColor = isSelected
            ? NSColor.labelColor.withAlphaComponent(0.11).cgColor
            : (isHovered ? NSColor.labelColor.withAlphaComponent(0.05).cgColor : NSColor.clear.cgColor)
        closeButton.isHidden = !(isHovered || (isSelected && !isDirty))
        closeButton.layer?.backgroundColor = closeHovered ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        closeButton.contentTintColor = closeHovered ? .labelColor : .secondaryLabelColor
        dirtyDot.isHidden = !isDirty || isHovered
    }

    override func layout() {
        super.layout()
        let button: CGFloat = 18
        closeButton.frame = NSRect(x: bounds.width - button - 6, y: (bounds.height - button) / 2, width: button, height: button)
        dirtyDot.frame = NSRect(x: bounds.width - 6 - button / 2 - 4, y: bounds.height / 2 - 4, width: 8, height: 8)
        let labelHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: 10, y: (bounds.height - labelHeight) / 2, width: bounds.width - 20 - button, height: labelHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; updateCloseHover(event); refresh() }
    override func mouseExited(with event: NSEvent) { isHovered = false; closeHovered = false; refresh() }
    override func mouseMoved(with event: NSEvent) { updateCloseHover(event) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // The whole tab takes the click (label and close icon included).
        frame.contains(point) ? self : nil
    }

    private func isOnClose(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        return !closeButton.isHidden && closeButton.frame.insetBy(dx: -3, dy: -3).contains(point)
    }

    private func updateCloseHover(_ event: NSEvent) {
        let on = isOnClose(event)
        if on != closeHovered { closeHovered = on; refresh() }
    }

    // Switching tabs works on the first click, even while the window is inactive.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if isOnClose(event) { pressedOnClose = true; return }
        mouseDownPoint = superview?.convert(event.locationInWindow, from: nil)
        dragging = false
        if let bar, let index = bar.index(of: self) { bar.onSelect?(index) }
    }

    override func mouseDragged(with event: NSEvent) {
        if pressedOnClose { updateCloseHover(event); return }
        guard let bar, let start = mouseDownPoint, let point = superview?.convert(event.locationInWindow, from: nil) else { return }
        if !dragging, hypot(point.x - start.x, point.y - start.y) > 4 {
            dragging = true
            bar.beginDrag(self, at: start)
        }
        guard dragging else { return }
        if bar.isOff(event.locationInWindow) {
            // The rest of the drag, up to the release, happens in there.
            dragging = false
            mouseDownPoint = nil
            bar.tearOff(self)
        } else {
            bar.continueDrag(self, at: point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if pressedOnClose {
            pressedOnClose = false
            if isOnClose(event) { closeClicked() }
            return
        }
        if dragging { bar?.endDrag(self) }
        bar?.pointerSettled()
        dragging = false
        mouseDownPoint = nil
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { closeClicked() }
    }

    private func closeClicked() {
        if let bar, let index = bar.index(of: self) { bar.onClose?(index) }
    }
}

import AppKit
import EditItCore

struct PaletteItem {
    var title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    var isCurrent = false
    /// Draws a line above the row, setting it apart from the recent picks before it.
    var startsGroup = false
    var run: () -> Void
}

/// The quick-pick panel shared by the command palette, Quick Open, Go to Line and the language,
/// encoding and line-ending pickers: a search field over a filtered list, at the top of the window.
final class PalettePanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate {
    private static var current: PalettePanel?

    private let panel: KeyPanel
    private let field = NSSearchField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let source: (String) -> [PaletteItem]
    private var items: [PaletteItem] = []
    private weak var parent: NSWindow?
    private static let rowHeight: CGFloat = 30
    private static let width: CGFloat = 560

    /// Shows the panel over a window; `source` turns the query into the list.
    @discardableResult
    static func show(in window: NSWindow, placeholder: String, initialQuery: String = "",
                     source: @escaping (String) -> [PaletteItem]) -> PalettePanel {
        current?.dismiss()
        let palette = PalettePanel(parent: window, placeholder: placeholder, source: source)
        current = palette
        palette.present(query: initialQuery)
        return palette
    }

    private init(parent: NSWindow, placeholder: String, source: @escaping (String) -> [PaletteItem]) {
        self.parent = parent
        self.source = source
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 80),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self

        let glass = SolidBox()
        glass.cornerRadius = 12
        let content = NSView()
        glass.contentView = content
        panel.contentView = glass

        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: 15)
        field.focusRingType = .none
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(queryChanged)
        content.addSubview(field)

        let column = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        content.addSubview(scroll)
    }

    private func present(query: String) {
        guard let parent else { return }
        field.stringValue = query
        reload()
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if let editor = field.currentEditor() { editor.selectedRange = NSRange(location: (query as NSString).length, length: 0) }
    }

    private func layout() {
        guard let parent, let content = (panel.contentView as? SolidBox)?.contentView else { return }
        let visibleRows = CGFloat(min(items.count, 12))
        let height = 50 + (visibleRows > 0 ? visibleRows * Self.rowHeight + 10 : 0)
        let parentFrame = parent.frame
        let x = parentFrame.midX - Self.width / 2
        let y = parentFrame.maxY - TabBarView.height - 8 - height
        panel.setFrame(NSRect(x: x, y: y, width: Self.width, height: height), display: true)
        content.frame = panel.contentView!.bounds
        field.frame = NSRect(x: 12, y: height - 40, width: Self.width - 24, height: 28)
        scroll.frame = NSRect(x: 6, y: 6, width: Self.width - 12, height: max(height - 52, 0))
        table.tableColumns.first?.width = scroll.contentSize.width
    }

    @objc private func queryChanged() { reload() }

    private func reload() {
        items = source(field.stringValue)
        table.reloadData()
        if !items.isEmpty {
            // With recent picks on top, start there rather than scrolled down to the current one.
            let current = items.contains(where: \.startsGroup) ? 0 : items.firstIndex(where: \.isCurrent) ?? 0
            let row = field.stringValue.isEmpty ? current : 0
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        layout()
    }

    func dismiss() {
        if Self.current === self { Self.current = nil }
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        parent?.makeKey()
    }

    private func runSelected() {
        let row = table.selectedRow
        guard items.indices.contains(row) else { return }
        let item = items[row]
        dismiss()
        item.run()
    }

    @objc private func rowClicked() { runSelected() }

    // MARK: Keys

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): moveSelection(-1); return true
        case #selector(NSResponder.moveDown(_:)): moveSelection(1); return true
        case #selector(NSResponder.insertNewline(_:)): runSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): dismiss(); return true
        default: return false
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = (max(table.selectedRow, 0) + delta + items.count) % items.count
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking elsewhere closes the panel.
        DispatchQueue.main.async { [weak self] in
            guard let self, Self.current === self, !self.panel.isKeyWindow else { return }
            self.dismiss()
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = (tableView.makeView(withIdentifier: .init("cell"), owner: nil) as? PaletteCell) ?? PaletteCell()
        cell.identifier = .init("cell")
        cell.configure(items[row])
        return cell
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class PaletteCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let trailing = NSTextField(labelWithString: "")
    private var startsGroup = false

    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 13)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingHead
        trailing.font = .systemFont(ofSize: 11)
        trailing.textColor = .secondaryLabelColor
        trailing.alignment = .right
        addSubview(title)
        addSubview(subtitle)
        addSubview(trailing)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: PaletteItem) {
        title.stringValue = item.title
        title.font = .systemFont(ofSize: 13, weight: item.isCurrent ? .semibold : .regular)
        subtitle.stringValue = item.subtitle ?? ""
        trailing.stringValue = item.trailing ?? ""
        startsGroup = item.startsGroup
        needsDisplay = true
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard startsGroup else { return }
        NSColor.tertiaryLabelColor.setFill()
        NSRect(x: 10, y: isFlipped ? 0 : bounds.height - 1, width: max(bounds.width - 26, 0), height: 1).fill()
    }

    /// Rows are made before the table has its full width; lay them out again when it arrives,
    /// or names stay cut to the first, narrow width.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        // Measured from the text: a reused row's intrinsic size can still be its old title's.
        func width(_ field: NSTextField) -> CGFloat {
            ceil((field.stringValue as NSString).size(withAttributes: [.font: field.font as Any]).width) + 6
        }
        let trailingWidth = trailing.stringValue.isEmpty ? 0 : min(width(trailing), 200)
        trailing.frame = NSRect(x: bounds.width - trailingWidth - 16, y: (h - 16) / 2, width: trailingWidth, height: 16)
        let titleWidth = min(width(title), bounds.width - trailingWidth - 36)
        title.frame = NSRect(x: 10, y: (h - 18) / 2, width: titleWidth, height: 18)
        let subX = title.frame.maxX + 8
        subtitle.frame = NSRect(x: subX, y: (h - 16) / 2 - 1, width: max(bounds.width - trailingWidth - 26 - subX, 0), height: 16)
    }
}

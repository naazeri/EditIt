import AppKit

/// A one-line notice under the tab bar (large file, very long lines), with action buttons.
final class BannerView: NSView {
    static let height: CGFloat = 32

    struct Action {
        let title: String
        let handler: () -> Void
    }

    private let glass = SolidBox()
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []
    private var actions: [Action] = []

    init(message: String, symbol: String = "info.circle", actions: [Action]) {
        super.init(frame: .zero)
        glass.cornerRadius = 8
        glass.fillColor = NSColor.systemOrange.withAlphaComponent(0.16)
        let host = NSView()
        glass.contentView = host
        addSubview(glass)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = .systemOrange
        label.stringValue = message
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        host.addSubview(icon)
        host.addSubview(label)
        self.actions = actions
        for (index, action) in actions.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(clicked(_:)))
            button.bezelStyle = .push
            button.controlSize = .small
            button.tag = index
            host.addSubview(button)
            buttons.append(button)
        }
        setAccessibilityRole(.group)
        setAccessibilityLabel(message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glass.frame = bounds.insetBy(dx: 8, dy: 2)
        guard let host = glass.contentView else { return }
        host.frame = glass.bounds
        let h = host.bounds.height
        icon.frame = NSRect(x: 10, y: (h - 16) / 2, width: 16, height: 16)
        var right = host.bounds.width - 8
        for button in buttons.reversed() {
            let size = button.fittingSize
            right -= size.width
            button.frame = NSRect(x: right, y: (h - size.height) / 2, width: size.width, height: size.height)
            right -= 6
        }
        let labelHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: 32, y: (h - labelHeight) / 2, width: max(right - 38, 0), height: labelHeight)
    }

    @objc private func clicked(_ sender: NSButton) { actions[sender.tag].handler() }
}

import AppKit
import EditItCore

/// After an update: the new features by name, once. Help ▸ What's New brings it back.
final class WhatsNewWindow: NSWindow {
    private static let versionKey = "LastVersion"
    private static var shown: WhatsNewWindow?

    /// Shows what's new since the version that ran last. Does nothing the first time EditIt runs.
    static func showAfterUpdate() {
        let defaults = UserDefaults.standard, current = AppPaths.appVersion
        let last = defaults.string(forKey: versionKey)
        guard last != current else { return }
        defaults.set(current, forKey: versionKey)
        // Versions up to 1.2.1 left no note of themselves, only their data.
        guard let old = last ?? (hasOlderData ? "1.2.1" : nil) else { return }
        show(since: old)
    }

    /// The present version's features, or the newest ones there are.
    static func show() {
        if let shown { return shown.makeKeyAndOrderFront(nil) }
        for version in ReleaseNotes.versions(in: files, after: "0", upTo: AppPaths.appVersion) where !headlines(of: version).isEmpty {
            return open([version])
        }
        NSSound.beep()
    }

    private static func show(since old: String) {
        open(ReleaseNotes.versions(in: files, after: old, upTo: AppPaths.appVersion).filter { !headlines(of: $0).isEmpty })
    }

    private static func open(_ versions: [String]) {
        guard !versions.isEmpty else { return }
        shown?.close()
        let window = WhatsNewWindow(versions.map { ($0, headlines(of: $0)) })
        shown = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private static var hasOlderData: Bool {
        let created = (try? AppPaths.supportDirectory.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        return created.map { $0.timeIntervalSinceNow < -60 } ?? false
    }

    private static let folder = Bundle.main.resourceURL!.appendingPathComponent("release-notes")
    private static var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    private static func headlines(of version: String) -> [String] {
        ReleaseNotes.headlines(in: (try? String(contentsOf: folder.appendingPathComponent("v\(version).md"), encoding: .utf8)) ?? "")
    }

    private init(_ versions: [(version: String, names: [String])]) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "What’s New in EditIt"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        let heading = NSTextField(labelWithString: versions.count == 1 ? "What’s New in EditIt \(versions[0].version)" : "What’s New in EditIt")
        heading.font = .systemFont(ofSize: 20, weight: .bold)

        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 9
        list.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        for (version, names) in versions {
            if versions.count > 1 {
                let label = NSTextField(labelWithString: "Version \(version)")
                label.font = .systemFont(ofSize: 11, weight: .semibold)
                label.textColor = .secondaryLabelColor
                if let last = list.arrangedSubviews.last { list.setCustomSpacing(16, after: last) }
                list.addArrangedSubview(label)
            }
            for name in names { list.addArrangedSubview(Self.row(name)) }
        }

        // Scrolls when there's a lot of it.
        let area = NSScrollView()
        area.drawsBackground = false
        area.hasVerticalScroller = true
        area.autohidesScrollers = true
        area.documentView = list
        list.translatesAutoresizingMaskIntoConstraints = false
        let height = min(list.fittingSize.height, 320)

        let notes = NSButton(title: "Full Release Notes", target: self, action: #selector(notesClicked))
        let done = NSButton(title: "Continue", target: self, action: #selector(doneClicked))
        done.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [notes, spacer, done])

        let stack = NSStackView(views: [icon, heading, area, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(18, after: heading)
        stack.setCustomSpacing(20, after: area)
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 28, bottom: 20, right: 28)
        contentView = stack
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 420),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            area.widthAnchor.constraint(equalToConstant: 364),
            area.heightAnchor.constraint(equalToConstant: height),
            list.topAnchor.constraint(equalTo: area.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: area.contentView.leadingAnchor),
            list.widthAnchor.constraint(equalToConstant: 364),
            buttons.widthAnchor.constraint(equalToConstant: 364),
        ])
        setContentSize(stack.fittingSize)
        initialFirstResponder = done
        // The list starts at its top.
        layoutIfNeeded()
        if !list.isFlipped { list.scroll(NSPoint(x: 0, y: list.frame.height)) }
    }

    private static func row(_ name: String) -> NSView {
        let mark = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) ?? NSImage())
        mark.contentTintColor = .controlAccentColor
        mark.setAccessibilityElement(false)
        mark.setContentHuggingPriority(.required, for: .horizontal)
        let label = NSTextField(wrappingLabelWithString: name)
        label.font = .systemFont(ofSize: 13)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 334
        let row = NSStackView(views: [mark, label])
        row.spacing = 8
        row.alignment = .firstBaseline
        return row
    }

    @objc private func notesClicked() {
        NSWorkspace.shared.open(URL(string: "https://github.com/\(UpdateChecker.repository)/releases")!)
    }

    @objc private func doneClicked() { close() }
    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        super.close()
        if Self.shown === self { Self.shown = nil }
    }
}

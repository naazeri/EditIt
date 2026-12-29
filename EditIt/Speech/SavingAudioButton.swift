import AppKit
import Combine

/// Follows a sound file being saved, in the bottom bar: a ring with the percentage while it's made in the
/// background (a click offers Cancel), then a check mark that shows the file in Finder.
final class SavingAudioButton: NSButton {
    /// The bar makes room for it, or takes the room back.
    var onChange: (() -> Void)?
    private let exporter = SpeechExporter.shared
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .accessoryBarAction
        font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        imagePosition = .imageLeading
        contentTintColor = .controlAccentColor
        setButtonType(.momentaryChange)
        isHidden = true
        target = self
        action = #selector(clicked)
        subscription = exporter.$state.removeDuplicates().sink { [weak self] in self?.show($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ state: SpeechExporter.State) {
        switch state {
        case .idle:
            isHidden = true
        case .working(let share):
            isHidden = false
            title = "\(Int(share * 100))%"
            image = Self.ring(share)
            toolTip = "Saving “\(exporter.name)”"
        case .done:
            isHidden = false
            title = "Saved"
            image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
            toolTip = "Show “\(exporter.name)” in Finder"
        }
        setAccessibilityLabel(toolTip)
        onChange?()
    }

    private static func ring(_ share: Double) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let track = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            track.lineWidth = 2
            NSColor.tertiaryLabelColor.setStroke()
            track.stroke()
            let part = NSBezierPath()
            part.appendArc(withCenter: center, radius: rect.width / 2 - 1.5, startAngle: 90, endAngle: 90 - 360 * share, clockwise: true)
            part.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            if share > 0 { part.stroke() }
            return true
        }
    }

    @objc private func clicked() {
        if case .done(let url) = exporter.state {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            exporter.dismiss()
        } else {
            showMenu()
        }
    }

    func showMenu() {
        guard exporter.isWorking else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Saving “\(exporter.name)”", action: nil, keyEquivalent: "")
        if let left = exporter.timeLeft { menu.addItem(withTitle: left, action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cancel Saving", action: #selector(cancelSaving), keyEquivalent: "").target = self
        // Above the bar, where it doesn't hide the progress.
        let height = menu.size.height + 6
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? -height : bounds.height + height), in: self)
    }

    @objc private func cancelSaving() { exporter.cancel() }
}

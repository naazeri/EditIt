import AppKit
import Combine

/// The dialog that follows a voice or dictation download: progress, Pause, Cancel, and Hide to go on
/// working while it runs. The bottom bar's button brings it back.
final class VoiceDownloadSheet: NSWindow {
    private let heading = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let detail = NSTextField(labelWithString: "")
    private let pauseButton = NSButton(title: "Pause", target: nil, action: nil)
    private let store: VoiceStore
    private var subscription: AnyCancellable?

    init(_ store: VoiceStore) {
        self.store = store
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150), styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        heading.font = .boldSystemFont(ofSize: 13)
        bar.isIndeterminate = false
        bar.maxValue = 1
        bar.setAccessibilityLabel("Download")
        detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = .secondaryLabelColor

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelButton.toolTip = "Stops and deletes what was downloaded"
        pauseButton.target = self
        pauseButton.action = #selector(pauseClicked)
        let hideButton = NSButton(title: "Hide", target: self, action: #selector(hideClicked))
        hideButton.keyEquivalent = "\r"
        hideButton.toolTip = "Goes on in the background"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [cancelButton, spacer, pauseButton, hideButton])
        let stack = NSStackView(views: [heading, bar, detail, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(16, after: detail)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        contentView = stack
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 400),
            bar.widthAnchor.constraint(equalToConstant: 360),
            buttons.widthAnchor.constraint(equalToConstant: 360),
            pauseButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])
        setContentSize(stack.fittingSize)
        initialFirstResponder = hideButton
        subscription = store.$state.sink { [weak self] in self?.show($0) }
    }

    private func show(_ state: VoiceStore.State) {
        guard let fraction = state.fraction else { return hideClicked() }
        let paused = state == .paused(fraction)
        heading.stringValue = paused ? "Download paused" : "Downloading the \(store.model.name)"
        bar.doubleValue = fraction
        let done = ByteCountFormatter.string(fromByteCount: Int64(fraction * Double(store.model.size)), countStyle: .file)
        detail.stringValue = !paused && fraction >= 1 ? "Checking the download…"
            : "\(done) of \(store.sizeLabel) (\(Int(fraction * 100))%)"
        pauseButton.title = paused ? "Resume" : "Pause"
    }

    @objc private func pauseClicked() {
        if case .paused = store.state { store.resume() } else { store.pause() }
    }

    @objc private func cancelClicked() { store.cancel() }

    @objc private func hideClicked() { sheetParent?.endSheet(self) }

    /// Esc hides; it never throws the download away.
    override func cancelOperation(_ sender: Any?) { hideClicked() }
}

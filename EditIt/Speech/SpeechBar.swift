import AppKit
import Combine
import EditItCore

/// The row over the bottom bar while EditIt reads aloud (`PlayerRow`) or listens (`DictationBar`).
class SpeechBar: NSView {
    static let height: CGFloat = 40
    let row = NSStackView()
    private let box = SolidBox()

    var barColor: NSColor {
        get { box.fillColor }
        set { box.fillColor = newValue }
    }

    init() {
        super.init(frame: .zero)
        box.separatorEdge = .maxY
        box.contentView = row
        addSubview(box)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        box.frame = bounds
        row.frame = box.bounds
    }

    static func button(_ symbol: String, _ tip: String, size: CGFloat = 15, width: CGFloat = 28) -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.contentTintColor = .labelColor
        show(symbol, tip, on: button, size: size)
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return button
    }

    static func show(_ symbol: String, _ tip: String, on button: NSButton, size: CGFloat = 15) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        button.toolTip = tip
        button.setAccessibilityLabel(tip)
    }

    // The text behind it would show its I-beam.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// The player in a row of its own.
final class PlayerRow: SpeechBar {
    override init() {
        super.init()
        row.addView(PlayerControls(), in: .center)
    }
}

/// Shows that the microphone is on, the words heard last, the language and Done.
final class DictationBar: SpeechBar {
    private let dictation = DictationController.shared
    private let light = LevelLight()
    private let words = NSTextField(labelWithString: "")
    private let language = NSSegmentedControl(labels: DictationText.Language.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private var subscriptions: Set<AnyCancellable> = []
    private var timer: Timer?

    override init() {
        super.init()
        words.font = .systemFont(ofSize: 13)
        words.textColor = .secondaryLabelColor
        words.setContentHuggingPriority(.init(1), for: .horizontal)
        words.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        language.controlSize = .small
        language.selectedSegment = DictationText.Language.allCases.firstIndex(of: DictationController.language) ?? 0
        language.target = self
        language.action = #selector(languageChosen)
        language.refusesFirstResponder = true
        language.toolTip = "The language you speak"
        language.setAccessibilityLabel("Spoken language")
        done.controlSize = .small
        done.bezelStyle = .push
        done.refusesFirstResponder = true
        done.toolTip = "Turn the microphone off (⇧⌘D)"
        done.target = self
        done.action = #selector(doneClicked)
        light.widthAnchor.constraint(equalToConstant: 28).isActive = true
        light.heightAnchor.constraint(equalToConstant: 28).isActive = true
        for view in [light, words, language, done] as [NSView] { row.addArrangedSubview(view) }
        dictation.$partial.combineLatest(dictation.$state).sink { [weak self] in self?.show($0, $1) }.store(in: &subscriptions)
    }

    private func show(_ partial: String, _ state: DictationController.State) {
        let persian = DictationController.language == .persian
        words.stringValue = !partial.isEmpty ? partial : state == .finishing ? "Finishing…" : state == .starting ? "Starting…" : "Listening…"
        words.textColor = partial.isEmpty ? .secondaryLabelColor : .labelColor
        // The newest words are the ones to see.
        words.lineBreakMode = .byTruncatingHead
        words.baseWritingDirection = !partial.isEmpty && persian ? .rightToLeft : .leftToRight
        words.alignment = !partial.isEmpty && persian ? .right : .left
        done.isEnabled = state != .finishing
        language.isEnabled = state != .finishing
        light.isOn = state == .listening
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self.map { $0.light.level = CGFloat($0.dictation.level) } } }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func languageChosen() { dictation.change(to: DictationText.Language.allCases[language.selectedSegment]) }
    @objc private func doneClicked() { dictation.stop() }
}

/// A microphone in a circle that grows with the voice.
private final class LevelLight: NSView {
    var level: CGFloat = 0 { didSet { if abs(level - oldValue) > 0.01 { needsDisplay = true } } }
    var isOn = false { didSet { needsDisplay = true } }
    private static let icon = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Microphone")?
        .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.white])))

    override func draw(_ dirtyRect: NSRect) {
        let color = isOn ? NSColor.systemRed : .systemGray
        let middle = NSPoint(x: bounds.midX, y: bounds.midY)
        func circle(_ radius: CGFloat) { NSBezierPath(ovalIn: NSRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2)).fill() }
        color.withAlphaComponent(0.3).setFill()
        circle(9.5 + 4.5 * level)
        color.setFill()
        circle(9.5)
        if let icon = Self.icon {
            icon.draw(in: NSRect(x: middle.x - icon.size.width / 2, y: middle.y - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
        }
    }
}

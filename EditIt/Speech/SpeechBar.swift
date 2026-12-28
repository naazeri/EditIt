import AppKit
import Combine
import EditItCore

/// The row over the bottom bar while EditIt reads aloud (`PlayerBar`) or listens (`DictationBar`).
class SpeechBar: NSView {
    static let height: CGFloat = 40
    let row = NSStackView()
    private let box = SolidBox()
    private var timer: Timer?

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

    /// What moves while the bar is on screen: the time, the level.
    func tick() {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    static func button(_ symbol: String, _ tip: String, size: CGFloat = 15) -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.refusesFirstResponder = true
        button.contentTintColor = .labelColor
        show(symbol, tip, on: button, size: size)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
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

/// Pause, 5 seconds back and forward, the place in the text, speed and stop.
final class PlayerBar: SpeechBar {
    private let speech = SpeechController.shared
    private let pause = SpeechBar.button("pause.fill", "Pause", size: 17)
    private let back = SpeechBar.button("gobackward.5", "Back 5 seconds")
    private let forward = SpeechBar.button("goforward.5", "Forward 5 seconds")
    private let elapsed = PlayerBar.time(), total = PlayerBar.time()
    private let track = PlayerTrack()
    private let speed = NSPopUpButton()
    private let marker = NSPopUpButton(frame: .zero, pullsDown: true)
    private let stop = SpeechBar.button("xmark", "Stop reading (⌥⌘R)", size: 12)
    private var paused: Bool?

    override init() {
        super.init()
        for (button, action) in [(back, #selector(backClicked)), (pause, #selector(pauseClicked)),
                                 (forward, #selector(forwardClicked)), (stop, #selector(stopClicked))] {
            button.target = self
            button.action = action
        }
        speed.isBordered = false
        speed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        speed.refusesFirstResponder = true
        speed.toolTip = "Speed; the voice keeps its pitch"
        speed.setAccessibilityLabel("Speed")
        for value in AppSettings.readAloudSpeeds { speed.addItem(withTitle: "\(value.formatted())×") }
        speed.selectItem(at: AppSettings.readAloudSpeeds.firstIndex(of: speech.speed) ?? 1)
        speed.target = self
        speed.action = #selector(speedChosen)
        // A pull-down's first item is its face.
        marker.addItem(withTitle: "")
        marker.item(at: 0)?.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        marker.addItems(withTitles: ReadAloudMarker.allCases.map(\.title))
        marker.isBordered = false
        marker.imagePosition = .imageOnly
        marker.refusesFirstResponder = true
        marker.toolTip = "Show the place in the text with"
        marker.setAccessibilityLabel("Show the place in the text with")
        marker.target = self
        marker.action = #selector(markerChosen)
        track.onSeek = { [weak self] in self?.speech.seek(to: $0) }
        track.setContentHuggingPriority(.init(1), for: .horizontal)
        for view in [back, pause, forward, elapsed, track, total, marker, speed, stop] as [NSView] { row.addArrangedSubview(view) }
        track.heightAnchor.constraint(equalToConstant: 24).isActive = true
        tick()
    }

    private static func time() -> NSTextField {
        let label = NSTextField(labelWithString: "0:00")
        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    override func tick() {
        guard speech.isReading else { return }
        let progress = speech.progress
        for (i, value) in ReadAloudMarker.allCases.enumerated() { marker.item(at: i + 1)?.state = value == speech.marker ? .on : .off }
        elapsed.stringValue = Self.clock(progress.position)
        total.stringValue = Self.clock(progress.total)
        track.progress = progress
        if paused != speech.isPaused {
            paused = speech.isPaused
            let (symbol, tip) = speech.isPaused ? ("play.fill", "Go on (⌥⌘P)") : ("pause.fill", "Pause (⌥⌘P)")
            Self.show(symbol, tip, on: pause, size: 17)
        }
    }

    private static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    @objc private func pauseClicked() { speech.togglePause(); tick() }
    @objc private func backClicked() { speech.skip(-5); tick() }
    @objc private func forwardClicked() { speech.skip(5); tick() }
    @objc private func stopClicked() { speech.stop() }
    @objc private func markerChosen() { speech.marker = ReadAloudMarker.allCases[max(marker.indexOfSelectedItem - 1, 0)] }
    @objc private func speedChosen() { speech.speed = AppSettings.readAloudSpeeds[speed.indexOfSelectedItem] }
}

/// The line that shows the place in the reading; click or drag to go to another one.
/// The lighter part is what's ready to play.
private final class PlayerTrack: NSView {
    var onSeek: ((Double) -> Void)?
    var progress = SpeechController.Progress() { didSet { if dragged == nil { needsDisplay = true } } }
    private var dragged: Double? { didSet { needsDisplay = true } }

    private var line: NSRect { NSRect(x: 7, y: bounds.midY - 2, width: max(bounds.width - 14, 1), height: 4) }

    override func draw(_ dirtyRect: NSRect) {
        let line = line, total = max(progress.total, 0.1)
        func part(_ from: Double, _ to: Double, _ color: NSColor) {
            let a = line.width * min(from / total, 1), b = line.width * min(to / total, 1)
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: line.minX + a, y: line.minY, width: max(b - a, 0), height: line.height), xRadius: 2, yRadius: 2).fill()
        }
        let place = dragged ?? progress.position
        part(0, total, .quaternaryLabelColor)
        part(progress.ready.lowerBound, progress.ready.upperBound, .tertiaryLabelColor)
        part(0, place, .controlAccentColor)
        let x = line.minX + line.width * min(place / total, 1)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: x - 6, y: bounds.midY - 6, width: 12, height: 12)).fill()
    }

    private func place(of event: NSEvent) -> Double {
        let x = convert(event.locationInWindow, from: nil).x - line.minX
        let seconds = Double(x / line.width) * progress.total
        return min(max(seconds, progress.ready.lowerBound), progress.ready.upperBound)
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { dragged = place(of: event) }
    override func mouseDragged(with event: NSEvent) { dragged = place(of: event) }
    override func mouseUp(with event: NSEvent) {
        let target = place(of: event)
        dragged = nil
        // Not quite to the end: that would stop the reading.
        onSeek?(min(target, max(progress.ready.upperBound - 0.5, 0)))
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Position" }
    override func accessibilityValue() -> Any? { progress.position }
    override func accessibilityPerformIncrement() -> Bool { onSeek?(progress.position + 5); return true }
    override func accessibilityPerformDecrement() -> Bool { onSeek?(progress.position - 5); return true }
}

/// Shows that the microphone is on, the words heard last, the language and Done.
final class DictationBar: SpeechBar {
    private let dictation = DictationController.shared
    private let light = LevelLight()
    private let words = NSTextField(labelWithString: "")
    private let language = NSSegmentedControl(labels: DictationText.Language.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private var subscriptions: Set<AnyCancellable> = []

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

    override func tick() { light.level = CGFloat(dictation.level) }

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

import AppKit
import Combine
import EditItCore

/// Back, pause, forward, how the text shows the place, speed, saving as a file and stop: the player, wherever it sits.
final class PlayerControls: NSStackView {
    private let speech = SpeechController.shared
    private let settings = AppState.shared.settings
    private let pause: NSButton
    private let back: NSButton
    private let forward: NSButton
    private let speed = NSPopUpButton()
    private let marker = NSPopUpButton(frame: .zero, pullsDown: true)
    private let iconSize: CGFloat
    private var skips: (back: Int, forward: Int)?
    private var subscriptions: Set<AnyCancellable> = []

    /// - Parameter inBottomBar: smaller, and without a stop button: the bar has its own.
    init(inBottomBar: Bool = false) {
        iconSize = inBottomBar ? 14 : 15
        let width: CGFloat = inBottomBar ? 24 : 28
        pause = SpeechBar.button("pause.fill", "Pause", size: iconSize + 1, width: width)
        back = SpeechBar.button("gobackward", "Back", size: iconSize, width: width)
        forward = SpeechBar.button("goforward", "Forward", size: iconSize, width: width)
        super.init(frame: .zero)
        orientation = .horizontal
        alignment = .centerY
        spacing = inBottomBar ? 2 : 8
        for (button, action) in [(back, #selector(backClicked)), (pause, #selector(pauseClicked)), (forward, #selector(forwardClicked))] {
            button.target = self
            button.action = action
        }
        speed.isBordered = false
        speed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        speed.refusesFirstResponder = true
        speed.toolTip = "Speed; the voice keeps its pitch"
        speed.setAccessibilityLabel("Speed")
        for value in AppSettings.readAloudSpeeds { speed.addItem(withTitle: "\(value.formatted())×") }
        speed.target = self
        speed.action = #selector(speedChosen)
        // A pull-down's first item is its face.
        marker.addItem(withTitle: "")
        marker.item(at: 0)?.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize - 1, weight: .medium))
        marker.addItems(withTitles: ReadAloudMarker.allCases.map(\.title))
        marker.isBordered = false
        marker.imagePosition = .imageOnly
        marker.refusesFirstResponder = true
        marker.toolTip = "Show the place in the text with"
        marker.setAccessibilityLabel("Show the place in the text with")
        marker.target = self
        marker.action = #selector(markerChosen)
        let save = SpeechBar.button("square.and.arrow.down", "Save as audio", size: iconSize - 1, width: width)
        // To the window it's in.
        save.action = #selector(EditorWindowController.saveReadingAction(_:))
        for view in [back, pause, forward, marker, speed, save] { addArrangedSubview(view) }
        if !inBottomBar {
            let stop = SpeechBar.button("xmark", "Stop reading (⌥⌘R)", size: 12)
            stop.target = self
            stop.action = #selector(stopClicked)
            addArrangedSubview(stop)
        }
        speech.$isPaused.sink { [weak self] in self?.show(paused: $0) }.store(in: &subscriptions)
        settings.$value.sink { [weak self] in self?.show($0) }.store(in: &subscriptions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func show(paused: Bool) {
        let (symbol, tip) = paused ? ("play.fill", "Go on (⌥⌘P)") : ("pause.fill", "Pause (⌥⌘P)")
        SpeechBar.show(symbol, tip, on: pause, size: iconSize + 1)
    }

    private func show(_ settings: AppSettings) {
        for (i, value) in ReadAloudMarker.allCases.enumerated() { marker.item(at: i + 1)?.state = value == settings.readAloudMarker ? .on : .off }
        speed.selectItem(at: AppSettings.readAloudSpeeds.firstIndex(of: settings.readAloudSpeed) ?? 1)
        let wanted = (back: settings.readAloudBack, forward: settings.readAloudForward)
        guard skips == nil || skips! != wanted else { return }
        skips = wanted
        for (button, seconds, symbol, name) in [(back, wanted.back, "gobackward", "Back"), (forward, wanted.forward, "goforward", "Forward")] {
            let tip = "\(name) \(seconds) second\(seconds == 1 ? "" : "s")"
            button.image = Self.skipIcon(symbol, seconds, size: iconSize)
            button.toolTip = tip
            button.setAccessibilityLabel(tip)
        }
    }

    /// The system's arrow with a number in it; drawn here for the numbers it doesn't come with.
    static func skipIcon(_ symbol: String, _ seconds: Int, size: CGFloat) -> NSImage? {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        if let image = NSImage(systemSymbolName: "\(symbol).\(seconds)", accessibilityDescription: nil) { return image.withSymbolConfiguration(look) }
        guard let arrow = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let number = NSAttributedString(string: "\(seconds)", attributes: [
            .font: NSFont.systemFont(ofSize: size * (seconds < 10 ? 0.55 : 0.47), weight: .bold), .foregroundColor: NSColor.black,
        ])
        let image = NSImage(size: arrow.size, flipped: false) { rect in
            arrow.draw(in: rect)
            let box = number.size()
            number.draw(at: NSPoint(x: rect.midX - box.width / 2, y: rect.midY - box.height / 2 - size * 0.05))
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func pauseClicked() { speech.togglePause() }
    @objc private func backClicked() { speech.skip(-settings.value.readAloudBack) }
    @objc private func forwardClicked() { speech.skip(settings.value.readAloudForward) }
    @objc private func stopClicked() { speech.stop() }
    @objc private func markerChosen() { speech.marker = ReadAloudMarker.allCases[max(marker.indexOfSelectedItem - 1, 0)] }
    @objc private func speedChosen() { speech.speed = AppSettings.readAloudSpeeds[speed.indexOfSelectedItem] }
}

/// The player over the text. Drag it by its empty parts; it stays where it's put.
final class FloatingPlayer: NSView {
    private static let height: CGFloat = 40
    private static let margin: CGFloat = 14
    private static let placeKey = "FloatingPlayerPlace"
    /// Its place in the text area, 0 to 1 each way.
    private static var place = UserDefaults.standard.string(forKey: placeKey).map(NSPointFromString) ?? NSPoint(x: 0.5, y: 0)

    private let box = SolidBox()
    private let row = NSStackView()
    private var area = NSRect.zero
    private var grabbed: NSPoint?

    var barColor: NSColor {
        get { box.fillColor }
        set { box.fillColor = newValue }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        self.shadow = shadow
        box.cornerRadius = Self.height / 2
        box.contentView = row
        addSubview(box)
        let grip = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil) ?? NSImage())
        grip.contentTintColor = .tertiaryLabelColor
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 10)
        row.addArrangedSubview(grip)
        row.addArrangedSubview(PlayerControls())
        toolTip = "Drag to move the player"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Puts it at its place in the part of the window the text has.
    func put(in area: NSRect) {
        self.area = area
        let size = NSSize(width: ceil(row.fittingSize.width), height: Self.height)
        let room = Self.room(in: area, for: size)
        frame = NSRect(x: (room.minX + room.width * min(max(Self.place.x, 0), 1)).rounded(),
                       y: (room.minY + room.height * min(max(Self.place.y, 0), 1)).rounded(), width: size.width, height: size.height)
    }

    /// Where its lower left corner may be.
    private static func room(in area: NSRect, for size: NSSize) -> NSRect {
        NSRect(x: area.minX + margin, y: area.minY + margin,
               width: max(area.width - 2 * margin - size.width, 0), height: max(area.height - 2 * margin - size.height, 0))
    }

    override func layout() {
        super.layout()
        box.frame = bounds
    }

    // Everything but its buttons moves it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton ? hit : self
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { grabbed = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let grabbed, let superview else { return }
        let mouse = superview.convert(event.locationInWindow, from: nil), room = Self.room(in: area, for: frame.size)
        func share(_ value: CGFloat, _ length: CGFloat) -> CGFloat { length > 0 ? min(max(value / length, 0), 1) : 0 }
        Self.place = NSPoint(x: share(mouse.x - grabbed.x - room.minX, room.width), y: share(mouse.y - grabbed.y - room.minY, room.height))
        put(in: area)
    }
    override func mouseUp(with event: NSEvent) {
        grabbed = nil
        UserDefaults.standard.set(NSStringFromPoint(Self.place), forKey: Self.placeKey)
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

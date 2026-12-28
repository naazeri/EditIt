import AppKit
import EditItCore

/// Shows on the text what the voice is reading, softly: see `ReadAloudMarker` for the ways.
///
/// Nothing runs per frame. A timer waits for the next word, and Core Animation glides there on its own.
@MainActor
final class ReadingMarker {
    /// The animation starts a little early, so it's there when the word is heard.
    private static let lead = 0.1

    private unowned let controller: EditorWindowController
    private var marks: [ObjectIdentifier: Mark] = [:]
    /// Where each view was found to have the sentences read so far; outlives a change of style or tab.
    private var places: [ObjectIdentifier: Places] = [:]
    private var timer: Timer?
    private var seeks = 0
    private var reading = 0
    private var style = ReadAloudMarker.none

    init(_ controller: EditorWindowController) { self.controller = controller }

    /// Takes the marks away; the marker can be used again.
    func stop() {
        timer?.invalidate()
        timer = nil
        marks.values.forEach { $0.remove() }
        marks = [:]
    }

    /// Another document or view may be on screen now.
    func viewsChanged() {
        if Set(controller.readingViews.map { ObjectIdentifier($0.view) }) != Set(marks.keys) { update() }
    }

    /// Shows the present place, and waits for the next one.
    func update() {
        timer?.invalidate()
        timer = nil
        let speech = SpeechController.shared, wanted = AppState.shared.settings.value.readAloudMarker
        if wanted != style { stop(); style = wanted }
        if reading != speech.readings { stop(); reading = speech.readings; places = [:] }
        guard speech.isReading, style != .none else { return stop() }
        let views = controller.readingViews
        for (id, mark) in marks where !views.contains(where: { ObjectIdentifier($0.view) == id }) {
            mark.remove()
            marks[id] = nil
        }
        // `viewsChanged` goes on once the document is back.
        guard !views.isEmpty else { return }
        guard let sentence = speech.sentence, !sentence.words.isEmpty else {
            if !speech.isPaused { wait(0.2) }
            return
        }
        let word = sentence.starts.lastIndex { $0 <= Self.lead } ?? 0
        let next = word + 1 < sentence.starts.count ? sentence.starts[word + 1] : sentence.end
        let jumped = seeks != speech.seeks
        seeks = speech.seeks
        for (view, follows) in views {
            let mark = marks[ObjectIdentifier(view)] ?? Mark(view, style: style, places: placesFound(in: view))
            let isNew = marks.updateValue(mark, forKey: ObjectIdentifier(view)) == nil
            mark.show(word, of: sentence, for: speech.isPaused ? nil : max(next, 0.05), scroll: follows ? (isNew || jumped ? .always : .ifFollowed) : .never)
        }
        if !speech.isPaused { wait(min(max(next - Self.lead, 0.04), 1)) }
    }

    private func placesFound(in view: NSTextView) -> Places {
        if let known = places[ObjectIdentifier(view)] { return known }
        let new = Places()
        places[ObjectIdentifier(view)] = new
        return new
    }

    private func wait(_ seconds: Double) {
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

extension EditorWindowController {
    /// The views that show the document being read; the one marked `follows` scrolls along.
    var readingViews: [(view: NSTextView, follows: Bool)] {
        guard let document = SpeechController.shared.document, document === activeDocument else { return [] }
        let source = !editor.view.isHidden
        var views: [(view: NSTextView, follows: Bool)] = source ? [(editor.textView, true)] : []
        // Side by side, the preview scrolls with the source already.
        if let preview = markdownPreview, !preview.scrollView.isHidden { views.append((preview.textView, !source)) }
        return views
    }
}

/// Where sentences were found, by their ids, to look there first the next time.
@MainActor
private final class Places {
    var starts: [Int: Int] = [:]
    /// The end of the one found last.
    var last: (id: Int, end: Int)?
}

/// The mark in one text view.
@MainActor
private final class Mark {
    enum Scroll { case always, ifFollowed, never }

    private let view: NSTextView
    private let style: ReadAloudMarker
    private let overlay = Overlay()
    private var sentence: Int?
    private var length = 0
    private var ranges: [NSRange?] = []
    private let places: Places
    private var shown: NSRange?
    /// The line or the pill, and the wash behind the sentence.
    private var pointer: CALayer?
    private var pointerRect = NSRect.zero
    private var wash: CAShapeLayer?
    private var observers: [any NSObjectProtocol] = []
    private var lastRect: NSRect?
    private var width: CGFloat = 0
    private var lastEdit = Date.distantPast
    /// Where the sentence's first and last words were when its box was drawn.
    private var washEnds: [NSRect?] = []

    init(_ view: NSTextView, style: ReadAloudMarker, places: Places) {
        self.view = view
        self.style = style
        self.places = places
        if places.last == nil, SpeechController.shared.readsSelection, view.selectedRange().length > 0 { places.last = (-1, view.selectedRange().location) }
        width = view.frame.width
        overlay.frame = view.bounds
        overlay.autoresizingMask = [.width, .height]
        view.addSubview(overlay)
        view.postsFrameChangedNotifications = true
        // Lines move when the window's width changes, and words when the text is edited.
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.frameChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: view, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.textChanged() }
        })
    }

    func remove() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let overlay = overlay
        fade(pointer)
        fade(wash)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { overlay.removeFromSuperview() }
    }

    private func textChanged() {
        lastEdit = Date()
        sentence = nil
        layoutChanged()
    }

    /// The height changes all the time while a long text is laid out; that moves nothing here.
    private func frameChanged() {
        guard view.frame.width != width else { return }
        width = view.frame.width
        layoutChanged()
    }

    private func layoutChanged() {
        // Not from inside the change.
        DispatchQueue.main.async { [weak self] in
            if self?.observers.isEmpty == false { SpeechController.shared.objectWillChange.send() }
        }
    }

    /// Goes to a word that takes `time` seconds; nil while paused.
    func show(_ index: Int, of spoken: SpeechController.Sentence, for time: Double?, scroll: Scroll) {
        let text = view.string as NSString
        // A preview made anew has another length; the editor tells when it changes.
        if sentence != spoken.id || ranges.count != spoken.words.count || length != text.length {
            sentence = spoken.id
            length = text.length
            ranges = SpokenWord.ranges(of: spoken.words, in: text, near: hint(for: spoken, in: text))
            if let first = ranges.lazy.compactMap({ $0 }).first {
                places.starts[spoken.id] = first.location
                places.last = (spoken.id, ranges.compactMap { $0.map(NSMaxRange) }.max()!)
            }
            shown = nil
            washEnds = []
        }
        let ends = [ranges.first { $0 != nil }, ranges.last { $0 != nil }].map { found -> NSRect? in
            guard let range = found ?? nil, NSMaxRange(range) <= text.length else { return nil }
            return rect(of: range)
        }
        // A new sentence, or its lines moved: another width, font size or edit.
        if ends != washEnds {
            showWash(text, moved: !washEnds.isEmpty)
            washEnds = ends
        }
        // A word that isn't on screen ("dot") is shown at the one before it.
        guard let range = ranges[...min(index, ranges.count - 1)].last(where: { $0 != nil }) ?? ranges.first(where: { $0 != nil }), let range,
              NSMaxRange(range) <= text.length, let rect = rect(of: range) else {
            // Better no mark than one at a place already read.
            fade(pointer)
            pointer = nil
            shown = nil
            return
        }
        if range == shown, let lastRect, lastRect != rect {
            fade(pointer, 0)
            pointer = nil
        }
        if range != shown || time == nil || pointer == nil {
            showPointer(at: rect, rightToLeft: isRightToLeft(range, in: text), for: time)
        }
        shown = range
        follow(rect, scroll)
    }

    private func hint(for spoken: SpeechController.Sentence, in text: NSString) -> Int {
        if let known = places.starts[spoken.id] { return known }
        if let last = places.last, last.id == spoken.previous || SpeechController.shared.readsSelection { return last.end }
        // After a jump, or in a view that just opened, its share of the text tells about where.
        return SpeechController.shared.readsSelection ? 0 : Int(spoken.share * Double(text.length))
    }

    // MARK: Drawing

    private static let accent = NSColor.controlAccentColor
    private static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The faint box behind the whole sentence.
    private func showWash(_ text: NSString, moved: Bool) {
        guard style == .sentence || style == .sentenceAndWord else { return }
        fade(wash, moved ? 0 : 0.35)
        wash = nil
        let found = ranges.compactMap { $0 }
        guard var whole = found.first, let layout = view.layoutManager else { return }
        for range in found { whole = NSUnionRange(whole, range) }
        // The end mark belongs to it.
        while NSMaxRange(whole) < text.length, let next = Unicode.Scalar(text.character(at: NSMaxRange(whole))),
              ".؟!?…»\")”:،".unicodeScalars.contains(next) { whole.length += 1 }
        guard NSMaxRange(whole) <= text.length else { return }
        let path = CGMutablePath(), origin = view.textContainerOrigin
        let glyphs = layout.glyphRange(forCharacterRange: whole, actualCharacterRange: nil)
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, line, _ in
            let part = NSIntersectionRange(line, glyphs)
            guard let box = layout.extent(ofGlyphs: part), box.width > 1 else { return }
            let height = self.height(ofLineAt: part.location)
            let lineBox = NSRect(x: box.minX + origin.x, y: height.top, width: box.width, height: height.bottom - height.top).insetBy(dx: -4, dy: -2)
            path.addRoundedRect(in: lineBox, cornerWidth: min(6, lineBox.width / 2), cornerHeight: min(6, lineBox.height / 2))
        }
        let layer = CAShapeLayer()
        layer.path = path
        layer.fillColor = Self.accent.withAlphaComponent(style == .sentence ? 0.13 : 0.09).cgColor
        appear(layer, moved ? 0 : 0.35)
        wash = layer
    }

    private func showPointer(at word: NSRect, rightToLeft: Bool, for time: Double?) {
        let start: NSRect, target: NSRect, color: NSColor, radius: CGFloat
        switch style {
        case .word, .sentenceAndWord:
            target = word.insetBy(dx: -3, dy: -2); start = target
            color = Self.accent.withAlphaComponent(style == .word ? 0.24 : 0.2); radius = 5
        case .underline:
            target = NSRect(x: word.minX, y: word.maxY, width: word.width, height: 2); start = target
            color = Self.accent.withAlphaComponent(0.75); radius = 1
        case .cursor:
            // Runs over the word while it's said.
            func line(_ x: CGFloat) -> NSRect { NSRect(x: x - 1, y: word.minY - 1, width: 2, height: word.height + 2) }
            start = line(rightToLeft ? word.maxX + 1 : word.minX - 1)
            target = line(rightToLeft ? word.minX - 1 : word.maxX + 1)
            color = Self.accent.withAlphaComponent(0.75); radius = 1
        case .sentence, .none: return
        }
        // Paused: it stays where it is, on the word.
        if time == nil, let pointer {
            if abs(pointerRect.minY - target.minY) < 2, pointerRect.insetBy(dx: -60, dy: 0).intersects(target) { return freeze(pointer) }
        }
        // To another line it doesn't fly across the text: it fades out here and in there.
        let sameLine = abs(pointerRect.minY - target.minY) < 2 && abs(pointerRect.midX - target.midX) < 400
        let duration = Self.still ? 0 : style == .cursor ? (time ?? 0) : min(0.26, max((time ?? 1) * 0.8, 0.12))
        if pointer == nil || !sameLine {
            fade(pointer, 0.2)
            let layer = CALayer()
            layer.cornerRadius = radius
            layer.backgroundColor = color.cgColor
            layer.frame = time == nil || Self.still ? target : start
            appear(layer, 0.25)
            pointer = layer
            // The run starts from the layer's first place, which has to be on screen before.
            if style == .cursor { CATransaction.flush() }
        }
        pointerRect = target
        guard let pointer, pointer.frame != target else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: style == .cursor ? .linear : .easeInEaseOut))
        // From where it is seen now, not from where it was going.
        pointer.actions = nil
        pointer.frame = target
        CATransaction.commit()
    }

    private func freeze(_ layer: CALayer) {
        guard let seen = layer.presentation()?.frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: "position")
        layer.removeAnimation(forKey: "bounds")
        layer.frame = seen
        CATransaction.commit()
    }

    private func appear(_ layer: CALayer, _ duration: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.layer?.addSublayer(layer)
        CATransaction.commit()
        guard duration > 0 else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "appear")
    }

    private func fade(_ layer: CALayer?, _ duration: Double = 0.3) {
        guard let layer else { return }
        guard duration > 0 else { return layer.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.opacity = 0
        CATransaction.commit()
    }

    // MARK: Places

    /// A word's box: as wide as its letters and as high as the font, without the line spacing.
    private func rect(of range: NSRange) -> NSRect? {
        guard let layout = view.layoutManager else { return nil }
        var glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), line = NSRange()
        guard glyphs.length > 0 else { return nil }
        // Of a word broken over two lines, the first part.
        _ = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
        glyphs = NSIntersectionRange(glyphs, line)
        guard let box = layout.extent(ofGlyphs: glyphs) else { return nil }
        let height = height(ofLineAt: glyphs.location)
        return NSRect(x: box.minX + view.textContainerOrigin.x, y: height.top, width: box.width, height: height.bottom - height.top)
    }

    private func height(ofLineAt glyph: Int) -> (top: CGFloat, bottom: CGFloat) {
        guard let layout = view.layoutManager, let storage = view.textStorage else { return (0, 0) }
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let base = line.minY + layout.location(forGlyphAt: glyph).y + view.textContainerOrigin.y
        let font = storage.attribute(.font, at: layout.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? NSFont
        let size = font?.pointSize ?? 14
        return (base - size, base + size * 0.42)
    }

    private func isRightToLeft(_ range: NSRange, in text: NSString) -> Bool {
        (0x590...0x8FF).contains(text.character(at: range.location)) && !(0x660...0x669).contains(text.character(at: range.location))
    }

    // MARK: Scrolling

    /// Keeps the place in sight, unless the reader has scrolled away from it.
    private func follow(_ rect: NSRect, _ scroll: Scroll) {
        defer { lastRect = rect }
        guard scroll != .never, let area = view.enclosingScrollView else { return }
        let clip = area.contentView, seen = clip.bounds
        // The tab bar and the bars below lie over the text.
        let free = seen.insetBy(dx: 0, dy: min(70, seen.height / 4))
        guard rect.minY < free.minY || rect.maxY > free.maxY else { return }
        if scroll == .ifFollowed, let lastRect, !seen.intersects(lastRect) { return }
        // Someone who is typing wants to stay where they are.
        if scroll == .ifFollowed, Date().timeIntervalSince(lastEdit) < 5 { return }
        var target = seen
        target.origin.y = rect.minY - seen.height * 0.3
        target = clip.constrainBoundsRect(target)
        guard abs(target.minY - seen.minY) > 1 else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.still ? 0 : 0.7
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clip.animator().setBoundsOrigin(target.origin)
        } completionHandler: { MainActor.assumeIsolated { area.reflectScrolledClipView(clip) } }
    }
}

/// Lies over the text without getting in the mouse's way.
private final class Overlay: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

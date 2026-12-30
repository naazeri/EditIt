import AppKit
import Combine
import EditItCore

/// Read Aloud and dictation: the bottom bar's buttons, the menu commands, the bar over the bottom bar
/// while they run, and the button next to a selection.
extension EditorWindowController {
    // MARK: Commands

    /// Reads the whole document, or stops whatever is being read.
    @objc func readAloudAction(_ sender: Any?) {
        if VoiceStore.voice.state.fraction != nil { return showDownload(of: .voice) }
        if SpeechController.shared.isReading { return SpeechController.shared.stop() }
        guard let document = activeDocument, document.isLoaded else { return NSSound.beep() }
        read(spokenText(document.storage.string, of: document), selection: false)
    }

    @objc func readSelectionAction(_ sender: Any?) {
        guard let text = selectedSpokenText else { return NSSound.beep() }
        read(text, selection: true)
    }

    private var selectedSpokenText: String? {
        guard let document = activeDocument, let view = selectedTextView else { return nil }
        if view === editor.textView {
            let text = view.selectedRanges.map { (view.string as NSString).substring(with: $0.rangeValue) }.joined(separator: "\n")
            return spokenText(text, of: document)
        }
        // The preview shows text without Markdown's marks already.
        guard let selected = view.textStorage?.attributedSubstring(from: view.selectedRange()) else { return nil }
        if document.language.isSubtitles { return MarkdownRenderer.spokenSubtitles(selected) }
        return document.rightToLeft ? Self.unmirrored(selected) : selected.string
    }

    // MARK: Saving the voice

    /// Saves the selection, or else the whole document, as a sound file.
    /// While one is being made, the same command cancels it.
    @objc func saveAudioAction(_ sender: Any?) {
        if SpeechExporter.shared.isWorking { return SpeechExporter.shared.cancel() }
        guard let document = activeDocument, document.isLoaded else { return NSSound.beep() }
        saveAudio(of: selectedSpokenText ?? spokenText(document.storage.string, of: document), from: document)
    }

    /// The player's button: saves what it's reading.
    @objc func saveReadingAction(_ sender: Any?) {
        if SpeechExporter.shared.isWorking { return statusBar.saving.showMenu() }
        let speech = SpeechController.shared
        guard speech.isReading, let document = speech.document else { return NSSound.beep() }
        saveAudio(of: speech.text, from: document)
    }

    private func saveAudio(of text: String, from document: Document) {
        guard text.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return NSSound.beep() }
        guard VoiceStore.voice.state == .ready else {
            return offerDownload(of: .voice, title: "Download the voice?",
                                 use: "To save text as sound, EditIt needs its Persian and English voice") { [weak self] in
                self?.saveAudio(of: text, from: document)
            }
        }
        guard let window else { return }
        let panel = NSSavePanel()
        panel.title = "Save as Audio"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let picker = AudioFormatPicker(panel)
        panel.accessoryView = picker
        panel.nameFieldStringValue = (document.displayName as NSString).deletingPathExtension + "." + picker.format.rawValue
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let url = panel.url else { return }
            AppState.shared.settings.update { $0.audioFormat = picker.format }
            SpeechExporter.shared.save(text, as: picker.format, to: url) { [weak self] problem in
                self?.showError("The sound could not be saved", detail: problem)
            }
        }
    }

    /// The text view on screen that has a selection, preferring the one with the keyboard.
    var selectedTextView: NSTextView? {
        let views = [window?.firstResponder as? NSTextView, editor.textView, markdownPreview?.textView].compactMap { $0 }
        return views.first {
            ($0 === editor.textView || $0 === markdownPreview?.textView) && !$0.isHiddenOrHasHiddenAncestor && $0.selectedRange().length > 0
        }
    }

    /// Markdown is read the way its preview looks, subtitles without their numbers and times.
    private func spokenText(_ text: String, of document: Document) -> String {
        if document.language.isSubtitles { return Subtitles.spoken(text) }
        guard document.language.id == "markdown" else { return text }
        // Laid out left to right: a right-to-left table holds its cells last column first.
        return MarkdownRenderer(style: editor.style, rightToLeft: false, baseURL: nil).render(text).string
    }

    /// Text of a right-to-left preview with every table row's cells back in reading order.
    private static func unmirrored(_ text: NSAttributedString) -> String {
        let string = text.string as NSString
        var result = "", row: [String] = [], current: (table: NSTextTable, row: Int)?
        func close() {
            result += row.reversed().map { $0.hasSuffix("\n") ? $0 : $0 + "\n" }.joined()
            row = []
            current = nil
        }
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byParagraphs, .substringNotRequired]) { _, _, range, _ in
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            guard let cell = style?.textBlocks.last as? NSTextTableBlock else {
                close()
                result += string.substring(with: range)
                return
            }
            if let open = current, open.table !== cell.table || open.row != cell.startingRow { close() }
            current = (cell.table, cell.startingRow)
            row.append(string.substring(with: range))
        }
        close()
        return result
    }

    private func read(_ text: String, selection: Bool) {
        observeSpeech()
        guard VoiceStore.voice.state == .ready else {
            return offerDownload(of: .voice, title: "Download the voice?",
                                 use: "To read text aloud, EditIt needs its Persian and English voice") { [weak self] in
                if !SpeechController.shared.isReading { self?.read(text, selection: selection) }
            }
        }
        guard text.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return NSSound.beep() }
        DictationController.shared.finishNow()
        SpeechController.shared.read(text, document: activeDocument, selection: selection) { [weak self] message in
            self?.showError("Reading aloud stopped", detail: message)
        }
    }

    @objc func pauseReadingAction(_ sender: Any?) {
        guard SpeechController.shared.isReading else { return NSSound.beep() }
        SpeechController.shared.togglePause()
    }

    // MARK: Dictation

    /// Turns the microphone on or off. What's said is written at the caret.
    @objc func dictateAction(_ sender: Any?) {
        let dictation = DictationController.shared
        if dictation.isOn { return dictation.stop() }
        if VoiceStore.dictation.state.fraction != nil { return showDownload(of: .dictation) }
        guard let document = activeDocument, document.isLoaded, !document.isReadOnly else { return NSSound.beep() }
        observeSpeech()
        guard VoiceStore.dictation.state == .ready else {
            return offerDownload(of: .dictation, title: "Download dictation?",
                                 use: "To write what you say, EditIt needs its Persian and English dictation model") { [weak self] in
                if !dictation.isOn { self?.dictateAction(nil) }
            }
        }
        // The preview alone shows no caret to write at.
        if showsOnlyPreview {
            document.markdownMode = .source
            markdownDocumentShown(document)
            updateStatus()
        }
        window?.makeFirstResponder(editor.textView)
        dictatedDocument = document
        dictation.start { [weak self, weak document] words in
            guard let self, let document, document === self.activeDocument else { return }
            self.write(words)
        } onError: { [weak self] message in
            self?.showError("Dictation stopped", detail: message)
        }
    }

    private func write(_ words: String) {
        let view = editor.textView, text = view.string as NSString, range = view.selectedRange()
        func character(_ index: Int) -> Character? {
            guard index >= 0, index < text.length else { return nil }
            return text.substring(with: text.rangeOfComposedCharacterSequence(at: index)).first
        }
        let fitted = DictationText.fitted(words, after: character(range.location - 1), before: character(NSMaxRange(range)))
        guard !fitted.isEmpty else { return }
        // Each sentence is a step of its own for Undo.
        view.breakUndoCoalescing()
        view.insertText(fitted, replacementRange: range)
        view.breakUndoCoalescing()
        // Undo gathers changes until the next event, and speaking makes none.
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// The words still open go to the document they were said for, before another one is shown.
    func dictatedDocumentLeaves() {
        guard dictatedDocument != nil else { return }
        dictatedDocument = nil
        DictationController.shared.finishNow()
    }

    // MARK: Downloads

    private func offerDownload(of store: VoiceStore, title: String, use: String, then: @escaping () -> Void) {
        if store.state.fraction != nil { return showDownload(of: store) }
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = "\(use) (\(store.sizeLabel)). It’s downloaded once and then works offline: your \(store === VoiceStore.voice ? "text" : "voice") never leaves this Mac.\n\nYou can remove it any time in Settings → Speech."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            let document = self?.activeDocument
            store.download { ready, problem in
                guard let self, self.window?.isVisible == true else { return }
                if let problem { return self.showError("The \(store.model.name) could not be downloaded", detail: problem) }
                // Goes on with what was asked for, if that's still what's on screen.
                if ready, let document, document === self.activeDocument { then() }
            }
            // The question's own sheet must be gone first.
            DispatchQueue.main.async { self?.showDownload(of: store) }
        }
    }

    /// The download's dialog, on this window.
    private func showDownload(of store: VoiceStore) {
        observeSpeech()
        guard let window, window.attachedSheet == nil, store.state.fraction != nil else { return }
        window.beginSheet(VoiceDownloadSheet(store))
    }

    // MARK: State

    /// Follows the reading and the download, from the first use on.
    func observeSpeech() {
        guard speechObservers.isEmpty else { return }
        AppDelegate.shared.speechUsed = true
        // These report just before the change, so look once it's made.
        let update: () -> Void = { [weak self] in DispatchQueue.main.async { self?.speechChanged() } }
        SpeechController.shared.$isReading.dropFirst().sink { _ in update() }.store(in: &speechObservers)
        SpeechController.shared.$isPaused.dropFirst().sink { _ in update() }.store(in: &speechObservers)
        DictationController.shared.$state.dropFirst().sink { _ in update() }.store(in: &speechObservers)
        // A jump, or lines that moved: only the mark on the text cares.
        SpeechController.shared.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.readingMarker?.update() }
        }.store(in: &speechObservers)
        for store in [VoiceStore.voice, .dictation] {
            store.$state.dropFirst().sink { _ in update() }.store(in: &speechObservers)
        }
    }

    func speechChanged() {
        if SpeechController.shared.isReading { speechShown = .reading }
        else if let fraction = VoiceStore.voice.state.fraction { speechShown = .downloading(Int(fraction * 100)) }
        else { speechShown = .idle }
        if DictationController.shared.isOn { dictationShown = .on }
        else if let fraction = VoiceStore.dictation.state.fraction { dictationShown = .downloading(Int(fraction * 100)) }
        else { dictationShown = .off }
        if !DictationController.shared.isOn { dictatedDocument = nil }
        updateSpeechBar()
        if showsPlayer {
            if readingMarker == nil { readingMarker = ReadingMarker(self) }
            readingMarker?.update()
        } else {
            readingMarker?.stop()
            readingMarker = nil
        }
        updateStatus()
        speakButton?.isReading = SpeechController.shared.isReading && SpeechController.shared.readsSelection
    }

    /// Whether the player belongs in this window: what's read is one of its documents.
    private var showsPlayer: Bool {
        let speech = SpeechController.shared
        return dictatedDocument == nil && speech.isReading && documents.contains { $0 === speech.document }
    }

    /// The dictation bar or the player's own row over the bottom bar, if there is one.
    func updateSpeechBar() {
        let old = speechBar
        if dictatedDocument != nil {
            if !(speechBar is DictationBar) { speechBar = DictationBar() }
        } else if showsPlayer, AppState.shared.settings.value.playerPlace == .row {
            if !(speechBar is PlayerRow) { speechBar = PlayerRow() }
        } else {
            speechBar = nil
        }
        if old !== speechBar {
            old?.removeFromSuperview()
            if let speechBar {
                speechBar.barColor = statusBar.barColor
                rootView.addSubview(speechBar)
            }
        }
        layoutRoot()
    }

    /// The player in the bottom bar or over the text, as part of the window's layout.
    func placePlayer(over content: NSRect) {
        let place = showsPlayer ? AppState.shared.settings.value.playerPlace : nil
        // A narrow bottom bar has no room for it.
        let fits = content.width >= 760
        if place == .bottomBar, fits {
            if statusBar.player == nil { statusBar.player = PlayerControls(inBottomBar: true) }
        } else if statusBar.player != nil {
            statusBar.player = nil
        }
        if place == .floating || place == .bottomBar && !fits {
            let player = floatingPlayer ?? FloatingPlayer()
            if floatingPlayer == nil {
                player.barColor = statusBar.barColor
                rootView.addSubview(player)
                floatingPlayer = player
            }
            player.put(in: content)
        } else {
            floatingPlayer?.removeFromSuperview()
            floatingPlayer = nil
        }
    }

    // MARK: Button next to the selection

    /// Hides the button and, if text is selected, brings it back once things settle.
    func selectionMoved(in view: NSTextView) {
        speakButton?.isHidden = true
        speakButtonWork?.cancel()
        guard view.selectedRange().length > 0, AppState.shared.settings.value.selectionReadButton else { return }
        let work = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view else { return }
            // Still dragging.
            if NSEvent.pressedMouseButtons & 1 != 0 { return self.selectionMoved(in: view) }
            self.showSpeakButton(for: view)
        }
        speakButtonWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func showSpeakButton(for view: NSTextView) {
        guard !view.isHiddenOrHasHiddenAncestor, let area = view.enclosingScrollView, let layout = view.layoutManager,
              let container = view.textContainer else { return }
        let origin = view.textContainerOrigin
        let visible = layout.characterRange(forGlyphRange: layout.glyphRange(
            forBoundingRect: view.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container), actualGlyphRange: nil)
        let selection = view.selectedRanges.map(\.rangeValue).reduce(view.selectedRange()) { NSUnionRange($0, $1) }
        var shown = NSIntersectionRange(visible, selection)
        let text = view.string as NSString
        // A selected line ends with its line break, which sits on no line of its own.
        while shown.length > 0, let last = Unicode.Scalar(text.character(at: NSMaxRange(shown) - 1)),
              CharacterSet.whitespacesAndNewlines.contains(last) { shown.length -= 1 }
        guard shown.length > 0,
              text.rangeOfCharacter(from: .alphanumerics, range: NSRange(location: shown.location, length: min(shown.length, 2000))).location != NSNotFound
        else { return }
        let end = text.rangeOfComposedCharacterSequence(at: NSMaxRange(shown) - 1)
        guard let glyph = layout.extent(ofGlyphs: layout.glyphRange(forCharacterRange: end, actualCharacterRange: nil)) else { return }
        let mark = rootView.convert(glyph.offsetBy(dx: origin.x, dy: origin.y), from: view)
        let bounds = rootView.convert(area.bounds, from: area).insetBy(dx: 6, dy: 6)

        let button = speakButton ?? makeSpeakButton()
        let size = SelectionSpeakButton.size
        // Under the end of the selection, or over it at the bottom of the window.
        var y = mark.minY - size - 2
        if y < bounds.minY { y = min(mark.maxY + 2, bounds.maxY - size) }
        let x = min(max(mark.midX - size / 2, bounds.minX), bounds.maxX - size - 10)
        button.frame = NSRect(x: x.rounded(), y: max(y, bounds.minY).rounded(), width: size, height: size)
        button.isReading = SpeechController.shared.isReading && SpeechController.shared.readsSelection
        button.isHidden = false
    }

    private func makeSpeakButton() -> SelectionSpeakButton {
        let button = SelectionSpeakButton()
        button.onClick = { [weak self] in
            let speech = SpeechController.shared
            if speech.isReading, speech.readsSelection { speech.stop() } else { self?.readSelectionAction(nil) }
        }
        rootView.addSubview(button)
        speakButton = button
        return button
    }
}

extension NSMenu {
    /// A text view's right-click menu with EditIt's reading in place of the system's Speech menu.
    func addReadAloud() {
        if let speech = items.first(where: { $0.submenu?.items.contains { $0.action == #selector(NSTextView.startSpeaking(_:)) } == true }) {
            removeItem(speech)
        }
        if items.last?.isSeparatorItem == false { addItem(.separator()) }
        addItem(withTitle: "Read Selection", action: #selector(EditorWindowController.readSelectionAction(_:)), keyEquivalent: "")
        addItem(withTitle: "Read Aloud", action: #selector(EditorWindowController.readAloudAction(_:)), keyEquivalent: "")
        addItem(withTitle: "Save as Audio…", action: #selector(EditorWindowController.saveAudioAction(_:)), keyEquivalent: "")
        addItem(withTitle: "Dictate", action: #selector(EditorWindowController.dictateAction(_:)), keyEquivalent: "")
    }
}

import AppKit
import EditItCore

/// Menu commands handled by the window (it sits in the responder chain after the text view).
extension EditorWindowController: NSMenuItemValidation {
    // MARK: File

    @objc func closeTabAction(_ sender: Any?) { closeActiveTab() }
    @objc func closeOtherTabsAction(_ sender: Any?) { closeOtherTabs() }
    @objc func saveDocument(_ sender: Any?) { if let document = activeDocument { save(document) } }
    @objc func saveDocumentAs(_ sender: Any?) { if let document = activeDocument { saveAs(document) } }
    @objc func saveAllAction(_ sender: Any?) { saveAll() }
    @objc func revertDocumentToSaved(_ sender: Any?) { revertActive() }
    @objc func nextTab(_ sender: Any?) { selectNextTab() }
    @objc func previousTab(_ sender: Any?) { selectPreviousTab() }

    @objc func revealInFinder(_ sender: Any?) {
        guard let url = activeDocument?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func copyPath(_ sender: Any?) {
        guard let url = activeDocument?.fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    // MARK: View

    @objc func toggleDirectionAction(_ sender: Any?) { toggleDirection() }
    @objc func toggleWrapAction(_ sender: Any?) { toggleWrap() }
    @objc func toggleHighlightAction(_ sender: Any?) { toggleHighlighting() }
    @objc func toggleMarkdownPreviewAction(_ sender: Any?) { toggleMarkdownPreview(split: false) }
    @objc func toggleMarkdownSplitAction(_ sender: Any?) { toggleMarkdownPreview(split: true) }

    // MARK: Lines

    private var text: NSString { editor.textView.string as NSString }
    private var selection: NSRange { editor.textView.selectedRange() }

    private func perform(_ edit: TextEdit?) {
        guard let edit, let document = activeDocument, !document.isReadOnly else { NSSound.beep(); return }
        editor.textView.replace(range: edit.range, with: edit.replacement, selection: edit.selection)
        editor.textView.scrollRangeToVisible(edit.selection)
    }

    @objc func moveLineUp(_ sender: Any?) { perform(LineOperations.moveLines(text, selection: selection, up: true)) }
    @objc func moveLineDown(_ sender: Any?) { perform(LineOperations.moveLines(text, selection: selection, up: false)) }
    @objc func copyLineUp(_ sender: Any?) { perform(LineOperations.duplicateLines(text, selection: selection, up: true)) }
    @objc func copyLineDown(_ sender: Any?) { perform(LineOperations.duplicateLines(text, selection: selection, up: false)) }
    @objc func deleteLine(_ sender: Any?) { perform(LineOperations.deleteLines(text, selection: selection)) }
    @objc func insertLineBelow(_ sender: Any?) { perform(LineOperations.insertLine(text, selection: selection, above: false)) }
    @objc func insertLineAbove(_ sender: Any?) { perform(LineOperations.insertLine(text, selection: selection, above: true)) }
    @objc func indentLines(_ sender: Any?) { editor.textView.shiftLines(right: true) }
    @objc func outdentLines(_ sender: Any?) { editor.textView.shiftLines(right: false) }
    @objc func upperCase(_ sender: Any?) { perform(LineOperations.transformCase(text, selection: selection, upper: true)) }
    @objc func lowerCase(_ sender: Any?) { perform(LineOperations.transformCase(text, selection: selection, upper: false)) }

    @objc func toggleLineComment(_ sender: Any?) {
        guard let document = activeDocument else { return }
        perform(LineOperations.toggleLineComment(text, selection: selection, language: document.language))
    }

    @objc func toggleBlockComment(_ sender: Any?) {
        guard let document = activeDocument else { return }
        perform(LineOperations.toggleBlockComment(text, selection: selection, language: document.language))
    }

    // MARK: Recovery

    /// Opens text saved by crash recovery as an unsaved tab.
    func openRecovered(text: String, path: String?, encoding: TextEncoding, lineEnding: LineEnding,
                       languageID: String, rightToLeft: Bool) {
        let url = path.map { URL(fileURLWithPath: $0) }
        if let url, let existing = documents.firstIndex(where: { $0.fileURL == url.standardizedFileURL }) {
            select(existing)
        } else if let url {
            open([url])
        } else {
            newUntitled()
        }
        guard let document = activeDocument else { return }
        if !document.isLoaded { document.makeEmpty(attributes: editor.style.attributes(for: document)) }
        document.rightToLeft = rightToLeft
        document.detectionPaused = true
        defer { document.detectionPaused = false }
        if let language = LanguageRegistry.language(id: languageID), url == nil { document.language = language }
        document.encoding = encoding
        document.lineEnding = lineEnding
        editor.style.apply(to: document)
        editor.show(document)
        editor.textView.replace(range: NSRange(location: 0, length: document.storage.length), with: text,
                                selection: NSRange(location: 0, length: 0))
        document.markDirty()
        AppDelegate.shared.recovery.documentEdited(document)
    }

    // MARK: Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let document = activeDocument
        let editable = document.map { $0.isLoaded && !$0.isReadOnly } ?? false
        switch item.action {
        case #selector(toggleDirectionAction(_:)):
            item.state = document?.rightToLeft == true ? .on : .off
            return document?.isLoaded == true
        case #selector(toggleWrapAction(_:)):
            item.state = document.map { editor.style.wraps($0) } == true ? .on : .off
            return document?.rightToLeft == false
        case #selector(toggleHighlightAction(_:)):
            item.state = document.map { editor.style.highlights($0) } == true ? .on : .off
            return document?.language.hasHighlighting == true
        case #selector(toggleMarkdownPreviewAction(_:)), #selector(toggleMarkdownSplitAction(_:)):
            let mode = document?.markdownMode ?? .source
            item.state = (item.action == #selector(toggleMarkdownSplitAction(_:)) ? mode == .split : mode == .preview) ? .on : .off
            let kind = document?.language.isSubtitles == true ? "Subtitle" : "Markdown"
            item.title = item.action == #selector(toggleMarkdownSplitAction(_:)) ? "\(kind) Preview to the Side" : "\(kind) Preview"
            return document?.language.hasPreview == true
        case #selector(readAloudAction(_:)):
            item.title = speechShown == .reading ? "Stop Reading" : "Read Aloud"
            return document?.isLoaded == true
        case #selector(readSelectionAction(_:)):
            return selectedTextView != nil
        case #selector(saveAudioAction(_:)):
            item.title = SpeechExporter.shared.isWorking ? "Cancel Saving Audio" : selectedTextView == nil ? "Save as Audio…" : "Save Selection as Audio…"
            return document?.isLoaded == true
        case #selector(pauseReadingAction(_:)):
            item.title = speechShown == .reading && SpeechController.shared.isPaused ? "Resume Reading" : "Pause Reading"
            return speechShown == .reading
        case #selector(dictateAction(_:)):
            item.title = dictationShown == .on ? "Stop Dictating" : "Dictate"
            return editable
        case #selector(revealInFinder(_:)), #selector(copyPath(_:)):
            return document?.fileURL != nil
        case #selector(revertDocumentToSaved(_:)):
            return document?.fileURL != nil && document?.isDirty == true
        case #selector(saveDocument(_:)):
            return document?.isReadOnly == false
        case #selector(nextTab(_:)), #selector(previousTab(_:)), #selector(closeOtherTabsAction(_:)):
            return documents.count > 1
        case #selector(reopenWithEncodingAction(_:)):
            return document?.fileURL != nil
        case #selector(moveLineUp(_:)), #selector(moveLineDown(_:)), #selector(copyLineUp(_:)), #selector(copyLineDown(_:)),
             #selector(deleteLine(_:)), #selector(insertLineBelow(_:)), #selector(insertLineAbove(_:)),
             #selector(indentLines(_:)), #selector(outdentLines(_:)), #selector(toggleLineComment(_:)),
             #selector(toggleBlockComment(_:)), #selector(upperCase(_:)), #selector(lowerCase(_:)):
            return editable && window?.firstResponder === editor.textView
        default:
            return true
        }
    }
}

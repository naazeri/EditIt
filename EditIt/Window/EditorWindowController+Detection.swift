import AppKit
import EditItCore

/// Direction and format follow the text until the user picks them. Edits are judged only when
/// that can change the answer: a paste, the first letters of a document, or an emptied one.
extension Document {
    /// No extension or known file name to tell the format, so the text may.
    var formatFollowsText: Bool {
        guard !languageOverridden else { return false }
        guard let url = fileURL else { return true }
        return url.pathExtension.isEmpty && LanguageRegistry.detect(fileName: url.lastPathComponent) == LanguageRegistry.plainText
    }

    /// Settles format and direction for freshly read text, before it is styled.
    func detect(from file: LoadedFile) {
        let text = file.decoded.text
        if !languageOverridden, let url = fileURL {
            let firstLine = text.prefix(200).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first
            language = LanguageRegistry.detect(fileName: url.lastPathComponent, firstLine: firstLine)
            if language == LanguageRegistry.plainText, formatFollowsText {
                language = ContentDetector.language(of: text) ?? language
            }
        }
        if !directionChosen {
            rightToLeft = language.isProse && !Self.isHeavy(file) && ContentDetector.isRightToLeft(text) == true
        }
    }
}

extension EditorWindowController {
    func detectAfterEdit(_ document: Document, range: NSRange) {
        guard !document.detectionPaused else { return }
        guard !document.directionChosen || document.formatFollowsText else { return }
        let length = document.storage.length
        let isWhole = range.length == length
        let isPaste = range.length >= 8
        guard isWhole || isPaste || length <= 200 else { return }

        var language = document.language
        if document.formatFollowsText, isWhole || (isPaste && language == LanguageRegistry.plainText) {
            language = ContentDetector.language(of: document.string) ?? LanguageRegistry.plainText
        }
        var rightToLeft = document.rightToLeft
        if !document.directionChosen {
            if length == 0 || !language.isProse {
                rightToLeft = false
            } else if !document.isHeavy, let detected = ContentDetector.isRightToLeft(document.string) {
                // Typing may turn a document right to left, but never flips it back midway.
                if detected || isWhole || isPaste { rightToLeft = detected }
            }
        }
        guard language != document.language || rightToLeft != document.rightToLeft else { return }
        // The text storage is still processing the edit; restyle once it's done.
        DispatchQueue.main.async { [weak self, weak document] in
            guard let self, let document, document.isLoaded else { return }
            self.applyDetected(document, language: document.formatFollowsText ? language : document.language,
                               rightToLeft: document.directionChosen ? document.rightToLeft : rightToLeft)
        }
    }

    private func applyDetected(_ document: Document, language: Language, rightToLeft: Bool) {
        let turned = document.rightToLeft != rightToLeft
        guard turned || document.language != language else { return }
        let isActive = document === activeDocument
        document.language = language
        if turned {
            if isActive { editor.captureViewState() }
            document.rightToLeft = rightToLeft
            editor.style.apply(to: document)
            if isActive { editor.show(document) }
        } else if isActive {
            editor.configureForDocument()
        }
        if isActive {
            editor.textView.scrollRangeToVisible(editor.textView.selectedRange())
        }
        documentStyleChanged(document)
        // Last, since a document that just became Markdown takes its view mode above.
        if isActive { updateStatus() }
    }
}

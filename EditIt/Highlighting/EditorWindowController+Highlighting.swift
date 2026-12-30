import AppKit
import EditItCore

/// Colours the visible part of the active document. Colours are layout-manager temporary
/// attributes: they never touch the text storage, undo stack or layout.
@MainActor
final class Highlighter {
    /// Character ranges of the active document already coloured from the current tree.
    var valid = IndexSet()
    weak var document: Document?

    func invalidate() { valid = IndexSet() }
}

extension EditorWindowController {
    private var layoutManager: NSLayoutManager? { editor.textView.layoutManager }

    /// Makes the document's syntax state match its language and highlight setting.
    private func syncSyntax(_ document: Document) {
        let grammarID = document.language.grammar
        let wanted = document.isLoaded && grammarID != nil && editor.style.highlights(document)
            && GrammarLoader.shared.isAvailable(grammarID!)
        if !wanted {
            document.syntax = nil
            return
        }
        if document.syntax?.grammarID == grammarID { return }
        let syntax = SyntaxState(grammarID: grammarID!, document: document)
        syntax.onUpdate = { [weak self, weak document] in
            guard let self, let document, self.activeDocument === document else { return }
            self.highlighter.invalidate()
            self.highlightVisibleRange()
        }
        document.syntax = syntax
    }

    /// Subtitles get no syntax tree: their numbers and times are found line by line.
    private func dimsMarkup(of document: Document) -> Bool {
        document.isLoaded && document.language.isSubtitles && editor.style.highlights(document)
    }

    func highlightDocumentEdited(_ document: Document, range: NSRange, delta: Int) {
        guard document === activeDocument, document.syntax != nil || dimsMarkup(of: document) else { return }
        // Shift what's already coloured; the reparse that follows recolours what changed.
        highlighter.invalidate()
        guard document.syntax == nil else { return }
        // Subtitles need no parsing, only the edit to be over.
        DispatchQueue.main.async { [weak self] in self?.highlightVisibleRange() }
    }

    /// Language, highlighting toggle or text was replaced.
    func highlightDocumentChanged(_ document: Document) {
        syncSyntax(document)
        if document === activeDocument { repaintActive() }
    }

    /// A tab became visible (its text storage now sits in the text view).
    func highlightDocumentShown(_ document: Document) {
        syncSyntax(document)
        repaintActive()
    }

    func highlightStyleChanged() {
        for document in documents where document.isLoaded { syncSyntax(document) }
        repaintActive()
    }

    func teardownHighlighting() {
        for document in documents { document.syntax = nil }
        highlighter.document = nil
    }

    private func repaintActive() {
        guard let layoutManager, let document = activeDocument else { return }
        highlighter.invalidate()
        highlighter.document = document
        let all = NSRange(location: 0, length: layoutManager.textStorage?.length ?? 0)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        highlightVisibleRange()
    }

    /// Colours what's on screen (plus a screen's worth either side) that isn't coloured yet.
    func highlightVisibleRange() {
        guard let layoutManager, let document = activeDocument, highlighter.document === document else { return }
        let syntax = document.syntax
        guard syntax?.isReady == true || dimsMarkup(of: document) else { return }
        let visible = editor.visibleCharacterRange(margin: editor.view.bounds.height)
        guard visible.length > 0 else { return }
        let missing = IndexSet(integersIn: visible.location..<NSMaxRange(visible)).subtracting(highlighter.valid)
        guard !missing.isEmpty else { return }
        let text = document.storage.string as NSString
        let style = editor.style
        for run in missing.rangeView {
            // Whole lines, so tokens cut by the range edge still match their patterns.
            let range = text.lineRange(for: NSRange(location: run.lowerBound, length: run.count))
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            if let syntax {
                for span in syntax.spans(in: range, text: text) {
                    layoutManager.addTemporaryAttribute(.foregroundColor, value: style.color(for: span.kind),
                                                        forCharacterRange: span.range)
                }
            } else {
                for markup in Subtitles.markup(in: text, range: range) {
                    layoutManager.addTemporaryAttribute(.foregroundColor, value: style.color(for: .comment), forCharacterRange: markup)
                }
            }
            highlighter.valid.insert(integersIn: range.location..<NSMaxRange(range))
        }
    }
}

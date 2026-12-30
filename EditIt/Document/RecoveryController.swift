import AppKit
import EditItCore

/// Keeps copies of unsaved documents in Application Support, for two cases:
/// - A crash or force quit: they are written a few seconds after typing stops, and a "running" marker
///   tells the next launch whether the app ended normally. Only after an abnormal end does the app
///   offer to restore them.
/// - Quitting with "Keep unsaved changes when quitting" on: the copies stay, and the next launch opens
///   them again without asking. A copy goes as soon as its document is saved, reverted or closed.
final class RecoveryController {
    private var pending: [UUID: (document: Document, firstEdit: Date)] = [:]
    private var timer: DispatchWorkItem?
    private let store = UnsavedStore(directory: AppPaths.backupsDirectory)
    /// Documents whose copies stay after quitting. Set at the very end; from then on nothing removes
    /// copies any more, since AppKit closes the windows while the app quits.
    private(set) var kept: Set<UUID> = []

    enum Start {
        case normal(kept: [UUID: UnsavedMeta])
        /// The previous run ended abnormally with unsaved documents.
        case crashed
    }

    /// Writes the marker and tells how the previous run ended.
    func startSession() -> Start {
        let marked = FileManager.default.fileExists(atPath: AppPaths.runningMarker.path)
        let marker = "\(getpid()) \(Date().timeIntervalSince1970)"
        try? marker.write(to: AppPaths.runningMarker, atomically: true, encoding: .utf8)
        if marked, !store.isEmpty { return .crashed }
        // A normal end leaves only the copies that were kept.
        return .normal(kept: store.load())
    }

    /// Normal quit: every document was saved, deliberately discarded or kept.
    func endSession() {
        pending.removeAll()
        timer?.cancel()
        store.finish(keeping: kept)
        try? FileManager.default.removeItem(at: AppPaths.runningMarker)
    }

    func clearAll() {
        guard kept.isEmpty else { return }
        pending.removeAll()
        timer?.cancel()
        store.removeAll()
    }

    // MARK: Copies

    func documentEdited(_ document: Document) {
        guard document.isDirty else { return }
        let first = pending[document.id]?.firstEdit ?? Date()
        pending[document.id] = (document, first)
        // 3 s after typing stops, but at least every 30 s while it goes on.
        let wait = Date().timeIntervalSince(first) > 30 ? 0 : 3
        timer?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(wait), execute: work)
    }

    /// Saved, reverted, undone to the saved text or closed: nothing is left to keep.
    func documentSettled(_ document: Document) {
        guard kept.isEmpty else { return }
        pending[document.id] = nil
        store.remove(document.id)
    }

    private func flush() {
        let items = pending.values.map(\.document)
        pending.removeAll()
        for document in items where document.isDirty && document.isLoaded {
            store.write(.init(id: document.id, meta: meta(of: document), text: document.string))
        }
    }

    private func meta(of document: Document) -> UnsavedMeta {
        var meta = UnsavedMeta(path: document.fileURL?.path, title: document.displayName, encoding: document.encoding,
                               lineEnding: document.lineEnding, languageID: document.language.id,
                               rightToLeft: document.rightToLeft, date: Date())
        meta.untitledNumber = document.isUntitled ? document.untitledNumber : nil
        meta.languageOverridden = document.languageOverridden
        meta.directionChosen = document.directionChosen
        meta.highlighting = document.highlightOverride
        meta.wrap = document.wrapOverride
        meta.fileDate = document.fileModificationDate
        meta.fileSize = document.fileSize
        return meta
    }

    /// Quitting without asking: makes sure every document's copy is there and up to date. Most already
    /// are, so usually only the last few seconds are written. False if one couldn't be written.
    func keep(_ documents: [Document]) -> Bool {
        let current = store.current
        // An emptied untitled document has nothing worth keeping.
        let documents = documents.filter { !($0.isUntitled && $0.isLoaded && $0.isEmpty) }
        // Tabs not shown since the last launch still have their copy as it was.
        let items = documents.filter(\.isLoaded).map { document in
            UnsavedStore.Item(id: document.id, meta: meta(of: document),
                              text: pending[document.id] == nil && current.contains(document.id) ? nil : document.string)
        }
        guard documents.allSatisfy({ $0.isLoaded || current.contains($0.id) }), store.writeNow(items) else { return false }
        kept = Set(documents.map(\.id))
        return true
    }

    /// The text of a kept document.
    func text(of document: Document) -> (text: String, longestLine: Int, size: Int)? { store.text(of: document.id) }

    // MARK: Restoring after a crash

    func offerRecovery() {
        let entries = store.load().compactMap { id, meta in store.text(of: id).map { (meta, $0.text) } }
            .sorted { $0.0.date < $1.0.date }
        guard !entries.isEmpty else { return clearAll() }
        let alert = NSAlert()
        alert.messageText = "EditIt quit unexpectedly."
        alert.informativeText = entries.count == 1
            ? "Do you want to restore the unsaved changes to “\(entries[0].0.title)”?"
            : "Do you want to restore \(entries.count) documents with unsaved changes?"
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Discard")
        let response = alert.runModal()
        clearAll()
        guard response == .alertFirstButtonReturn else { return }
        let app = AppDelegate.shared!
        let window = app.currentWindow ?? app.newWindow()
        for (meta, text) in entries {
            window.openRecovered(text: text, path: meta.path, encoding: meta.encoding, lineEnding: meta.lineEnding,
                                 languageID: meta.languageID, rightToLeft: meta.rightToLeft)
        }
    }
}

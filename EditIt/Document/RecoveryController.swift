import AppKit
import EditItCore

/// Crash and force-quit protection. Unsaved documents are copied to Application Support a few
/// seconds after typing stops; a "running" marker tells the next launch whether the app ended
/// normally. Only after an abnormal end does the app offer to restore those copies.
final class RecoveryController {
    nonisolated struct Meta: Codable, Sendable {
        var path: String?
        var title: String
        var encoding: TextEncoding
        var lineEnding: LineEnding
        var languageID: String
        var rightToLeft: Bool
        var date: Date
    }

    private var pending: [UUID: (document: Document, firstEdit: Date)] = [:]
    private var timer: DispatchWorkItem?
    private let queue = DispatchQueue(label: "app.editit.backup", qos: .utility)
    private var directory: URL { AppPaths.backupsDirectory }

    /// Writes the marker; true if the previous run ended abnormally with unsaved documents.
    func startSession() -> Bool {
        let fm = FileManager.default
        let crashed = fm.fileExists(atPath: AppPaths.runningMarker.path)
            && !((try? fm.contentsOfDirectory(atPath: directory.path))?.filter { $0.hasSuffix(".json") }.isEmpty ?? true)
        let marker = "\(getpid()) \(Date().timeIntervalSince1970)"
        try? marker.write(to: AppPaths.runningMarker, atomically: true, encoding: .utf8)
        if !crashed { clearAll() }
        return crashed
    }

    /// Normal quit: every document was saved or deliberately discarded.
    func endSession() {
        clearAll()
        try? FileManager.default.removeItem(at: AppPaths.runningMarker)
    }

    func clearAll() {
        pending.removeAll()
        timer?.cancel()
        let dir = directory
        queue.async { try? FileManager.default.removeItem(at: dir) }
    }

    // MARK: Backups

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

    func documentSaved(_ document: Document) { remove(document.id) }
    func documentClosed(_ document: Document) { remove(document.id) }

    private func remove(_ id: UUID) {
        pending[id] = nil
        let dir = directory
        queue.async {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id.uuidString).txt"))
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id.uuidString).json"))
        }
    }

    private func flush() {
        let items = pending.values.map(\.document)
        pending.removeAll()
        let dir = directory
        for document in items where document.isDirty && document.isLoaded {
            let text = document.string
            let meta = Meta(path: document.fileURL?.path, title: document.displayName, encoding: document.encoding,
                            lineEnding: document.lineEnding, languageID: document.language.id,
                            rightToLeft: document.rightToLeft, date: Date())
            let id = document.id.uuidString
            queue.async {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: dir.appendingPathComponent("\(id).txt"), options: .atomic)
                try? JSONFile.save(meta, to: dir.appendingPathComponent("\(id).json"), pretty: false)
            }
        }
    }

    // MARK: Restoring

    func offerRecovery() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
        let entries: [(Meta, String)] = names.filter { $0.hasSuffix(".json") }.compactMap { name in
            let base = directory.appendingPathComponent(name).deletingPathExtension()
            guard let meta = JSONFile.load(Meta.self, from: base.appendingPathExtension("json")),
                  let data = try? Data(contentsOf: base.appendingPathExtension("txt")) else { return nil }
            return (meta, String(decoding: data, as: UTF8.self))
        }.sorted { $0.0.date < $1.0.date }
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

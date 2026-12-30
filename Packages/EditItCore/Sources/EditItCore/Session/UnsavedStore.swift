import Foundation

/// What a copy of unsaved text needs, besides the text, to become the same document again.
public struct UnsavedMeta: Codable, Equatable, Sendable {
    /// Nil for an untitled document.
    public var path: String?
    public var title: String
    public var encoding: TextEncoding
    public var lineEnding: LineEnding
    public var languageID: String
    public var rightToLeft: Bool
    public var date: Date
    // Older copies have none of these.
    public var untitledNumber: Int?
    public var languageOverridden: Bool?
    public var directionChosen: Bool?
    public var highlighting: Bool?
    public var wrap: Bool?
    /// The file as the document last knew it, to notice that another app changed it meanwhile.
    public var fileDate: Date?
    public var fileSize: Int64?

    public init(path: String?, title: String, encoding: TextEncoding, lineEnding: LineEnding, languageID: String,
                rightToLeft: Bool, date: Date) {
        self.path = path
        self.title = title
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.languageID = languageID
        self.rightToLeft = rightToLeft
        self.date = date
    }
}

/// Copies of unsaved documents in a folder: `<id>.txt` with the text and `<id>.json` about it.
/// Everything runs in order on one queue, so a removal never overtakes the write before it.
public final class UnsavedStore: @unchecked Sendable {
    public struct Item: Sendable {
        public var id: UUID
        public var meta: UnsavedMeta
        /// Nil when the copy already there has this text.
        public var text: String?

        public init(id: UUID, meta: UnsavedMeta, text: String?) {
            self.id = id
            self.meta = meta
            self.text = text
        }
    }

    private let directory: URL
    private let queue = DispatchQueue(label: "app.editit.backup", qos: .utility)
    /// Copies known to be whole. Only touched on the queue.
    private var written: Set<UUID> = []

    public init(directory: URL) { self.directory = directory }

    private func textFile(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).txt") }
    private func metaFile(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    // MARK: Writing

    /// Writes a copy in the background.
    public func write(_ item: Item) {
        queue.async { try? self.store(item) }
    }

    /// Writes copies right away; false if any of them couldn't be written.
    public func writeNow(_ items: [Item]) -> Bool {
        queue.sync {
            do {
                for item in items { try store(item) }
                return true
            } catch {
                return false
            }
        }
    }

    private func store(_ item: Item) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let text = item.text {
            written.remove(item.id)
            try Data(text.utf8).write(to: textFile(item.id), options: .atomic)
        }
        try JSONFile.save(item.meta, to: metaFile(item.id), pretty: false)
        written.insert(item.id)
    }

    /// The copies that hold the text last given for them.
    public var current: Set<UUID> {
        queue.sync { written.filter { FileManager.default.fileExists(atPath: textFile($0).path) } }
    }

    // MARK: Removing

    public func remove(_ id: UUID) {
        queue.async { self.delete(id) }
    }

    private func delete(_ id: UUID) {
        written.remove(id)
        // The one that makes it a copy goes first.
        try? FileManager.default.removeItem(at: metaFile(id))
        try? FileManager.default.removeItem(at: textFile(id))
    }

    public func removeAll() {
        queue.async { self.deleteAll() }
    }

    private func deleteAll() {
        written.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Removes everything but these copies, and waits until that is done.
    public func finish(keeping kept: Set<UUID>) {
        queue.sync {
            guard !kept.isEmpty else { return deleteAll() }
            let names = Set(kept.flatMap { [textFile($0).lastPathComponent, metaFile($0).lastPathComponent] })
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where !names.contains(name) {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    // MARK: Reading

    public var isEmpty: Bool {
        queue.sync { !((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.contains { $0.hasSuffix(".json") } ?? false) }
    }

    /// The copies there are, without their text.
    public func load() -> [UUID: UnsavedMeta] {
        queue.sync {
            var found: [UUID: UnsavedMeta] = [:]
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasSuffix(".json") {
                guard let id = UUID(uuidString: String(name.dropLast(5))),
                      let meta = JSONFile.load(UnsavedMeta.self, from: metaFile(id)),
                      FileManager.default.fileExists(atPath: textFile(id).path) else { continue }
                found[id] = meta
                written.insert(id)
            }
            return found
        }
    }

    /// The text of a copy, with the longest line in bytes.
    public func text(of id: UUID) -> (text: String, longestLine: Int, size: Int)? {
        queue.sync {
            guard let data = try? Data(contentsOf: textFile(id)) else { return nil }
            return (String(decoding: data, as: UTF8.self), TextCodec.longestLine(data), data.count)
        }
    }
}

extension SessionState {
    /// The windows and tabs to open again. Tabs with a kept copy always come back; the others when
    /// `reopening`, if their file still exists. Copies no tab mentions are left in `kept`.
    public func restorable(kept: inout [UUID: UnsavedMeta], reopening: Bool, exists: (String) -> Bool) -> [WindowState] {
        var result: [WindowState] = []
        let mentioned = Set(windows.flatMap(\.tabs).compactMap(\.unsaved))
        for window in windows {
            var tabs: [TabState] = [], active = 0
            for (index, tab) in window.tabs.enumerated() {
                var tab = tab
                if let id = tab.unsaved, kept.removeValue(forKey: id) == nil { tab.unsaved = nil }
                // The session wasn't saved after the copy was made; the file still says where it goes.
                if tab.unsaved == nil, !tab.path.isEmpty,
                   let id = kept.first(where: { $0.value.path == tab.path && !mentioned.contains($0.key) })?.key {
                    kept[id] = nil
                    tab.unsaved = id
                }
                guard tab.unsaved != nil || (reopening && !tab.path.isEmpty && exists(tab.path)) else { continue }
                if index == window.activeIndex { active = tabs.count }
                tabs.append(tab)
            }
            if !tabs.isEmpty { result.append(WindowState(tabs: tabs, activeIndex: active)) }
        }
        return result
    }
}

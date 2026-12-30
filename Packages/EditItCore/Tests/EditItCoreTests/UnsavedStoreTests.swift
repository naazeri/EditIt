import Foundation
import Testing
@testable import EditItCore

@Suite struct UnsavedStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unsaved-\(UUID().uuidString)")

    private func meta(_ path: String? = nil) -> UnsavedMeta {
        var meta = UnsavedMeta(path: path, title: "Untitled 3", encoding: .utf8, lineEnding: .crlf, languageID: "markdown",
                               rightToLeft: true, date: Date())
        meta.untitledNumber = 3
        meta.fileDate = Date(timeIntervalSinceReferenceDate: 812_345_678.123456789)
        return meta
    }

    @Test func keepsTextAndMetaExactly() {
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID(), text = "\u{FEFF}سلام\tEditIt\r\nنیم‌فاصله 👩‍💻\n\n", meta = meta("/tmp/a.md")
        #expect(UnsavedStore(directory: folder).writeNow([.init(id: id, meta: meta, text: text)]))
        let next = UnsavedStore(directory: folder)
        #expect(next.current.isEmpty)
        #expect(next.load() == [id: meta])
        #expect(next.current == [id])
        #expect(Array(next.text(of: id)!.text.utf8) == Array(text.utf8))
    }

    @Test func finishLeavesOnlyKept() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = UnsavedStore(directory: folder), kept = UUID(), other = UUID()
        store.write(.init(id: kept, meta: meta(), text: "a"))
        store.write(.init(id: other, meta: meta(), text: "b"))
        store.finish(keeping: [kept])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        #expect(Set(store.load().keys) == [kept])
        // Without new text, the copy keeps the one it has.
        #expect(store.writeNow([.init(id: kept, meta: meta("/x"), text: nil)]))
        #expect(store.text(of: kept)?.text == "a")
        store.remove(kept)
        #expect(store.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        store.finish(keeping: [])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func failedWriteIsReported() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder)  // a file where the folder should be
        let store = UnsavedStore(directory: folder)
        #expect(!store.writeNow([.init(id: UUID(), meta: meta(), text: "a")]))
        #expect(store.current.isEmpty)
    }

    @Test func restorableTabs() throws {
        let a = UUID(), gone = UUID(), lost = UUID(), late = UUID()
        let session = SessionState(windows: [
            WindowState(tabs: [TabState(path: "/missing"), TabState(path: "", unsaved: gone), TabState(path: "/file"),
                               TabState(path: "", unsaved: a), TabState(path: "/late")], activeIndex: 3),
            WindowState(tabs: [TabState(path: "/missing")], activeIndex: 0),
        ])
        let decoded = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(session))
        #expect(decoded == session)
        let copies = [a: meta(), lost: meta(), late: meta("/late")]
        var kept = copies
        let all = session.restorable(kept: &kept, reopening: true) { $0 != "/missing" }
        #expect(all == [WindowState(tabs: [TabState(path: "/file"), TabState(path: "", unsaved: a), TabState(path: "/late", unsaved: late)],
                                    activeIndex: 1)])
        #expect(Set(kept.keys) == [lost])
        // Without reopening files, only the unsaved ones come back.
        kept = copies
        #expect(session.restorable(kept: &kept, reopening: false) { _ in true }.flatMap(\.tabs).map(\.unsaved) == [a, late])
        // After a crash there are no kept copies to go by.
        kept = [:]
        #expect(session.restorable(kept: &kept, reopening: true) { $0 == "/file" }.flatMap(\.tabs) == [TabState(path: "/file")])
    }

    @Test func settingIsOffByDefault() throws {
        #expect(!AppSettings().keepUnsavedChanges)
        var on = AppSettings()
        on.keepUnsavedChanges = true
        #expect(on.looksLike(AppSettings()))
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).keepUnsavedChanges)
    }
}

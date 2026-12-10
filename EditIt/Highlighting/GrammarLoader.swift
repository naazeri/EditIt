import Foundation
import os
import SwiftTreeSitter

/// Loads Tree-sitter grammars on first use. Each grammar is its own dylib in
/// Contents/Frameworks/Grammars, so languages nobody opens cost nothing.
nonisolated final class GrammarLoader: Sendable {
    static let shared = GrammarLoader()

    struct Grammar: Sendable {
        let id: String
        let language: Language
        let query: Query?
    }

    private let cache = OSAllocatedUnfairLock<[String: Grammar?]>(initialState: [:])
    private let log = Logger(subsystem: "app.editit.EditIt", category: "grammar")

    /// Whether the app ships a grammar for this id (cheap: a file check, no loading).
    func isAvailable(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: libraryURL(id).path)
    }

    /// The grammar and its highlight query; nil if it isn't bundled or fails to load.
    /// Safe to call from any thread; the first call for a language does the loading.
    func grammar(_ id: String) -> Grammar? {
        if let cached = cache.withLock({ $0[id] }) { return cached }
        let loaded = load(id)
        cache.withLock { $0[id] = loaded }
        return loaded
    }

    private func libraryURL(_ id: String) -> URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/Grammars/libtree-sitter-\(id).dylib")
    }

    private func load(_ id: String) -> Grammar? {
        let path = libraryURL(id).path
        guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            if FileManager.default.fileExists(atPath: path) {
                log.error("dlopen \(id, privacy: .public): \(String(cString: dlerror()), privacy: .public)")
            }
            return nil
        }
        let symbol = "tree_sitter_" + id.replacingOccurrences(of: "-", with: "_")
        guard let entry = dlsym(handle, symbol) else {
            log.error("missing \(symbol, privacy: .public)")
            return nil
        }
        typealias LanguageFunction = @convention(c) () -> OpaquePointer
        let language = Language(language: unsafeBitCast(entry, to: LanguageFunction.self)())
        let queryURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Grammars/\(id)/highlights.scm")
        var query: Query?
        do {
            query = try Query(language: language, url: queryURL)
        } catch {
            log.error("query \(id, privacy: .public): \(String(describing: error), privacy: .public)")
        }
        return Grammar(id: id, language: language, query: query)
    }

    /// Loads every bundled grammar and compiles its query; used by scripts/check-grammars.sh.
    func checkAll(ids: [String]) -> [(id: String, ok: Bool, detail: String)] {
        ids.map { id in
            guard isAvailable(id) else { return (id, false, "not bundled") }
            let start = Date()
            guard let grammar = grammar(id) else { return (id, false, "failed to load") }
            let ms = Date().timeIntervalSince(start) * 1000
            guard let query = grammar.query else { return (id, false, "query failed to compile") }
            return (id, true, String(format: "ABI %d, %d patterns, loaded in %.1f ms", grammar.language.ABIVersion, query.patternCount, ms))
        }
    }
}

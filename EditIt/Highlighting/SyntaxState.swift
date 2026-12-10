import AppKit
import EditItCore
import os
import SwiftTreeSitter

/// A document's syntax tree. Edits are applied to the tree right away (so highlights shift with
/// the text); reparsing happens on a background queue against an immutable copy of the text.
@MainActor
final class SyntaxState {
    let grammarID: String
    private(set) var grammar: GrammarLoader.Grammar?
    /// The newest tree, with every edit made since its parse already applied.
    private(set) var tree: MutableTree?
    /// Called on the main thread whenever a new tree is installed.
    var onUpdate: (() -> Void)?

    private weak var document: Document?
    private let worker = ParserBox()
    private var parsing = false
    private var parseAgain = false
    private var scheduled = false
    /// Edits made while a background parse runs; replayed on its result.
    private var editsDuringParse: [InputEdit] = []

    private static let queue = DispatchQueue(label: "app.editit.syntax", qos: .userInitiated)

    init(grammarID: String, document: Document) {
        self.grammarID = grammarID
        self.document = document
        scheduleParse()
    }

    var isReady: Bool { tree != nil && grammar?.query != nil }

    /// Records a text edit. Offsets and columns are UTF-16 units; tree-sitter counts bytes.
    func edit(start: Int, oldEnd: Int, newEnd: Int, startPoint: (row: Int, column: Int),
              oldEndPoint: (row: Int, column: Int), newEndPoint: (row: Int, column: Int)) {
        func point(_ p: (row: Int, column: Int)) -> Point { Point(row: p.row, column: p.column * 2) }
        let edit = InputEdit(startByte: start * 2, oldEndByte: oldEnd * 2, newEndByte: newEnd * 2,
                             startPoint: point(startPoint), oldEndPoint: point(oldEndPoint),
                             newEndPoint: point(newEndPoint))
        tree?.edit(edit)
        if parsing { editsDuringParse.append(edit) }
        scheduleParse()
    }

    private func scheduleParse() {
        guard !scheduled else { return }
        scheduled = true
        // Big files: wait for a pause in typing; small ones reparse on the next turn of the loop.
        let delay: TimeInterval = (document?.storage.length ?? 0) > 1_000_000 ? 0.15 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.parse()
        }
    }

    private func parse() {
        guard let document, document.isLoaded else { return }
        if parsing { parseAgain = true; return }
        parsing = true
        editsDuringParse = []
        let snapshot = document.storage.mutableString.copy() as! NSString
        let oldTree = tree?.copy()
        let id = grammarID
        let worker = worker
        let job = UnsafeSendable(snapshot)
        Self.queue.async {
            let result = worker.parse(id: id, text: job.value, oldTree: oldTree)
            DispatchQueue.main.async { [weak self] in
                self?.finish(result)
            }
        }
    }

    private func finish(_ result: ParseResult) {
        parsing = false
        grammar = result.grammar
        if let parsed = result.tree?.value {
            for edit in editsDuringParse { parsed.edit(edit) }
            tree = parsed
        }
        editsDuringParse = []
        if parseAgain {
            parseAgain = false
            parse()
        }
        onUpdate?()
    }

    // MARK: Highlights

    struct Span {
        let range: NSRange
        let kind: TokenKind
    }

    /// Highlight spans intersecting `range`, ordered so that applying them in turn gives the
    /// right result: inner nodes over outer ones, and for the same node the earliest pattern.
    func spans(in range: NSRange, text: NSString) -> [Span] {
        guard let tree, let query = grammar?.query, let root = tree.rootNode else { return [] }
        let cursor = query.execute(node: root, in: tree)
        cursor.setRange(range)
        cursor.matchLimit = 256
        let length = text.length
        let context = Predicate.Context(textProvider: { r, _ in
            NSMaxRange(r) <= length ? text.substring(with: r) : nil
        })
        var found: [(range: NSRange, kind: TokenKind, pattern: Int)] = []
        for match in cursor.resolve(with: context) {
            for capture in match.captures {
                guard let name = capture.name, let kind = TokenKind.from(capture: name) else { continue }
                let clipped = NSIntersectionRange(capture.range, range)
                if clipped.length > 0 { found.append((clipped, kind, match.patternIndex)) }
            }
        }
        found.sort { a, b in
            if a.range.location != b.range.location { return a.range.location < b.range.location }
            if a.range.length != b.range.length { return a.range.length > b.range.length }
            return a.pattern > b.pattern
        }
        return found.map { Span(range: $0.range, kind: $0.kind) }
    }
}

/// Wraps a value that is only ever touched by one thread at a time.
nonisolated struct UnsafeSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

nonisolated struct ParseResult: Sendable {
    let grammar: GrammarLoader.Grammar?
    let tree: UnsafeSendable<MutableTree>?
}

/// The parser, used only on the syntax queue.
nonisolated final class ParserBox: @unchecked Sendable {
    private var parser: Parser?
    private static let log = Logger(subsystem: "app.editit.EditIt", category: "syntax")

    func parse(id: String, text: NSString, oldTree: Tree?) -> ParseResult {
        guard let grammar = GrammarLoader.shared.grammar(id) else { return ParseResult(grammar: nil, tree: nil) }
        if parser == nil {
            let parser = Parser()
            try? parser.setLanguage(grammar.language)
            // A safety net for pathological input; normal files parse far faster.
            parser.timeout = 30
            self.parser = parser
        }
        guard let parser else { return ParseResult(grammar: grammar, tree: nil) }
        let length = text.length
        let started = Date()
        defer {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            Self.log.debug("parsed \(id, privacy: .public) in \(ms) ms")
        }
        let chunk = 16 * 1024
        let tree = parser.parse(tree: oldTree) { byteOffset, _ in
            let start = byteOffset / 2
            guard start < length else { return nil }
            let count = min(chunk, length - start)
            var data = Data(count: count * 2)
            data.withUnsafeMutableBytes { raw in
                text.getCharacters(raw.baseAddress!.assumingMemoryBound(to: unichar.self),
                                   range: NSRange(location: start, length: count))
            }
            return data
        }
        return ParseResult(grammar: grammar, tree: tree.map { UnsafeSendable($0) })
    }
}

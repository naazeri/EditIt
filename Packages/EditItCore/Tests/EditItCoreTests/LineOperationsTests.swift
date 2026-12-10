import Foundation
import Testing
@testable import EditItCore

private let python = LanguageRegistry.language(id: "python")!
private let javascript = LanguageRegistry.language(id: "javascript")!

@Suite struct LineOperationsTests {
    private let text = "one\ntwo\nthree\n" as NSString

    @Test func moveLineDown() throws {
        let edit = try #require(LineOperations.moveLines(text, selection: NSRange(location: 1, length: 0), up: false))
        #expect(edit.apply(to: text as String) == "two\none\nthree\n")
        #expect(edit.selection == NSRange(location: 5, length: 0))
    }

    @Test func moveFirstLineUpDoesNothing() {
        #expect(LineOperations.moveLines(text, selection: NSRange(location: 0, length: 0), up: true) == nil)
    }

    @Test func moveLastLineWithoutNewlineUp() throws {
        let edit = try #require(LineOperations.moveLines("a\nb" as NSString, selection: NSRange(location: 2, length: 0), up: true))
        #expect(edit.apply(to: "a\nb") == "b\na")
    }

    @Test func duplicate() {
        let edit = LineOperations.duplicateLines(text, selection: NSRange(location: 5, length: 0), up: false)
        #expect(edit.apply(to: text as String) == "one\ntwo\ntwo\nthree\n")
    }

    @Test func deleteLines() {
        let edit = LineOperations.deleteLines(text, selection: NSRange(location: 2, length: 4))
        #expect(edit.apply(to: text as String) == "three\n")
    }

    @Test func toggleLineCommentRoundTrip() throws {
        let source = "def f():\n    return 1\n"
        let all = NSRange(location: 0, length: (source as NSString).length)
        let commented = try #require(LineOperations.toggleLineComment(source as NSString, selection: all, language: python))
        let once = commented.apply(to: source)
        #expect(once == "# def f():\n#     return 1\n")
        let back = try #require(LineOperations.toggleLineComment(once as NSString, selection: NSRange(location: 0, length: (once as NSString).length), language: python))
        #expect(back.apply(to: once) == source)
    }

    @Test func blockCommentWhenNoLineComment() throws {
        let css = try #require(LanguageRegistry.language(id: "css"))
        let source = "a { color: red; }"
        let edit = try #require(LineOperations.toggleLineComment(source as NSString, selection: NSRange(location: 0, length: 0), language: css))
        #expect(edit.apply(to: source).hasPrefix("/*"))
        _ = javascript
    }

    @Test func upperCase() throws {
        let edit = try #require(LineOperations.transformCase("hello world" as NSString, selection: NSRange(location: 0, length: 5), upper: true))
        #expect(edit.apply(to: "hello world") == "HELLO world")
    }
}

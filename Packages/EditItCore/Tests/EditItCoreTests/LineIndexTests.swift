import Foundation
import Testing
@testable import EditItCore

@Suite struct LineIndexTests {
    @Test func buildsFromStringAndNSString() {
        let text = "one\ntwo\n\nfour"
        #expect(LineIndex(text).starts == [0, 4, 8, 9])
        #expect(LineIndex(text as NSString) == LineIndex(text))
        #expect(LineIndex("").lineCount == 1)
    }

    @Test func lookups() {
        let index = LineIndex("one\ntwo\n\nfour")
        #expect(index.line(containing: 0) == 0)
        #expect(index.line(containing: 3) == 0)
        #expect(index.line(containing: 4) == 1)
        #expect(index.line(containing: 8) == 2)
        #expect(index.line(containing: 100) == 3)
        #expect(index.start(ofLine: 3) == 9)
        #expect(index.start(ofLine: 99) == 9)
    }

    /// Random edits must leave the index equal to one rebuilt from scratch.
    @Test func incrementalEditsMatchRebuild() {
        var generator = SystemRandomNumberGenerator()
        let pieces = ["", "a", "\n", "ab\ncd", "\n\n", "سلام\n", "x\ny\nz"]
        var text = "start\nof\nthe text\n" as NSString
        var index = LineIndex(text)
        for _ in 0..<500 {
            let location = Int.random(in: 0...text.length, using: &generator)
            let length = Int.random(in: 0...min(6, text.length - location), using: &generator)
            let replacement = pieces.randomElement(using: &generator)!
            let range = NSRange(location: location, length: length)
            index.replace(range: range, with: replacement)
            text = text.replacingCharacters(in: range, with: replacement) as NSString
            #expect(index == LineIndex(text))
            if index != LineIndex(text) { break }
        }
    }
}

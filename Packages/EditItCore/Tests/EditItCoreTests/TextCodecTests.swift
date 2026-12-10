import Foundation
import Testing
@testable import EditItCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct TextCodecTests {
    @Test func persianWindows1256() throws {
        let data = try fixture("persian-windows1256.txt")
        let expected = String(decoding: try fixture("persian-windows1256.expected.txt"), as: UTF8.self)
        #expect(TextCodec.detectEncoding(data) == .windows1256)
        let decoded = try TextCodec.decode(data)
        #expect(decoded.text == expected)
        // Saving writes the same bytes back.
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: decoded.lineEnding) == data)
    }

    @Test func utf16WithBOM() throws {
        let data = try fixture("utf16le-bom.txt")
        let decoded = try TextCodec.decode(data)
        #expect(decoded.encoding == .utf16LE)
        #expect(decoded.text == "Hello\nسلام\n")
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: .lf) == data)
    }

    @Test func utf16WithoutBOM() throws {
        let decoded = try TextCodec.decode(try fixture("utf16be-nobom.txt"))
        #expect(decoded.text == "plain ascii text\nsecond line\n")
        #expect(decoded.encoding.encoding == .utf16BigEndian)
    }

    @Test func utf8() throws {
        let decoded = try TextCodec.decode(try fixture("utf8.txt"))
        #expect(decoded.encoding == .utf8)
        #expect(decoded.text == "café — ✓ سلام\n")
    }

    @Test func crlfIsNormalizedAndRestored() throws {
        let data = try fixture("crlf.txt")
        let decoded = try TextCodec.decode(data)
        #expect(decoded.text == "one\ntwo\nthree\n")
        #expect(decoded.lineEnding == .crlf)
        #expect(!decoded.hasMixedLineEndings)
        #expect(try TextCodec.encode(decoded.text, encoding: decoded.encoding, lineEnding: decoded.lineEnding) == data)
    }

    @Test func mixedLineEndings() throws {
        let decoded = try TextCodec.decode(try fixture("mixed-endings.txt"))
        #expect(decoded.text == "one\ntwo\nthree\n")
        #expect(decoded.hasMixedLineEndings)
    }

    @Test func binaryDetection() throws {
        #expect(TextCodec.looksBinary(try fixture("binary.bin")))
        #expect(!TextCodec.looksBinary(try fixture("persian-windows1256.txt")))
        #expect(!TextCodec.looksBinary(try fixture("utf16be-nobom.txt")))
        #expect(!TextCodec.looksBinary(try fixture("utf8.txt")))
    }

    @Test func cannotEncodePersianAsLatin1() {
        #expect(!TextCodec.canEncode("سلام", as: .windows1252))
        #expect(TextCodec.canEncode("سلام", as: .utf8))
    }

    @Test func prefixDoesNotSplitUTF8Characters() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editit-prefix-\(UUID()).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("ab سلام".utf8).write(to: url)
        // "ab " is 3 bytes; each Persian letter 2: a limit of 6 lands inside "ل".
        let prefix = try TextCodec.readPrefix(of: url, limit: 6)
        #expect(String(data: prefix, encoding: .utf8) != nil)
    }
}

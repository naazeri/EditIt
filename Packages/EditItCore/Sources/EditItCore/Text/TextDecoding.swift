import Foundation

/// File contents ready for the editor: text with "\n" line endings, plus what is needed to write
/// the file back the way it was.
public struct DecodedText: Sendable {
    public var text: String
    public var encoding: TextEncoding
    public var lineEnding: LineEnding
    public var hasMixedLineEndings: Bool
    /// In bytes of the source, a cheap stand-in for characters.
    public var longestLine: Int

    public init(text: String, encoding: TextEncoding, lineEnding: LineEnding, hasMixedLineEndings: Bool, longestLine: Int) {
        self.text = text
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.hasMixedLineEndings = hasMixedLineEndings
        self.longestLine = longestLine
    }
}

public enum TextDecodingError: Error, LocalizedError {
    case cannotDecode(TextEncoding)
    case cannotEncode(TextEncoding)

    public var errorDescription: String? {
        switch self {
        case .cannotDecode(let encoding): "The file can't be read as \(encoding.label)."
        case .cannotEncode(let encoding): "Some characters can't be saved in \(encoding.label)."
        }
    }
}

public enum TextCodec {
    // MARK: Detection

    /// Detection order: byte order mark, the encoding macOS recorded in the file's extended
    /// attributes, valid UTF-8, BOM-less UTF-16, then a guess between Windows-1256 and -1252.
    public static func detectEncoding(_ data: Data, recorded: TextEncoding? = nil) -> TextEncoding {
        if let bom = encodingFromBOM(data) { return bom }
        if let recorded, recorded.isUnicode == false || recorded.encoding == .utf8 {
            if data.withUnsafeBytes({ String(bytes: $0, encoding: recorded.encoding) }) != nil { return recorded }
        }
        // Before UTF-8: the NUL bytes of BOM-less UTF-16 are valid UTF-8 too.
        if let utf16 = bomlessUTF16(data) { return utf16 }
        if isValidUTF8(data) { return .utf8 }
        return guessSingleByte(data)
    }

    public static func encodingFromBOM(_ data: Data) -> TextEncoding? {
        let b = [UInt8](data.prefix(4))
        if b.count >= 4, b[0] == 0xFF, b[1] == 0xFE, b[2] == 0, b[3] == 0 { return .utf32LE }
        if b.count >= 4, b[0] == 0, b[1] == 0, b[2] == 0xFE, b[3] == 0xFF { return .utf32BE }
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { return .utf8BOM }
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return .utf16LE }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return .utf16BE }
        return nil
    }

    /// `com.apple.TextEncoding` looks like "utf-8;134217984" (name; CFStringEncoding).
    public static func encodingFromExtendedAttribute(_ value: String) -> TextEncoding? {
        guard let number = value.split(separator: ";").last.flatMap({ UInt32($0) }) else { return nil }
        let ns = CFStringConvertEncodingToNSStringEncoding(number)
        guard ns != UInt(kCFStringEncodingInvalidId) else { return nil }
        return TextEncoding(String.Encoding(rawValue: ns))
    }

    public static func isValidUTF8(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            let n = bytes.count
            while i < n {
                // Skip ASCII eight bytes at a time.
                if i + 8 <= n {
                    let word = UnsafeRawPointer(bytes.baseAddress! + i).loadUnaligned(as: UInt64.self)
                    if word & 0x8080_8080_8080_8080 == 0 { i += 8; continue }
                }
                let b = bytes[i]
                if b < 0x80 { i += 1; continue }
                let length: Int
                if b & 0xE0 == 0xC0 { length = 2; if b < 0xC2 { return false } }
                else if b & 0xF0 == 0xE0 { length = 3 }
                else if b & 0xF8 == 0xF0 { length = 4; if b > 0xF4 { return false } }
                else { return false }
                // A sequence cut off at the end of a partial read still counts as valid.
                if i + length > n { return (i + 1..<n).allSatisfy { bytes[$0] & 0xC0 == 0x80 } }
                for k in 1..<length where bytes[i + k] & 0xC0 != 0x80 { return false }
                i += length
            }
            return true
        }
    }

    /// UTF-16 without a byte order mark shows up as a zero in every other byte of ASCII text.
    static func bomlessUTF16(_ data: Data) -> TextEncoding? {
        let sample = [UInt8](data.prefix(8192))
        guard sample.count >= 4 else { return nil }
        var evenZeros = 0, oddZeros = 0
        for (i, b) in sample.enumerated() where b == 0 {
            if i % 2 == 0 { evenZeros += 1 } else { oddZeros += 1 }
        }
        let half = sample.count / 2
        if oddZeros > half * 4 / 10, evenZeros < half / 20 { return TextEncoding(.utf16LittleEndian) }
        if evenZeros > half * 4 / 10, oddZeros < half / 20 { return TextEncoding(.utf16BigEndian) }
        return nil
    }

    /// Persian and Arabic text in Windows-1256 is almost all high bytes, and uses bytes that
    /// Windows-1252 leaves undefined (پ 0x81, چ 0x8D, گ 0x90); Western text has few high bytes.
    static func guessSingleByte(_ data: Data) -> TextEncoding {
        let sample = data.prefix(65_536)
        var high = 0, letters = 0, persianOnly = 0
        for b in sample {
            if b >= 0x80 {
                high += 1
                if b == 0x81 || b == 0x8D || b == 0x8E || b == 0x90 || b == 0x98 { persianOnly += 1 }
            } else if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
                letters += 1
            }
        }
        if persianOnly > 0 || (high > 8 && high * 2 > letters) { return .windows1256 }
        return .windows1252
    }

    // MARK: Binary and line scans

    /// NUL bytes (outside UTF-16) or lots of control characters in the first 8 KB.
    public static func looksBinary(_ data: Data) -> Bool {
        if encodingFromBOM(data) != nil { return false }
        let sample = data.prefix(8192)
        guard !sample.isEmpty else { return false }
        if bomlessUTF16(data) != nil { return false }
        var controls = 0
        for b in sample {
            if b == 0 { return true }
            if b < 0x20, b != 0x09, b != 0x0A, b != 0x0D, b != 0x0C, b != 0x1B { controls += 1 }
        }
        return controls * 10 > sample.count
    }

    /// Longest line in bytes, found with memchr so multi-megabyte files take milliseconds.
    public static func longestLine(_ data: Data) -> Int {
        data.withUnsafeBytes { raw -> Int in
            guard var p = raw.baseAddress else { return 0 }
            let end = p + raw.count
            var longest = 0
            while p < end {
                if let nl = memchr(p, 0x0A, end - p) {
                    longest = max(longest, UnsafeRawPointer(nl) - p)
                    p = UnsafeRawPointer(nl) + 1
                } else {
                    longest = max(longest, end - p)
                    break
                }
            }
            return longest
        }
    }

    // MARK: Decode / encode

    public static func decode(_ data: Data, encoding: TextEncoding? = nil, recorded: TextEncoding? = nil) throws -> DecodedText {
        let encoding = encoding ?? detectEncoding(data, recorded: recorded)
        var body = data
        let bomLength = encodingFromBOM(data).map { $0.encoding == encoding.encoding ? $0.bom.count : 0 } ?? 0
        if bomLength > 0 { body = data.dropFirst(bomLength) }
        var text: String
        if encoding.encoding == .utf8 {
            text = String(decoding: body, as: UTF8.self)
        } else if encoding == .windows1256 {
            text = Windows1256.decode(body)
        } else {
            guard let decoded = String(data: body, encoding: encoding.encoding) else {
                throw TextDecodingError.cannotDecode(encoding)
            }
            text = decoded
        }
        var resolved = encoding
        resolved.hasBOM = bomLength > 0
        let (ending, mixed) = detectLineEnding(text)
        // utf8.contains: as a Character, "\r" never matches the single grapheme "\r\n".
        if text.utf8.contains(0x0D) { text = normalizeLineEndings(text) }
        let longest = encoding.encoding == .utf8 ? longestLine(body) : longestLine(Data(text.utf8))
        return DecodedText(text: text, encoding: resolved, lineEnding: ending, hasMixedLineEndings: mixed, longestLine: longest)
    }

    /// Converts "\n" back to the file's line ending and adds the byte order mark.
    public static func encode(_ text: String, encoding: TextEncoding, lineEnding: LineEnding) throws -> Data {
        let output = lineEnding == .lf ? text : text.replacingOccurrences(of: "\n", with: lineEnding.string)
        if encoding == .windows1256 {
            guard let body = Windows1256.encode(output) else { throw TextDecodingError.cannotEncode(encoding) }
            return body
        }
        guard let body = output.data(using: encoding.encoding, allowLossyConversion: false) else {
            throw TextDecodingError.cannotEncode(encoding)
        }
        let bom = encoding.bom
        return bom.isEmpty ? body : Data(bom) + body
    }

    public static func canEncode(_ text: String, as encoding: TextEncoding) -> Bool {
        if encoding == .windows1256 { return Windows1256.encode(text) != nil }
        return encoding.isUnicode || text.canBeConverted(to: encoding.encoding)
    }

    /// The most common line ending, and whether the file mixes them.
    public static func detectLineEnding(_ text: String) -> (LineEnding, Bool) {
        var lf = 0, crlf = 0, cr = 0
        var previousCR = false
        for unit in text.utf8 {
            if unit == 0x0A {
                if previousCR { crlf += 1; cr -= 1 } else { lf += 1 }
                previousCR = false
            } else if unit == 0x0D {
                cr += 1
                previousCR = true
            } else {
                previousCR = false
            }
        }
        let kinds = [lf, crlf, cr].filter { $0 > 0 }.count
        let ending: LineEnding = crlf > lf && crlf >= cr ? .crlf : (cr > lf && cr > crlf ? .cr : .lf)
        return (ending, kinds > 1)
    }

    public static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Reads the first `limit` bytes of a file, cut back to the last complete line.
    public static func readPrefix(of url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: limit) ?? Data()
        if let lastNewline = data.lastIndex(of: 0x0A), lastNewline > data.startIndex + limit / 2 {
            data = data.prefix(upTo: lastNewline + 1)
        } else {
            data = trimIncompleteUTF8(data)
        }
        return data
    }

    /// Drops a UTF-8 character cut in half at the end of a partial read.
    static func trimIncompleteUTF8(_ data: Data) -> Data {
        var start = data.endIndex
        var steps = 0
        while start > data.startIndex, steps < 4 {
            start -= 1
            steps += 1
            let b = data[start]
            if b < 0x80 { return data }
            if b >= 0xC0 {
                let length = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : 2
                return data.endIndex - start < length ? data.prefix(upTo: start) : data
            }
        }
        return data
    }
}

/// Windows-1256 as Windows itself maps it today. macOS's converter still uses the 1998 table, where
/// 0x98 (ک, the Persian kaf in nearly every Persian file) is undefined, so it rejects whole files.
enum Windows1256 {
    /// Unicode scalar for each byte 0x80...0xFF.
    static let high: [UInt32] = {
        let cf = CFStringEncoding(CFStringEncodings.windowsArabic.rawValue)
        return (0x80...0xFF).map { (byte: Int) -> UInt32 in
            if byte == 0x98 { return 0x06A9 }
            var b = UInt8(byte)
            let string = CFStringCreateWithBytes(nil, &b, 1, cf, false) as String?
            return string?.unicodeScalars.first?.value ?? 0xFFFD
        }
    }()

    static let reverse: [UInt32: UInt8] = {
        var map: [UInt32: UInt8] = [:]
        for (i, scalar) in high.enumerated() where scalar != 0xFFFD { map[scalar] = UInt8(0x80 + i) }
        // Arabic yeh and kaf stand in for their Persian forms, as Windows does.
        map[0x06CC] = map[0x06CC] ?? map[0x064A]
        return map
    }()

    static func decode(_ data: Data) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(data.count)
        for b in data {
            let value = b < 0x80 ? UInt32(b) : high[Int(b) - 0x80]
            scalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
        }
        return String(scalars)
    }

    static func encode(_ text: String) -> Data? {
        var out = Data()
        out.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            if scalar.value < 0x80 { out.append(UInt8(scalar.value)); continue }
            guard let b = reverse[scalar.value] else { return nil }
            out.append(b)
        }
        return out
    }
}

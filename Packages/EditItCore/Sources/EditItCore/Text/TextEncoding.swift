import Foundation

public enum LineEnding: String, Codable, CaseIterable, Sendable {
    case lf, crlf, cr

    public var string: String {
        switch self {
        case .lf: "\n"
        case .crlf: "\r\n"
        case .cr: "\r"
        }
    }

    public var label: String { rawValue.uppercased() }

    public var title: String {
        switch self {
        case .lf: "LF (macOS, Linux)"
        case .crlf: "CRLF (Windows)"
        case .cr: "CR (Classic Mac)"
        }
    }
}

/// A text encoding plus whether the file starts with a byte order mark.
public struct TextEncoding: Hashable, Codable, Sendable {
    public var rawValue: UInt
    public var hasBOM: Bool

    public init(_ encoding: String.Encoding, hasBOM: Bool = false) {
        rawValue = encoding.rawValue
        self.hasBOM = hasBOM
    }

    public var encoding: String.Encoding { String.Encoding(rawValue: rawValue) }

    public static let utf8 = TextEncoding(.utf8)
    public static let utf8BOM = TextEncoding(.utf8, hasBOM: true)
    public static let utf16LE = TextEncoding(.utf16LittleEndian, hasBOM: true)
    public static let utf16BE = TextEncoding(.utf16BigEndian, hasBOM: true)
    public static let utf32LE = TextEncoding(.utf32LittleEndian, hasBOM: true)
    public static let utf32BE = TextEncoding(.utf32BigEndian, hasBOM: true)
    public static let windows1256 = TextEncoding(cf: CFStringEncoding(CFStringEncodings.windowsArabic.rawValue))
    public static let iso88596 = TextEncoding(cf: CFStringEncoding(CFStringEncodings.isoLatinArabic.rawValue))
    public static let windows1252 = TextEncoding(.windowsCP1252)
    public static let isoLatin1 = TextEncoding(.isoLatin1)
    public static let macRoman = TextEncoding(.macOSRoman)
    public static let windows1251 = TextEncoding(.windowsCP1251)
    public static let koi8r = TextEncoding(cf: CFStringEncoding(CFStringEncodings.KOI8_R.rawValue))
    public static let shiftJIS = TextEncoding(.shiftJIS)
    public static let gb18030 = TextEncoding(cf: CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    public static let big5 = TextEncoding(cf: CFStringEncoding(CFStringEncodings.big5.rawValue))
    public static let eucKR = TextEncoding(cf: CFStringEncoding(CFStringEncodings.EUC_KR.rawValue))
    public static let windows1253 = TextEncoding(.windowsCP1253)
    public static let windows1254 = TextEncoding(.windowsCP1254)
    public static let windows1255 = TextEncoding(cf: CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue))

    public init(cf: CFStringEncoding, hasBOM: Bool = false) {
        rawValue = UInt(CFStringConvertEncodingToNSStringEncoding(cf))
        self.hasBOM = hasBOM
    }

    /// The encodings offered in "Reopen with Encoding" / "Save with Encoding".
    public static let common: [TextEncoding] = [
        .utf8, .utf8BOM, .utf16LE, .utf16BE, .windows1256, .iso88596, .windows1252, .isoLatin1, .macRoman,
        .windows1251, .koi8r, .windows1253, .windows1254, .windows1255, .shiftJIS, .gb18030, .big5, .eucKR,
    ]

    public var isUnicode: Bool {
        [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian, .utf16, .utf32LittleEndian, .utf32BigEndian, .utf32]
            .contains(encoding)
    }

    /// Status bar label: UTF-8, UTF-16 LE, Windows-1256 …
    public var label: String {
        switch self {
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8 with BOM"
        case .utf16LE, TextEncoding(.utf16LittleEndian): return "UTF-16 LE"
        case .utf16BE, TextEncoding(.utf16BigEndian): return "UTF-16 BE"
        case .utf32LE, TextEncoding(.utf32LittleEndian): return "UTF-32 LE"
        case .utf32BE, TextEncoding(.utf32BigEndian): return "UTF-32 BE"
        case .windows1256: return "Windows-1256 (Arabic/Persian)"
        case .iso88596: return "ISO 8859-6 (Arabic)"
        case .windows1252: return "Windows-1252 (Western)"
        case .isoLatin1: return "ISO 8859-1 (Latin 1)"
        case .macRoman: return "Mac Roman"
        case .windows1251: return "Windows-1251 (Cyrillic)"
        case .koi8r: return "KOI8-R (Cyrillic)"
        case .windows1253: return "Windows-1253 (Greek)"
        case .windows1254: return "Windows-1254 (Turkish)"
        case .windows1255: return "Windows-1255 (Hebrew)"
        case .shiftJIS: return "Shift JIS (Japanese)"
        case .gb18030: return "GB 18030 (Chinese)"
        case .big5: return "Big5 (Traditional Chinese)"
        case .eucKR: return "EUC-KR (Korean)"
        default:
            let cf = CFStringConvertNSStringEncodingToEncoding(rawValue)
            return (CFStringGetNameOfEncoding(cf) as String?) ?? "Encoding \(rawValue)"
        }
    }

    /// Short form for the status bar.
    public var shortLabel: String {
        switch self {
        case .windows1256: "Windows-1256"
        case .windows1252: "Windows-1252"
        default: label.components(separatedBy: " (").first ?? label
        }
    }

    var bom: [UInt8] {
        guard hasBOM else { return [] }
        switch encoding {
        case .utf8: return [0xEF, 0xBB, 0xBF]
        case .utf16LittleEndian: return [0xFF, 0xFE]
        case .utf16BigEndian: return [0xFE, 0xFF]
        case .utf32LittleEndian: return [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BigEndian: return [0x00, 0x00, 0xFE, 0xFF]
        default: return []
        }
    }
}

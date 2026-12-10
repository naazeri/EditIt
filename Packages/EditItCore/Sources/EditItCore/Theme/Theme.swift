import Foundation

/// An sRGB colour, 0xRRGGBB plus alpha.
public struct RGBA: Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(_ hex: UInt32, alpha: Double = 1) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
        self.alpha = alpha
    }
}

/// Syntax token kinds. Tree-sitter capture names map onto these by their first component
/// (`keyword.function` → keyword, `string.special` → string).
public enum TokenKind: String, CaseIterable, Sendable {
    case keyword, string, comment, number, function, type, variable, constant, `operator`, punctuation
    case property, tag, attribute, heading, link, emphasis, strong, escape, label, module, regexp

    /// Maps a capture name to a token kind; nil means "plain text colour".
    public static func from(capture: String) -> TokenKind? {
        if let direct = cache[capture] { return direct }
        let parts = capture.split(separator: ".")
        guard let head = parts.first else { return nil }
        switch head {
        case "keyword", "conditional", "repeat", "include", "exception", "storageclass": return .keyword
        case "string", "character": return parts.contains("escape") ? .escape : (parts.contains("regex") || parts.contains("regexp") ? .regexp : .string)
        case "comment": return .comment
        case "number", "float", "boolean": return parts.first == "boolean" ? .constant : .number
        case "function", "method", "constructor": return .function
        case "type": return .type
        case "variable", "parameter": return parts.contains("builtin") ? .constant : (parts.contains("member") ? .property : .variable)
        case "constant": return .constant
        case "operator": return .operator
        case "punctuation": return .punctuation
        case "property", "field": return .property
        case "tag": return .tag
        case "attribute": return .attribute
        case "label": return .label
        case "module", "namespace": return .module
        case "escape": return .escape
        case "embedded": return nil
        case "text", "markup":
            guard parts.count > 1 else { return nil }
            switch parts[1] {
            case "title", "heading": return .heading
            case "uri", "link", "reference": return .link
            case "emphasis", "italic": return .emphasis
            case "strong", "bold": return .strong
            case "literal", "raw": return .string
            case "quote": return .comment
            case "list": return .punctuation
            default: return nil
            }
        default: return nil
        }
    }

    private static let cache: [String: TokenKind] = [:]
}

public struct Theme: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let isDark: Bool
    public let background: RGBA
    public let foreground: RGBA
    public let gutterForeground: RGBA
    public let gutterActiveForeground: RGBA
    public let currentLine: RGBA
    public let selection: RGBA
    public let cursor: RGBA
    public let findHighlight: RGBA
    public let tokens: [TokenKind: RGBA]

    public func color(for kind: TokenKind) -> RGBA { tokens[kind] ?? foreground }
}

public enum Themes {
    public static let all: [Theme] = [mangoLight, paper, sand, mangoDark, midnight, graphite]
    public static var light: [Theme] { all.filter { !$0.isDark } }
    public static var dark: [Theme] { all.filter(\.isDark) }

    public static func theme(id: String, dark: Bool) -> Theme {
        all.first { $0.id == id && $0.isDark == dark } ?? (dark ? mangoDark : mangoLight)
    }

    public static let mangoLight = Theme(
        id: "mango-light", name: "Mango Light", isDark: false,
        background: RGBA(0xFFFCF7), foreground: RGBA(0x2B2620),
        gutterForeground: RGBA(0xB3A897), gutterActiveForeground: RGBA(0x5C5245),
        currentLine: RGBA(0xFFF1DC), selection: RGBA(0xFFD9A3), cursor: RGBA(0xE8730C),
        findHighlight: RGBA(0xFFE066),
        tokens: [
            .keyword: RGBA(0xC2410C), .string: RGBA(0x4D7C0F), .comment: RGBA(0x9A8F80), .number: RGBA(0xB45309),
            .function: RGBA(0x1D4ED8), .type: RGBA(0x7C3AED), .variable: RGBA(0x2B2620), .constant: RGBA(0xB45309),
            .operator: RGBA(0x78350F), .punctuation: RGBA(0x6B6157), .property: RGBA(0x0E7490), .tag: RGBA(0xC2410C),
            .attribute: RGBA(0xA16207), .heading: RGBA(0xC2410C), .link: RGBA(0x1D4ED8), .emphasis: RGBA(0x7C3AED),
            .strong: RGBA(0x9A3412), .escape: RGBA(0xBE185D), .label: RGBA(0x0E7490), .module: RGBA(0x7C3AED),
            .regexp: RGBA(0xBE185D),
        ])

    public static let paper = Theme(
        id: "paper", name: "Paper", isDark: false,
        background: RGBA(0xFFFFFF), foreground: RGBA(0x1F2328),
        gutterForeground: RGBA(0xA0A7B0), gutterActiveForeground: RGBA(0x424A53),
        currentLine: RGBA(0xF4F6F8), selection: RGBA(0xC8DDF7), cursor: RGBA(0x1F2328),
        findHighlight: RGBA(0xFFF1A8),
        tokens: [
            .keyword: RGBA(0xCF222E), .string: RGBA(0x0A3069), .comment: RGBA(0x6E7781), .number: RGBA(0x0550AE),
            .function: RGBA(0x8250DF), .type: RGBA(0x953800), .variable: RGBA(0x1F2328), .constant: RGBA(0x0550AE),
            .operator: RGBA(0xCF222E), .punctuation: RGBA(0x57606A), .property: RGBA(0x0550AE), .tag: RGBA(0x116329),
            .attribute: RGBA(0x0550AE), .heading: RGBA(0x0550AE), .link: RGBA(0x0A3069), .emphasis: RGBA(0x1F2328),
            .strong: RGBA(0x1F2328), .escape: RGBA(0x116329), .label: RGBA(0x953800), .module: RGBA(0x953800),
            .regexp: RGBA(0x116329),
        ])

    public static let sand = Theme(
        id: "sand", name: "Sand", isDark: false,
        background: RGBA(0xF6F1E7), foreground: RGBA(0x433A2F),
        gutterForeground: RGBA(0xB0A590), gutterActiveForeground: RGBA(0x6B604F),
        currentLine: RGBA(0xEEE6D6), selection: RGBA(0xE3D3B2), cursor: RGBA(0x8A5A1E),
        findHighlight: RGBA(0xF5D76E),
        tokens: [
            .keyword: RGBA(0x8E3B2E), .string: RGBA(0x5B7530), .comment: RGBA(0x9C917D), .number: RGBA(0xA4631B),
            .function: RGBA(0x2F6690), .type: RGBA(0x7A4E8C), .variable: RGBA(0x433A2F), .constant: RGBA(0xA4631B),
            .operator: RGBA(0x8E3B2E), .punctuation: RGBA(0x7A6E5D), .property: RGBA(0x2D7A6E), .tag: RGBA(0x8E3B2E),
            .attribute: RGBA(0xA4631B), .heading: RGBA(0x8E3B2E), .link: RGBA(0x2F6690), .emphasis: RGBA(0x7A4E8C),
            .strong: RGBA(0x8E3B2E), .escape: RGBA(0xA8436E), .label: RGBA(0x2D7A6E), .module: RGBA(0x7A4E8C),
            .regexp: RGBA(0xA8436E),
        ])

    public static let mangoDark = Theme(
        id: "mango-dark", name: "Mango Dark", isDark: true,
        background: RGBA(0x1C1914), foreground: RGBA(0xEDE4D6),
        gutterForeground: RGBA(0x5E554A), gutterActiveForeground: RGBA(0xC9BBA6),
        currentLine: RGBA(0x26221B), selection: RGBA(0x5A3F1C), cursor: RGBA(0xFFA64D),
        findHighlight: RGBA(0x7A5A12),
        tokens: [
            .keyword: RGBA(0xFF9F43), .string: RGBA(0xB5D57B), .comment: RGBA(0x7D7262), .number: RGBA(0xF7C873),
            .function: RGBA(0x7CB7FF), .type: RGBA(0xC3A6FF), .variable: RGBA(0xEDE4D6), .constant: RGBA(0xF7C873),
            .operator: RGBA(0xFFB86B), .punctuation: RGBA(0xA89C8A), .property: RGBA(0x6FD3C7), .tag: RGBA(0xFF9F43),
            .attribute: RGBA(0xF7C873), .heading: RGBA(0xFFB15E), .link: RGBA(0x7CB7FF), .emphasis: RGBA(0xC3A6FF),
            .strong: RGBA(0xFFB15E), .escape: RGBA(0xFF7AB6), .label: RGBA(0x6FD3C7), .module: RGBA(0xC3A6FF),
            .regexp: RGBA(0xFF7AB6),
        ])

    public static let midnight = Theme(
        id: "midnight", name: "Midnight", isDark: true,
        background: RGBA(0x0F1420), foreground: RGBA(0xD6DEEB),
        gutterForeground: RGBA(0x4A556B), gutterActiveForeground: RGBA(0xA9B6CC),
        currentLine: RGBA(0x161D2D), selection: RGBA(0x24395C), cursor: RGBA(0x82AAFF),
        findHighlight: RGBA(0x5C4B12),
        tokens: [
            .keyword: RGBA(0xC792EA), .string: RGBA(0xA3D98F), .comment: RGBA(0x5F6E8A), .number: RGBA(0xF78C6C),
            .function: RGBA(0x82AAFF), .type: RGBA(0xFFCB6B), .variable: RGBA(0xD6DEEB), .constant: RGBA(0xF78C6C),
            .operator: RGBA(0x89DDFF), .punctuation: RGBA(0x8A9BB8), .property: RGBA(0x80CBC4), .tag: RGBA(0xF07178),
            .attribute: RGBA(0xFFCB6B), .heading: RGBA(0x82AAFF), .link: RGBA(0x89DDFF), .emphasis: RGBA(0xC792EA),
            .strong: RGBA(0xF78C6C), .escape: RGBA(0x89DDFF), .label: RGBA(0x80CBC4), .module: RGBA(0xFFCB6B),
            .regexp: RGBA(0x89DDFF),
        ])

    public static let graphite = Theme(
        id: "graphite", name: "Graphite", isDark: true,
        background: RGBA(0x1E1E1E), foreground: RGBA(0xD4D4D4),
        gutterForeground: RGBA(0x5A5A5A), gutterActiveForeground: RGBA(0xBDBDBD),
        currentLine: RGBA(0x262626), selection: RGBA(0x3A4A5E), cursor: RGBA(0xE0E0E0),
        findHighlight: RGBA(0x5E5214),
        tokens: [
            .keyword: RGBA(0xE88AB0), .string: RGBA(0xC3D9A0), .comment: RGBA(0x767676), .number: RGBA(0xE6B673),
            .function: RGBA(0x8EC1E8), .type: RGBA(0x9ED8CF), .variable: RGBA(0xD4D4D4), .constant: RGBA(0xE6B673),
            .operator: RGBA(0xC8C8C8), .punctuation: RGBA(0x9A9A9A), .property: RGBA(0xA9C7E8), .tag: RGBA(0xE88AB0),
            .attribute: RGBA(0xE6B673), .heading: RGBA(0x8EC1E8), .link: RGBA(0x9ED8CF), .emphasis: RGBA(0xD9A8E8),
            .strong: RGBA(0xE6B673), .escape: RGBA(0xD9A8E8), .label: RGBA(0x9ED8CF), .module: RGBA(0x9ED8CF),
            .regexp: RGBA(0xD9A8E8),
        ])
}

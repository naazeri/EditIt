import AppKit
import EditItCore

extension RGBA {
    var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// Font, line height and colours for the editor, derived from Settings and the current theme.
/// Rebuilt when either changes; documents then get the new attributes in one pass.
final class EditorStyle {
    let settings: AppSettings
    let theme: Theme
    let font: NSFont
    let lineHeight: CGFloat
    let baselineOffset: CGFloat
    let digitWidth: CGFloat
    let foreground: NSColor
    let background: NSColor
    private let tokenColors: [TokenKind: NSColor]

    init(settings: AppSettings, dark: Bool) {
        self.settings = settings
        let theme = Themes.theme(id: dark ? settings.darkTheme : settings.lightTheme, dark: dark)
        self.theme = theme
        font = Self.makeFont(name: settings.fontName, size: settings.effectiveFontSize)
        let natural = ceil(font.ascender - font.descender + font.leading)
        lineHeight = ceil(natural * settings.lineSpacing)
        baselineOffset = floor((lineHeight - natural) / 2)
        digitWidth = ("8" as NSString).size(withAttributes: [.font: font]).width
        foreground = theme.foreground.color
        background = theme.background.color
        tokenColors = Dictionary(uniqueKeysWithValues: TokenKind.allCases.map { ($0, theme.color(for: $0).color) })
    }

    /// The chosen font, falling back to the system font for scripts it lacks (Persian, Arabic).
    static func makeFont(name: String, size: Double) -> NSFont {
        let base = (name.isEmpty ? nil : NSFont(name: name, size: size)) ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        // Monospaced fonts stretch Persian letters to their fixed width; fall back to the
        // system's Arabic-script font explicitly.
        let cascade = [
            NSFontDescriptor(fontAttributes: [.family: ".SF Arabic"]),
            NSFontDescriptor(name: "GeezaPro", size: size),
            NSFont.systemFont(ofSize: size).fontDescriptor,
        ]
        let descriptor = base.fontDescriptor.addingAttributes([.cascadeList: cascade])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    func color(for kind: TokenKind) -> NSColor { tokenColors[kind] ?? foreground }

    func paragraphStyle(rightToLeft: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        style.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
        style.alignment = .natural
        style.tabStops = []
        style.defaultTabInterval = CGFloat(settings.tabSize) * digitWidth
        style.lineBreakMode = .byWordWrapping
        return style
    }

    func attributes(rightToLeft: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: font,
            .foregroundColor: foreground,
            .paragraphStyle: paragraphStyle(rightToLeft: rightToLeft),
            .baselineOffset: baselineOffset,
        ]
    }

    func attributes(for document: Document) -> [NSAttributedString.Key: Any] {
        attributes(rightToLeft: document.rightToLeft)
    }

    /// Re-applies font and direction to a whole document (one attribute run, so this is cheap).
    func apply(to document: Document) {
        guard document.isLoaded, document.storage.length > 0 else { return }
        let storage = document.storage
        let undo = document.undoManager
        undo.disableUndoRegistration()
        storage.beginEditing()
        storage.setAttributes(attributes(for: document), range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
        undo.enableUndoRegistration()
    }

    func wraps(_ document: Document) -> Bool {
        if document.rightToLeft { return true }
        if let override = document.wrapOverride { return override }
        switch settings.wrapMode {
        case .always: return true
        case .never: return false
        case .byLanguage: return document.language.isProse
        }
    }

    func highlights(_ document: Document) -> Bool {
        if let override = document.highlightOverride { return override }
        return settings.syntaxHighlighting && !document.isHeavy
    }
}

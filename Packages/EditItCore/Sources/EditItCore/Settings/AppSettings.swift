import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// When long lines wrap at the window edge.
public enum WrapMode: String, Codable, CaseIterable, Sendable {
    /// On for prose (plain text, Markdown), off for code.
    case byLanguage
    case always
    case never

    public var title: String {
        switch self {
        case .byLanguage: "Text and Markdown only"
        case .always: "Always"
        case .never: "Never"
        }
    }
}

public enum MarkdownMode: String, Codable, CaseIterable, Sendable {
    case source, preview, split
}

/// How the text shows what is being read aloud.
public enum ReadAloudMarker: String, Codable, CaseIterable, Sendable {
    case sentenceAndWord, sentence, word, underline, cursor, none

    public var title: String {
        switch self {
        case .sentenceAndWord: "Sentence and Word"
        case .sentence: "Sentence"
        case .word: "Word"
        case .underline: "Underline"
        case .cursor: "Moving Cursor"
        case .none: "Nothing"
        }
    }
}

/// Where the player sits while something is read aloud.
public enum PlayerPlace: String, Codable, CaseIterable, Sendable {
    case bottomBar, floating, row

    public var title: String {
        switch self {
        case .bottomBar: "In the Bottom Bar"
        case .floating: "Floating over the Text"
        case .row: "In a Row of Its Own"
        }
    }
}

/// What the voice can be saved as.
public enum AudioFileFormat: String, Codable, CaseIterable, Sendable {
    case m4a, ogg, mp3

    public var title: String {
        switch self {
        case .m4a: "M4A (AAC)"
        case .ogg: "OGG (Opus)"
        case .mp3: "MP3"
        }
    }
}

public enum UpdateInterval: String, Codable, CaseIterable, Sendable {
    case daily, weekly, monthly

    public var seconds: TimeInterval {
        switch self {
        case .daily: 86_400
        case .weekly: 604_800
        case .monthly: 2_592_000
        }
    }

    public var title: String { rawValue.capitalized }
}

/// All user settings. Decoding is lenient: a missing or malformed field falls back to its default,
/// so settings files from older or newer versions always load.
public struct AppSettings: Codable, Equatable, Sendable {
    // Appearance
    public var appearance: AppearanceMode = .system
    public var lightTheme = "mango-light"
    public var darkTheme = "mango-dark"

    // Font. An empty name means the system monospaced font.
    public var fontName = ""
    public var fontSize = 13.0
    /// Set by ⌘+ / ⌘−, cleared by ⌘0. Added to `fontSize`.
    public var fontZoom = 0.0
    public var lineSpacing = 1.25

    // Editor
    public var showLineNumbers = true
    public var highlightCurrentLine = true
    public var syntaxHighlighting = true
    public var wrapMode: WrapMode = .byLanguage
    public var tabSize = 4
    public var insertSpaces = true
    public var autoIndent = true
    public var trimTrailingWhitespaceOnSave = false
    public var ensureFinalNewlineOnSave = false

    // Files
    /// Reopen the tabs that were open when the app last closed.
    public var restoreSession = true
    /// Quitting doesn't ask about unsaved changes; they are back, still unsaved, at the next launch.
    public var keepUnsavedChanges = false
    /// Files above this size open partly, read-only, until "Load Entire File".
    public var largeFileThresholdMB = 10
    /// Markdown files open in the mode used last.
    public var markdownMode: MarkdownMode = .source
    /// The same for subtitles.
    public var subtitleMode: MarkdownMode = .source
    /// Whether the Markdown preview colours `inline code` and puts a box behind it.
    public var previewCodeHighlight = false
    /// A Split button between Raw and Preview. Without it, ⌘- or ⌥-click on the other one shows both.
    public var splitButton = true

    // Read Aloud
    /// Selected text gets a small button that reads it.
    public var selectionReadButton = true
    /// How fast the player goes; the voice keeps its pitch.
    public var readAloudSpeed = 1.0
    public var readAloudMarker = ReadAloudMarker.sentenceAndWord
    /// How many seconds the player's two buttons go.
    public var readAloudBack = 10
    public var readAloudForward = 10
    public static let readAloudSkips = 1...60
    public var playerPlace = PlayerPlace.bottomBar
    /// The one chosen last for saving the voice.
    public var audioFormat = AudioFileFormat.m4a
    public static let readAloudSpeeds = [0.75, 1, 1.25, 1.5, 1.75, 2]

    // Dictation. No language: the one this Mac seems to be used in.
    public var dictationLanguage: DictationText.Language?

    // App
    /// Closing the last window keeps the app running in the Dock, so the next file opens at once.
    public var keepRunningAfterLastWindowClosed = true

    // Updates
    public var checkForUpdates = true
    public var updateInterval: UpdateInterval = .daily

    public init() {}

    public var effectiveFontSize: Double { Self.clampFontSize(fontSize + fontZoom) }

    public static func clampFontSize(_ size: Double) -> Double { min(max(size, 6), 72) }

    public static func clampSkip(_ seconds: Int) -> Int { min(max(seconds, readAloudSkips.lowerBound), readAloudSkips.upperBound) }

    /// Whether the text looks the same with both: they differ at most in the player, the Markdown view
    /// or the bottom bar's buttons.
    public func looksLike(_ other: AppSettings) -> Bool {
        var same = self
        same.keepUnsavedChanges = other.keepUnsavedChanges
        same.markdownMode = other.markdownMode
        same.subtitleMode = other.subtitleMode
        same.splitButton = other.splitButton
        same.selectionReadButton = other.selectionReadButton
        same.readAloudSpeed = other.readAloudSpeed
        same.readAloudMarker = other.readAloudMarker
        same.readAloudBack = other.readAloudBack
        same.readAloudForward = other.readAloudForward
        same.playerPlace = other.playerPlace
        same.audioFormat = other.audioFormat
        same.dictationLanguage = other.dictationLanguage
        return same == other
    }

    public mutating func sanitize() {
        fontSize = Self.clampFontSize(fontSize)
        fontZoom = Self.clampFontSize(fontSize + fontZoom) - fontSize
        lineSpacing = min(max(lineSpacing, 1.0), 2.5)
        tabSize = min(max(tabSize, 1), 16)
        readAloudSpeed = min(max(readAloudSpeed, Self.readAloudSpeeds.first!), Self.readAloudSpeeds.last!)
        readAloudBack = Self.clampSkip(readAloudBack)
        readAloudForward = Self.clampSkip(readAloudForward)
        largeFileThresholdMB = min(max(largeFileThresholdMB, 1), 2048)
    }

    enum CodingKeys: String, CodingKey {
        case appearance, lightTheme, darkTheme
        case fontName, fontSize, fontZoom, lineSpacing
        case showLineNumbers, highlightCurrentLine, syntaxHighlighting, wrapMode, tabSize, insertSpaces, autoIndent
        case trimTrailingWhitespaceOnSave, ensureFinalNewlineOnSave
        case restoreSession, keepUnsavedChanges, largeFileThresholdMB, markdownMode, subtitleMode
        case splitButton, selectionReadButton, previewCodeHighlight, readAloudSpeed, readAloudMarker, dictationLanguage
        case readAloudBack, readAloudForward, playerPlace, audioFormat
        case keepRunningAfterLastWindowClosed
        case checkForUpdates, updateInterval
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let d = AppSettings()
        appearance = value(.appearance, d.appearance)
        lightTheme = value(.lightTheme, d.lightTheme)
        darkTheme = value(.darkTheme, d.darkTheme)
        fontName = value(.fontName, d.fontName)
        fontSize = value(.fontSize, d.fontSize)
        fontZoom = value(.fontZoom, d.fontZoom)
        lineSpacing = value(.lineSpacing, d.lineSpacing)
        showLineNumbers = value(.showLineNumbers, d.showLineNumbers)
        highlightCurrentLine = value(.highlightCurrentLine, d.highlightCurrentLine)
        syntaxHighlighting = value(.syntaxHighlighting, d.syntaxHighlighting)
        wrapMode = value(.wrapMode, d.wrapMode)
        tabSize = value(.tabSize, d.tabSize)
        insertSpaces = value(.insertSpaces, d.insertSpaces)
        autoIndent = value(.autoIndent, d.autoIndent)
        trimTrailingWhitespaceOnSave = value(.trimTrailingWhitespaceOnSave, d.trimTrailingWhitespaceOnSave)
        ensureFinalNewlineOnSave = value(.ensureFinalNewlineOnSave, d.ensureFinalNewlineOnSave)
        restoreSession = value(.restoreSession, d.restoreSession)
        keepUnsavedChanges = value(.keepUnsavedChanges, d.keepUnsavedChanges)
        largeFileThresholdMB = value(.largeFileThresholdMB, d.largeFileThresholdMB)
        markdownMode = value(.markdownMode, d.markdownMode)
        subtitleMode = value(.subtitleMode, d.subtitleMode)
        selectionReadButton = value(.selectionReadButton, d.selectionReadButton)
        readAloudSpeed = value(.readAloudSpeed, d.readAloudSpeed)
        readAloudMarker = value(.readAloudMarker, d.readAloudMarker)
        readAloudBack = value(.readAloudBack, d.readAloudBack)
        readAloudForward = value(.readAloudForward, d.readAloudForward)
        playerPlace = value(.playerPlace, d.playerPlace)
        audioFormat = value(.audioFormat, d.audioFormat)
        dictationLanguage = (try? c.decodeIfPresent(DictationText.Language.self, forKey: .dictationLanguage)) ?? nil
        previewCodeHighlight = value(.previewCodeHighlight, d.previewCodeHighlight)
        splitButton = value(.splitButton, d.splitButton)
        keepRunningAfterLastWindowClosed = value(.keepRunningAfterLastWindowClosed, d.keepRunningAfterLastWindowClosed)
        checkForUpdates = value(.checkForUpdates, d.checkForUpdates)
        updateInterval = value(.updateInterval, d.updateInterval)
        sanitize()
    }
}

/// Reads and writes JSON files atomically; a missing or unreadable file gives the default value.
public enum JSONFile {
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public static func save<T: Encodable>(_ value: T, to url: URL, pretty: Bool = true) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

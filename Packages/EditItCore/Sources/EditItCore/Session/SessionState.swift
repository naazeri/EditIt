import Foundation

/// The open windows and tabs, saved shortly after every change so a force quit loses nothing.
public struct SessionState: Codable, Equatable, Sendable {
    public var windows: [WindowState] = []

    public init(windows: [WindowState] = []) { self.windows = windows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        windows = (try? c.decodeIfPresent([WindowState].self, forKey: .windows)) ?? []
    }
}

public struct WindowState: Codable, Equatable, Sendable {
    public var tabs: [TabState]
    public var activeIndex: Int

    public init(tabs: [TabState], activeIndex: Int) {
        self.tabs = tabs
        self.activeIndex = activeIndex
    }
}

/// A tab as the session remembers it. Unsaved untitled tabs are only kept with `unsaved`.
public struct TabState: Codable, Equatable, Sendable {
    /// Empty for an untitled document.
    public var path: String
    public var selectionLocation: Int = 0
    public var selectionLength: Int = 0
    /// The first visible character, so the scroll position survives font and width changes.
    public var topCharacter: Int = 0
    public var markdownMode: MarkdownMode?
    /// The copy in the `UnsavedStore` with this tab's changes, set when quitting kept them.
    public var unsaved: UUID?

    public init(path: String, selectionLocation: Int = 0, selectionLength: Int = 0, topCharacter: Int = 0, markdownMode: MarkdownMode? = nil,
                unsaved: UUID? = nil) {
        self.path = path
        self.selectionLocation = selectionLocation
        self.selectionLength = selectionLength
        self.topCharacter = topCharacter
        self.markdownMode = markdownMode
        self.unsaved = unsaved
    }

    enum CodingKeys: String, CodingKey { case path, selectionLocation, selectionLength, topCharacter, markdownMode, unsaved }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        selectionLocation = (try? c.decodeIfPresent(Int.self, forKey: .selectionLocation)) ?? 0
        selectionLength = (try? c.decodeIfPresent(Int.self, forKey: .selectionLength)) ?? 0
        topCharacter = (try? c.decodeIfPresent(Int.self, forKey: .topCharacter)) ?? 0
        markdownMode = try? c.decodeIfPresent(MarkdownMode.self, forKey: .markdownMode)
        unsaved = try? c.decodeIfPresent(UUID.self, forKey: .unsaved)
    }
}

/// What the editor remembers about a file between launches: text direction and the choices
/// made in the status bar.
public struct FileState: Codable, Equatable, Sendable {
    public var rightToLeft: Bool?
    public var languageID: String?
    public var encoding: TextEncoding?
    public var highlighting: Bool?
    public var wrap: Bool?
    public var lastUsed: Date = .distantPast

    public init() {}

    public var isEmpty: Bool {
        rightToLeft == nil && languageID == nil && encoding == nil && highlighting == nil && wrap == nil
    }

    enum CodingKeys: String, CodingKey { case rightToLeft, languageID, encoding, highlighting, wrap, lastUsed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rightToLeft = try? c.decodeIfPresent(Bool.self, forKey: .rightToLeft)
        languageID = try? c.decodeIfPresent(String.self, forKey: .languageID)
        encoding = try? c.decodeIfPresent(TextEncoding.self, forKey: .encoding)
        highlighting = try? c.decodeIfPresent(Bool.self, forKey: .highlighting)
        wrap = try? c.decodeIfPresent(Bool.self, forKey: .wrap)
        lastUsed = (try? c.decodeIfPresent(Date.self, forKey: .lastUsed)) ?? .distantPast
    }
}

/// Per-path file states, capped so the file never grows without bound.
public struct FileStateTable: Codable, Equatable, Sendable {
    public var entries: [String: FileState] = [:]
    public static let limit = 2000

    public init() {}

    public func state(for path: String) -> FileState? { entries[path] }

    public mutating func update(_ path: String, _ change: (inout FileState) -> Void) {
        var state = entries[path] ?? FileState()
        change(&state)
        state.lastUsed = Date()
        entries[path] = state.isEmpty ? nil : state
        if entries.count > Self.limit {
            let oldest = entries.sorted { $0.value.lastUsed < $1.value.lastUsed }.prefix(entries.count - Self.limit)
            for (key, _) in oldest { entries[key] = nil }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        entries = (try? c.decode([String: FileState].self)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(entries)
    }
}

/// Recently opened files, newest first, for Quick Open and File ▸ Open Recent.
public struct RecentFiles: Codable, Equatable, Sendable {
    public private(set) var paths: [String] = []
    public static let limit = 50

    public init(paths: [String] = []) { self.paths = Array(paths.prefix(Self.limit)) }

    public mutating func add(_ path: String) {
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        if paths.count > Self.limit { paths.removeLast(paths.count - Self.limit) }
    }

    public mutating func remove(_ path: String) { paths.removeAll { $0 == path } }
    public mutating func clear() { paths.removeAll() }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        paths = Array(((try? c.decode([String].self)) ?? []).prefix(Self.limit))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(paths)
    }
}

/// Languages picked by hand, newest first, shown at the top of the language picker.
public struct RecentLanguages: Codable, Equatable, Sendable {
    public private(set) var ids: [String] = []
    public static let limit = 4

    public init(ids: [String] = []) { self.ids = Array(ids.prefix(Self.limit)) }

    public mutating func add(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.limit { ids.removeLast(ids.count - Self.limit) }
    }

    /// The languages themselves; one this version does not know is left out.
    public var languages: [Language] { ids.compactMap { LanguageRegistry.language(id: $0) } }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        ids = Array(((try? c.decode([String].self)) ?? []).prefix(Self.limit))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(ids)
    }
}

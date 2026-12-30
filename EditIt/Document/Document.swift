import AppKit
import EditItCore

/// A file as read from disk, produced off the main thread for big files.
nonisolated struct LoadedFile: Sendable {
    var decoded: DecodedText
    /// Only the first part of a large file was read.
    var isPartial: Bool
    var totalSize: Int64
    var modificationDate: Date?
}

nonisolated enum LoadError: Error, LocalizedError {
    case binary
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .binary: "The file appears to be binary."
        case .unreadable(let reason): reason
        }
    }
}

/// One open file (or untitled buffer): its text storage, undo history and how to write it back.
/// Several tabs never share a document; the editor view swaps storages when the tab changes.
final class Document {
    let id: UUID
    private(set) var fileURL: URL?
    var untitledNumber = 1

    let storage = NSTextStorage()
    let undoManager = UndoManager()
    private(set) var lineIndex = LineIndex()

    var encoding: TextEncoding = .utf8
    var lineEnding: LineEnding = .lf
    private(set) var hasMixedLineEndings = false
    var language: Language = LanguageRegistry.plainText
    var languageOverridden = false
    var rightToLeft = false
    /// The user set the direction, now or in an earlier session; otherwise it follows the text.
    var directionChosen = false
    /// Set while text is put in by the app with its format and direction already known.
    var detectionPaused = false
    /// Per-file choices from the status bar; nil follows Settings.
    var highlightOverride: Bool?
    var wrapOverride: Bool?
    var markdownMode: MarkdownMode?
    /// The syntax tree while highlighting is on for this document.
    var syntax: SyntaxState?

    enum State: Equatable {
        /// Restored from the session, read when its tab is first shown.
        case unloaded
        case loaded
        /// Only the start of a large file is shown, read-only.
        case partial(totalSize: Int64)
    }
    private(set) var state: State = .unloaded
    private(set) var longestLine = 0
    /// Huge or minified files open with highlighting off until the user turns it on.
    private(set) var isHeavy = false

    private(set) var isDirty = false {
        didSet { if isDirty != oldValue { onDirtyChange?(self) } }
    }
    private var savedLength = 0
    private var savedHash = 0
    private(set) var fileModificationDate: Date?
    private(set) var fileSize: Int64 = 0
    /// Unsaved changes from the last time, while their text is still only in the store.
    private(set) var waitingChanges: UnsavedMeta?
    /// Has such changes, and hasn't been saved since.
    private(set) var cameBackUnsaved = false
    /// Set while we write the file, so our own save isn't reported as an outside change.
    var isSaving = false

    // View state kept while the tab isn't showing (and across launches).
    var selection = NSRange(location: 0, length: 0)
    var topCharacter = 0

    var onDirtyChange: ((Document) -> Void)?
    /// Called after every text change, with the edited range in the new text.
    var onEdit: ((Document, NSRange, Int) -> Void)?
    private var textObserver: TextObserver?

    /// `id` is given for a document whose unsaved copy is stored under it.
    init(url: URL?, id: UUID = UUID()) {
        self.id = id
        fileURL = url?.standardizedFileURL
        if let url { language = LanguageRegistry.detect(fileName: url.lastPathComponent) }
        textObserver = TextObserver(document: self)
        storage.delegate = textObserver
        undoManager.levelsOfUndo = 0
    }

    var displayName: String {
        if let fileURL { return fileURL.lastPathComponent }
        return untitledNumber > 1 ? "Untitled \(untitledNumber)" : "Untitled"
    }

    var isUntitled: Bool { fileURL == nil }
    var isPartial: Bool { if case .partial = state { true } else { false } }
    /// Binary files open read-only.
    var readOnlyOverride = false
    var isReadOnly: Bool { isPartial || readOnlyOverride }
    var isLoaded: Bool { state != .unloaded }
    var string: String { storage.string }
    var isEmpty: Bool { storage.length == 0 }

    // MARK: Loading

    /// Reads a file; runs on any thread.
    nonisolated static func read(url: URL, encoding: TextEncoding?, prefixLimit: Int?, allowBinary: Bool) throws -> LoadedFile {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let date = attributes[.modificationDate] as? Date
        let data: Data
        var partial = false
        if let prefixLimit, size > Int64(prefixLimit) {
            data = try TextCodec.readPrefix(of: url, limit: prefixLimit)
            partial = true
        } else {
            data = try Data(contentsOf: url, options: size > 1_048_576 ? .alwaysMapped : [])
        }
        if !allowBinary, TextCodec.looksBinary(data) { throw LoadError.binary }
        let recorded = Self.recordedEncoding(url)
        var decoded: DecodedText
        do {
            decoded = try TextCodec.decode(data, encoding: encoding, recorded: recorded)
        } catch {
            guard allowBinary || encoding != nil else { throw error }
            decoded = try TextCodec.decode(data, encoding: .isoLatin1)
        }
        return LoadedFile(decoded: decoded, isPartial: partial, totalSize: size, modificationDate: date)
    }

    nonisolated private static func recordedEncoding(_ url: URL) -> TextEncoding? {
        let name = "com.apple.TextEncoding"
        let length = getxattr(url.path, name, nil, 0, 0, 0)
        guard length > 0, length < 256 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard getxattr(url.path, name, &buffer, length, 0, 0) == length,
              let value = String(bytes: buffer, encoding: .utf8) else { return nil }
        return TextCodec.encodingFromExtendedAttribute(value)
    }

    /// Unsaved changes from the last time come back when the tab is first shown.
    func restoreLater(_ changes: UnsavedMeta) {
        waitingChanges = changes
        untitledNumber = changes.untitledNumber ?? untitledNumber
        if let known = LanguageRegistry.language(id: changes.languageID) { language = known }
        languageOverridden = changes.languageOverridden ?? languageOverridden
        rightToLeft = changes.rightToLeft
        directionChosen = changes.directionChosen ?? directionChosen
        highlightOverride = changes.highlighting
        wrapOverride = changes.wrap
        encoding = changes.encoding
        lineEnding = changes.lineEnding
        fileModificationDate = changes.fileDate
        fileSize = changes.fileSize ?? 0
        isDirty = true
    }

    /// Puts those changes in, still unsaved.
    func applyWaiting(text: String, longestLine: Int, size: Int, attributes: [NSAttributedString.Key: Any]) {
        guard let changes = waitingChanges else { return }
        let decoded = DecodedText(text: text, encoding: changes.encoding, lineEnding: changes.lineEnding,
                                  hasMixedLineEndings: false, longestLine: longestLine)
        apply(LoadedFile(decoded: decoded, isPartial: false, totalSize: Int64(size), modificationDate: changes.fileDate),
              attributes: attributes, unsaved: true)
        fileSize = changes.fileSize ?? 0
    }

    /// Puts loaded text into the storage. Undo history is cleared; the text counts as saved
    /// unless it is `unsaved`.
    func apply(_ file: LoadedFile, attributes: [NSAttributedString.Key: Any], unsaved: Bool = false) {
        let text = file.decoded.text
        state = .unloaded  // keeps the edit observer out of a whole-text replacement
        syntax = nil
        undoManager.disableUndoRegistration()
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        storage.endEditing()
        undoManager.enableUndoRegistration()
        undoManager.removeAllActions()
        lineIndex = LineIndex(storage.string as NSString)
        encoding = file.decoded.encoding
        lineEnding = file.decoded.lineEnding
        hasMixedLineEndings = file.decoded.hasMixedLineEndings
        longestLine = file.decoded.longestLine
        isHeavy = Self.isHeavy(file)
        state = file.isPartial ? .partial(totalSize: file.totalSize) : .loaded
        fileModificationDate = file.modificationDate
        fileSize = file.totalSize
        waitingChanges = nil
        if unsaved {
            // Undoing never leads back to the saved text, which isn't known.
            savedLength = -1
            savedHash = 0
            cameBackUnsaved = true
            isDirty = true
        } else {
            markSaved()
        }
    }

    static func isHeavy(_ file: LoadedFile) -> Bool {
        file.decoded.longestLine > 20_000 || file.totalSize > 20 * 1_048_576
    }

    /// An untitled buffer, or a new file that doesn't exist on disk yet.
    func makeEmpty(attributes: [NSAttributedString.Key: Any]) {
        waitingChanges = nil
        syntax = nil
        storage.setAttributedString(NSAttributedString(string: "", attributes: attributes))
        lineIndex = LineIndex()
        state = .loaded
        markSaved()
    }

    /// Releases the text of a tab that isn't showing (used when memory is tight). Only for saved files.
    func unload() {
        guard !isDirty, fileURL != nil, state != .unloaded else { return }
        syntax = nil
        storage.setAttributedString(NSAttributedString())
        undoManager.removeAllActions()
        lineIndex = LineIndex()
        state = .unloaded
    }

    // MARK: Saving

    /// Writes the document, keeping the file's permissions; follows symlinks to the real file.
    func write(to url: URL, encoding: TextEncoding? = nil, lineEnding: LineEnding? = nil, settings: AppSettings) throws {
        var text = storage.string
        if settings.trimTrailingWhitespaceOnSave { text = Self.trimTrailingWhitespace(text) }
        if settings.ensureFinalNewlineOnSave, !text.isEmpty, !text.hasSuffix("\n") { text += "\n" }
        let encoding = encoding ?? self.encoding
        let lineEnding = lineEnding ?? self.lineEnding
        let data = try TextCodec.encode(text, encoding: encoding, lineEnding: lineEnding)
        let target = url.resolvingSymlinksInPath()
        let fm = FileManager.default
        let previous = try? fm.attributesOfItem(atPath: target.path)
        isSaving = true
        defer { isSaving = false }
        try data.write(to: target, options: .atomic)
        if let permissions = previous?[.posixPermissions] {
            try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
        }
        if text != storage.string {
            // Apply the whitespace clean-up to the buffer too, as one undoable change.
            replaceAll(with: text)
        }
        let attributes = try? fm.attributesOfItem(atPath: target.path)
        fileModificationDate = attributes?[.modificationDate] as? Date
        fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? Int64(data.count)
        let renamed = fileURL != url.standardizedFileURL
        fileURL = url.standardizedFileURL
        self.encoding = encoding
        self.lineEnding = lineEnding
        // A name that doesn't tell the format keeps the one found from the text.
        if renamed, !languageOverridden, !formatFollowsText { language = LanguageRegistry.detect(fileName: url.lastPathComponent) }
        markSaved()
    }

    private static func trimTrailingWhitespace(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                var end = line.endIndex
                while end > line.startIndex, let ch = line[line.index(before: end)...].first, ch == " " || ch == "\t" {
                    end = line.index(before: end)
                }
                return line[..<end]
            }
            .joined(separator: "\n")
    }

    func replaceAll(with text: String) {
        let range = NSRange(location: 0, length: storage.length)
        storage.replaceCharacters(in: range, with: text)
    }

    func markSaved() {
        savedLength = storage.length
        savedHash = storage.length < 8_000_000 ? storage.string.hashValue : 0
        cameBackUnsaved = false
        isDirty = false
    }

    /// For a file that was deleted or changed elsewhere: closing should ask before discarding.
    func markDirty() { isDirty = true }

    func noteFileChanged(modificationDate: Date?, size: Int64) {
        fileModificationDate = modificationDate
        fileSize = size
    }

    // MARK: Edits

    /// Line and column (UTF-16 units) of a character offset.
    private func point(at offset: Int) -> (row: Int, column: Int) {
        let line = lineIndex.line(containing: offset)
        return (line, offset - lineIndex.start(ofLine: line))
    }

    fileprivate func didEdit(range: NSRange, changeInLength: Int) {
        let oldRange = NSRange(location: range.location, length: range.length - changeInLength)
        let replacement = (storage.string as NSString).substring(with: range)
        // Tree-sitter wants positions before and after the edit, so read the old ones first.
        let startPoint = syntax == nil ? nil : point(at: oldRange.location)
        let oldEndPoint = syntax == nil ? nil : point(at: NSMaxRange(oldRange))
        lineIndex.replace(range: oldRange, with: replacement)
        if let syntax, let startPoint, let oldEndPoint {
            syntax.edit(start: oldRange.location, oldEnd: NSMaxRange(oldRange), newEnd: NSMaxRange(range),
                        startPoint: startPoint, oldEndPoint: oldEndPoint, newEndPoint: point(at: NSMaxRange(range)))
        }
        if undoManager.isUndoing || undoManager.isRedoing {
            // Undoing back to the saved text makes the document clean again.
            isDirty = !(storage.length == savedLength && savedHash != 0 && storage.string.hashValue == savedHash)
        } else if state != .unloaded {
            isDirty = true
        }
        onEdit?(self, range, changeInLength)
    }
}

/// Tracks character edits for the line index and dirty state.
private final class TextObserver: NSObject, NSTextStorageDelegate {
    weak var document: Document?

    init(document: Document) { self.document = document }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters), let document else { return }
        // setAttributedString during load replaces everything; the index is rebuilt there.
        if document.state == .unloaded { return }
        document.didEdit(range: editedRange, changeInLength: delta)
    }
}

import AppKit
import Combine
import EditItCore

/// A window: tab bar, editor and status bar. Holds the window's documents; the editor shows the
/// active one.
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private(set) var documents: [Document] = []
    private(set) var activeIndex = 0
    let editor: EditorViewController
    let tabBar = TabBarView()
    let statusBar = StatusBarView()
    let highlighter = Highlighter()
    private var banner: BannerView?
    private var watchers: [UUID: FileWatcher] = [:]
    let rootView = WindowRootView()
    var markdownPreview: MarkdownPreview?
    // Read Aloud and dictation (EditorWindowController+Speech). All empty until first used.
    var speechObservers: Set<AnyCancellable> = []
    var speechShown = StatusBarView.Speech.idle
    var dictationShown = StatusBarView.Dictation.off
    /// The document being dictated into, while the microphone is on.
    weak var dictatedDocument: Document?
    var speechBar: SpeechBar?
    var floatingPlayer: FloatingPlayer?
    var readingMarker: ReadingMarker?
    var speakButton: SelectionSpeakButton?
    var speakButtonWork: DispatchWorkItem?
    /// Set once the user agreed to close (or nothing needed saving).
    private var closeApproved = false

    var activeDocument: Document? { documents.indices.contains(activeIndex) ? documents[activeIndex] : nil }
    private var app: AppDelegate { AppDelegate.shared }
    private var settings: AppSettings { AppState.shared.settings.value }

    init(style: EditorStyle, autosaveFrame: Bool) {
        editor = EditorViewController(style: style)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 240)
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = style.background
        super.init(window: window)
        window.delegate = self
        window.contentView = rootView
        rootView.controller = self
        rootView.addSubview(editor.view)
        rootView.addSubview(tabBar)
        rootView.addSubview(statusBar)
        if autosaveFrame {
            if !window.setFrameUsingName("EditorWindow") { window.center() }
            window.setFrameAutosaveName("EditorWindow")
        } else {
            window.center()
        }
        applyBarColors(style)
        wireCallbacks()
        Bench.mark("window created")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func wireCallbacks() {
        tabBar.onSelect = { [weak self] in self?.select($0) }
        tabBar.onClose = { [weak self] in self?.closeTab(at: $0) }
        tabBar.onMove = { [weak self] from, to in self?.moveTab(from: from, to: to) }
        tabBar.onTearOff = { [weak self] index, grip in self?.tearOffTab(at: index, holdingTabAt: grip) }
        tabBar.onNewTab = { [weak self] in self?.newUntitled() }
        editor.onSelectionChange = { [weak self] in
            guard let self else { return }
            self.updateStatus()
            self.app.sessionChanged(soon: false)
            self.selectionMoved(in: self.editor.textView)
        }
        editor.onTextChange = { [weak self] in self?.updateStatus() }
        editor.onDropFiles = { [weak self] urls in self?.open(urls) }
        editor.onVisibleRangeChange = { [weak self] in self?.visibleRangeChanged() }
        statusBar.onDirection = { [weak self] in self?.toggleDirection() }
        statusBar.onLanguage = { [weak self] in self?.showLanguagePicker() }
        statusBar.onEncoding = { [weak self] in self?.showEncodingPicker() }
        statusBar.onLineEnding = { [weak self] in self?.showLineEndingPicker() }
        statusBar.onHighlight = { [weak self] in self?.toggleShownHighlighting() }
        statusBar.onMarkdownMode = { [weak self] in self?.setMarkdownMode($0) }
        statusBar.onReadAloud = { [weak self] in self?.readAloudAction(nil) }
        statusBar.onDictate = { [weak self] in self?.dictateAction(nil) }
        statusBar.onPosition = { [weak self] in self?.showGoToLine() }
    }

    func layoutRoot() {
        let bounds = rootView.bounds
        let fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        tabBar.leadingInset = fullScreen ? 8 : 78
        tabBar.frame = NSRect(x: 0, y: bounds.height - TabBarView.height, width: bounds.width, height: TabBarView.height)
        statusBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: StatusBarView.height)
        var top = TabBarView.height
        if let banner {
            banner.frame = NSRect(x: 0, y: bounds.height - TabBarView.height - BannerView.height, width: bounds.width, height: BannerView.height)
            top += BannerView.height
        }
        var bottom = StatusBarView.height
        if let speechBar {
            speechBar.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: SpeechBar.height)
            bottom += SpeechBar.height
        }
        // The editor sits between the bars, never under them.
        let content = NSRect(x: 0, y: bottom, width: bounds.width, height: max(bounds.height - top - bottom, 0))
        layoutContent(in: content)
        placePlayer(over: content)
        if speakButton?.isHidden == false, let view = selectedTextView { selectionMoved(in: view) }
    }

    // MARK: Opening

    /// Opens files as tabs (or switches to them if already open here).
    func open(_ urls: [URL], select: Bool = true) {
        var last: Int?
        // New tabs go after the current one, in the order given.
        var insertAt = documents.isEmpty ? 0 : activeIndex + 1
        for url in urls {
            let standardized = url.standardizedFileURL
            if let index = documents.firstIndex(where: { $0.fileURL == standardized }) {
                last = index
                continue
            }
            let document = makeDocument(url: standardized)
            // Opening a file replaces an empty untitled tab, like most editors.
            if documents.count == 1, let only = documents.first, only.isUntitled, only.isEmpty, !only.isDirty {
                removeDocument(at: 0)
                insertAt = 0
            }
            let index = min(insertAt, documents.count)
            documents.insert(document, at: index)
            insertAt = index + 1
            last = index
            AppState.shared.noteRecent(standardized)
        }
        if select, let last { self.select(last) } else { refreshTabs() }
        app.sessionChanged(soon: true)
    }

    /// A tab for a path that doesn't exist yet (`editit newfile.txt`); saving creates it.
    func openNewFile(at url: URL) {
        let document = makeDocument(url: url.standardizedFileURL)
        document.makeEmpty(attributes: editor.style.attributes(for: document))
        documents.insert(document, at: documents.isEmpty ? 0 : activeIndex + 1)
        select(documents.firstIndex { $0 === document }!)
    }

    func newUntitled() {
        let document = Document(url: nil)
        document.untitledNumber = app.nextUntitledNumber()
        configureCallbacks(document)
        document.makeEmpty(attributes: editor.style.attributes(for: document))
        documents.insert(document, at: documents.isEmpty ? 0 : activeIndex + 1)
        select(documents.firstIndex { $0 === document }!)
    }

    /// Restores tabs from the session; only the active one is read now.
    func restore(_ state: WindowState, kept: [UUID: UnsavedMeta]) {
        for tab in state.tabs {
            let changes = tab.unsaved.flatMap { kept[$0] }
            let document = makeDocument(url: tab.path.isEmpty ? nil : URL(fileURLWithPath: tab.path),
                                        id: (changes == nil ? nil : tab.unsaved) ?? UUID())
            if let changes { document.restoreLater(changes) }
            document.selection = NSRange(location: tab.selectionLocation, length: tab.selectionLength)
            document.topCharacter = tab.topCharacter
            document.markdownMode = tab.markdownMode
            documents.append(document)
        }
        app.documentDirtyStateChanged()
        select(min(max(state.activeIndex, 0), max(documents.count - 1, 0)))
    }

    private func makeDocument(url: URL?, id: UUID = UUID()) -> Document {
        let document = Document(url: url, id: id)
        if let state = AppState.shared.fileState(for: url) {
            document.rightToLeft = state.rightToLeft ?? false
            document.directionChosen = state.rightToLeft != nil
            if let id = state.languageID, let language = LanguageRegistry.language(id: id) {
                document.language = language
                document.languageOverridden = true
            }
            document.highlightOverride = state.highlighting
            document.wrapOverride = state.wrap
        }
        configureCallbacks(document)
        return document
    }

    private func configureCallbacks(_ document: Document) {
        document.onDirtyChange = { [weak self] doc in
            self?.refreshTabs()
            self?.app.documentDirtyStateChanged()
            if !doc.isDirty { self?.app.documentSaved(doc) }
            if self?.activeDocument === doc { self?.window?.isDocumentEdited = doc.isDirty }
        }
        document.onEdit = { [weak self] doc, range, delta in self?.documentEdited(doc, range: range, delta: delta) }
    }

    // MARK: Loading

    /// Reads an unloaded document; small files synchronously so the tab shows at once.
    private func load(_ document: Document, full: Bool = false, encoding: TextEncoding? = nil, allowBinary: Bool = false,
                      completion: (() -> Void)? = nil) {
        if document.waitingChanges != nil, loadChanges(document) {
            completion?()
            return
        }
        guard let url = document.fileURL else { return }
        let threshold = settings.largeFileThresholdMB * 1_048_576
        let prefixLimit = full ? nil : 1_048_576
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue
        guard let size else {
            if !FileManager.default.fileExists(atPath: url.path) {
                // Restored tab whose file is gone: keep the tab, empty, so the user notices.
                document.makeEmpty(attributes: editor.style.attributes(for: document))
                completion?()
                return
            }
            showError("“\(url.lastPathComponent)” can't be opened.", detail: "You may not have permission to read it.")
            return
        }
        let limit = size > threshold ? prefixLimit : nil
        let encodingOverride = encoding ?? AppState.shared.fileState(for: url)?.encoding
        let finish: @MainActor (Result<LoadedFile, Error>) -> Void = { [weak self, weak document] result in
            // Gone to another window meanwhile, which reads it itself.
            guard let self, let document, self.documents.contains(where: { $0 === document }) else { return }
            switch result {
            case .success(let file):
                document.detect(from: file)
                document.apply(file, attributes: self.editor.style.attributes(for: document))
                self.watch(document)
                completion?()
            case .failure(LoadError.binary):
                self.askToOpenBinary(document)
            case .failure(let error):
                self.showError("“\(url.lastPathComponent)” can't be opened.", detail: error.localizedDescription)
            }
        }
        if size < 2_097_152 || limit != nil {
            finish(Result { try Document.read(url: url, encoding: encodingOverride, prefixLimit: limit, allowBinary: allowBinary) })
        } else {
            showBanner(message: "Loading “\(url.lastPathComponent)” (\(Self.format(Int64(size))))…", symbol: "hourglass", actions: [])
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try Document.read(url: url, encoding: encodingOverride, prefixLimit: limit, allowBinary: allowBinary) }
                DispatchQueue.main.async { finish(result) }
            }
        }
    }

    /// Puts back the changes a document was quit with. False if their copy can't be read, and the
    /// file itself should be opened.
    private func loadChanges(_ document: Document) -> Bool {
        guard let (text, longestLine, size) = app.recovery.text(of: document) else {
            showError("The unsaved changes to “\(document.displayName)” can't be read.",
                      detail: "They were kept when EditIt quit, but their copy is missing or damaged.")
            document.makeEmpty(attributes: editor.style.attributes(for: document))
            return document.isUntitled
        }
        document.applyWaiting(text: text, longestLine: longestLine, size: size, attributes: editor.style.attributes(for: document))
        watch(document)
        // The file may have changed or gone meanwhile. A question already open comes first.
        DispatchQueue.main.async { [weak self, weak document] in
            guard let self, let document, self.window?.attachedSheet == nil else { return }
            self.checkExternalChange(document)
        }
        return true
    }

    private func askToOpenBinary(_ document: Document) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "“\(document.displayName)” appears to be a binary file."
        alert.informativeText = "It will open read-only. Its contents may not display correctly."
        alert.addButton(withTitle: "Open Anyway")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, let index = self.documents.firstIndex(where: { $0 === document }) else { return }
            if response == .alertFirstButtonReturn {
                document.readOnlyOverride = true
                self.load(document, full: false, allowBinary: true) { [weak self] in self?.showActiveDocument() }
            } else {
                self.removeDocument(at: index)
                self.afterTabRemoved()
            }
        }
    }

    private func watch(_ document: Document) {
        guard let url = document.fileURL, watchers[document.id] == nil else { return }
        watchers[document.id] = FileWatcher(url: url) { [weak self, weak document] in
            guard let self, let document else { return }
            self.checkExternalChange(document)
        }
    }

    // MARK: Tabs

    func select(_ index: Int) {
        guard documents.indices.contains(index) else { return }
        if index != activeIndex { dictatedDocumentLeaves() }
        if index != activeIndex, let current = activeDocument, current.isLoaded { editor.captureViewState() }
        activeIndex = index
        let document = documents[index]
        if !document.isLoaded {
            // Small files load synchronously and show from the completion; big ones when ready.
            load(document) { [weak self, weak document] in
                guard let self, let document, self.activeDocument === document else { return }
                self.showActiveDocument()
            }
            refreshTabs()
            return
        }
        showActiveDocument()
    }

    private func showActiveDocument() {
        guard let document = activeDocument, document.isLoaded else { return }
        Bench.mark("document loaded")
        editor.show(document)
        highlightDocumentShown(document)
        markdownDocumentShown(document)
        Bench.mark("document shown")
        window?.title = document.displayName
        window?.representedURL = document.fileURL
        window?.isDocumentEdited = document.isDirty
        updateBanner()
        refreshTabs()
        updateStatus()
        app.documentShown(document, in: self)
        focusContent()
        app.sessionChanged(soon: true)
    }

    func refreshTabs() {
        let items = documents.map { document in
            TabItem(id: document.id, title: document.displayName,
                    toolTip: document.fileURL.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? document.displayName,
                    isDirty: document.isDirty)
        }
        tabBar.update(items: items, selected: activeIndex)
    }

    private func moveTab(from: Int, to: Int) {
        let document = documents.remove(at: from)
        documents.insert(document, at: to)
        if activeIndex == from { activeIndex = to }
        else if from < activeIndex, to >= activeIndex { activeIndex -= 1 }
        else if from > activeIndex, to <= activeIndex { activeIndex += 1 }
        app.sessionChanged(soon: true)
    }

    /// Lets go of a tab without closing its document, for another window to adopt.
    func giveAway(at index: Int) -> Document {
        let document = documents[index]
        if document === dictatedDocument { dictatedDocumentLeaves() }
        if document === editor.document { editor.clear() }
        watchers.removeValue(forKey: document.id)?.cancel()
        // The colouring reports to this window; the next one sets up its own.
        document.syntax = nil
        if highlighter.document === document { highlighter.document = nil }
        documents.remove(at: index)
        if activeIndex > index || activeIndex >= documents.count { activeIndex = max(activeIndex - 1, 0) }
        if !documents.isEmpty { select(activeIndex) }
        // The player moves along with what it reads.
        if !speechObservers.isEmpty { speechChanged() }
        return document
    }

    func adopt(_ document: Document, at index: Int) {
        if let current = activeDocument, current.isLoaded { editor.captureViewState() }
        configureCallbacks(document)
        documents.insert(document, at: min(index, documents.count))
        if document.isLoaded { watch(document) }
        if app.speechUsed { observeSpeech(); speechChanged() }
        select(min(index, documents.count - 1))
        app.sessionChanged(soon: true)
    }

    /// Closes the window after its last tab moved to another one.
    func closeEmptied() {
        guard documents.isEmpty else { return }
        closeApproved = true
        window?.close()
    }

    func selectNextTab() { if documents.count > 1 { select((activeIndex + 1) % documents.count) } }
    func selectPreviousTab() { if documents.count > 1 { select((activeIndex - 1 + documents.count) % documents.count) } }

    /// ⌘W: closes the tab; closing the last tab closes the window.
    func closeTab(at index: Int) {
        guard documents.indices.contains(index) else { return }
        let document = documents[index]
        confirmClose([document], context: .tab) { [weak self] ok in
            guard let self, ok, let index = self.documents.firstIndex(where: { $0 === document }) else { return }
            self.app.noteClosedTab(document)
            self.removeDocument(at: index)
            self.afterTabRemoved()
        }
    }

    func closeActiveTab() { closeTab(at: activeIndex) }

    func closeOtherTabs() {
        guard let keep = activeDocument else { return }
        let others = documents.filter { $0 !== keep }
        confirmClose(others, context: .tabs) { [weak self] ok in
            guard let self, ok else { return }
            for document in others {
                self.app.noteClosedTab(document)
                if let index = self.documents.firstIndex(where: { $0 === document }) { self.removeDocument(at: index) }
            }
            self.activeIndex = self.documents.firstIndex { $0 === keep } ?? 0
            self.afterTabRemoved()
        }
    }

    private func removeDocument(at index: Int) {
        let document = documents[index]
        if document === dictatedDocument { DictationController.shared.cancel() }
        if document === editor.document { editor.clear() }
        watchers.removeValue(forKey: document.id)?.cancel()
        app.documentClosed(document)
        documents.remove(at: index)
        if activeIndex > index || activeIndex >= documents.count { activeIndex = max(activeIndex - 1, 0) }
    }

    private func afterTabRemoved() {
        if documents.isEmpty {
            closeApproved = true
            window?.close()
        } else {
            select(min(activeIndex, documents.count - 1))
        }
        app.sessionChanged(soon: true)
    }

    // MARK: Closing and saving

    enum CloseContext { case tab, tabs, window, quit }

    /// Asks about unsaved documents, then calls back with whether closing may go ahead.
    /// Asks about unsaved documents before closing or quitting. `review` replaces the default
    /// one-by-one review (quitting reviews documents across all windows).
    func confirmClose(_ candidates: [Document], context: CloseContext,
                      review: ((@escaping (Bool) -> Void) -> Void)? = nil,
                      completion: @escaping (Bool) -> Void) {
        let dirty = candidates.filter(\.isDirty)
        guard !dirty.isEmpty else { return completion(true) }
        if dirty.count == 1 {
            askToSave(dirty[0], completion: completion)
            return
        }
        guard let window else { return completion(false) }
        let alert = NSAlert()
        let action = context == .quit ? "quitting" : "closing"
        alert.messageText = "You have \(dirty.count) documents with unsaved changes. Do you want to review these changes before \(action)?"
        alert.informativeText = "If you don't review your documents, all your changes will be lost."
        alert.addButton(withTitle: "Review Changes…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                if let review { review(completion) } else { self.review(dirty, completion: completion) }
            case .alertThirdButtonReturn: completion(true)
            default: completion(false)
            }
        }
    }

    /// Goes through unsaved documents one by one; Cancel stops everything.
    func review(_ queue: [Document], completion: @escaping (Bool) -> Void) {
        guard let next = queue.first else { return completion(true) }
        guard next.isDirty else { return review(Array(queue.dropFirst()), completion: completion) }
        askToSave(next) { [weak self] ok in
            guard ok else { return completion(false) }
            self?.review(Array(queue.dropFirst()), completion: completion)
        }
    }

    /// The standard "Do you want to save the changes…" sheet for one document.
    func askToSave(_ document: Document, completion: @escaping (Bool) -> Void) {
        if let index = documents.firstIndex(where: { $0 === document }), index != activeIndex { select(index) }
        window?.makeKeyAndOrderFront(nil)
        guard let window else { return completion(false) }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes you made to “\(document.displayName)”?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let dontSave = alert.addButton(withTitle: "Don't Save")
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = [.command]
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                // The sheet must be gone before a save panel can appear.
                DispatchQueue.main.async { self?.save(document, completion: completion) ?? completion(false) }
            case .alertThirdButtonReturn:
                completion(true)
            default:
                completion(false)
            }
        }
    }

    func save(_ document: Document, completion: ((Bool) -> Void)? = nil) {
        guard let url = document.fileURL, !document.isUntitled else { return saveAs(document, completion: completion) }
        if document.isReadOnly {
            NSSound.beep()
            completion?(false)
            return
        }
        // Its tab wasn't shown yet since the last launch.
        if document.waitingChanges != nil { load(document) }
        if document.cameBackUnsaved, changedOnDisk(document) {
            askToOverwrite(document, url: url, completion: completion)
            return
        }
        write(document, to: url, completion: completion)
    }

    private func changedOnDisk(_ document: Document) -> Bool {
        guard let url = document.fileURL, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.modificationDate] as? Date != document.fileModificationDate
            || (attributes[.size] as? NSNumber)?.int64Value != document.fileSize
    }

    private func askToOverwrite(_ document: Document, url: URL, completion: ((Bool) -> Void)?) {
        guard let window else { completion?(false); return }
        let alert = NSAlert()
        alert.messageText = "“\(document.displayName)” was changed by another application while EditIt was closed."
        alert.informativeText = "Saving replaces those changes with yours."
        alert.addButton(withTitle: "Save Anyway")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { completion?(false); return }
            self.write(document, to: url, completion: completion)
        }
    }

    func saveAs(_ document: Document, encoding: TextEncoding? = nil, completion: ((Bool) -> Void)? = nil) {
        guard let window else { completion?(false); return }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = false
        panel.isExtensionHidden = false
        if let url = document.fileURL {
            panel.directoryURL = url.deletingLastPathComponent()
            panel.nameFieldStringValue = url.lastPathComponent
        } else {
            let ext = document.language.extensions.first ?? "txt"
            panel.nameFieldStringValue = document.displayName + "." + ext
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { completion?(false); return }
            self.write(document, to: url, encoding: encoding, completion: completion)
        }
    }

    private func write(_ document: Document, to url: URL, encoding: TextEncoding? = nil, lineEnding: LineEnding? = nil,
                       completion: ((Bool) -> Void)?) {
        let target = encoding ?? document.encoding
        if !TextCodec.canEncode(document.string, as: target) {
            askToSaveAsUTF8(document, url: url, failed: target, completion: completion)
            return
        }
        do {
            let wasUntitled = document.isUntitled
            let language = document.language
            try document.write(to: url, encoding: encoding, lineEnding: lineEnding, settings: settings)
            if document.language != language {
                // The new name says another format than the text did.
                if document === activeDocument { editor.configureForDocument() }
                documentStyleChanged(document)
            }
            if wasUntitled, document.directionChosen {
                AppState.shared.updateFileState(for: document.fileURL) { $0.rightToLeft = document.rightToLeft }
            }
            if wasUntitled || watchers[document.id] == nil {
                watchers.removeValue(forKey: document.id)?.cancel()
                watch(document)
            }
            AppState.shared.noteRecent(url)
            refreshTabs()
            updateStatus()
            if document === activeDocument {
                window?.title = document.displayName
                window?.representedURL = document.fileURL
            }
            app.documentSaved(document)
            app.sessionChanged(soon: true)
            completion?(true)
        } catch {
            showError("“\(url.lastPathComponent)” couldn't be saved.", detail: error.localizedDescription)
            completion?(false)
        }
    }

    private func askToSaveAsUTF8(_ document: Document, url: URL, failed: TextEncoding, completion: ((Bool) -> Void)?) {
        guard let window else { completion?(false); return }
        let alert = NSAlert()
        alert.messageText = "Some characters in “\(document.displayName)” can't be saved in \(failed.label)."
        alert.informativeText = "Save the document as UTF-8 instead?"
        alert.addButton(withTitle: "Save as UTF-8")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { completion?(false); return }
            self.write(document, to: url, encoding: .utf8, completion: completion)
        }
    }

    func saveAll() {
        for document in documents where document.isDirty && !document.isUntitled { save(document) }
    }

    func revertActive() {
        guard let document = activeDocument, document.fileURL != nil else { return }
        let reload = { [weak self] in
            guard let self else { return }
            self.editor.captureViewState()
            self.load(document, full: !document.isPartial) { [weak self] in self?.showActiveDocument() }
        }
        guard document.isDirty, let window else { return reload() }
        let alert = NSAlert()
        alert.messageText = "Do you want to revert “\(document.displayName)” to the saved version?"
        alert.informativeText = "Your current changes will be lost."
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { reload() } }
    }

    // MARK: Outside changes

    func checkExternalChanges() {
        for document in documents where document.isLoaded { checkExternalChange(document) }
    }

    private var pendingExternalPrompt: Set<UUID> = []

    private func checkExternalChange(_ document: Document) {
        guard let url = document.fileURL, document.isLoaded, !document.isSaving else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let attributes else {
            // Deleted: keep the text, and make closing ask about it.
            if document.fileModificationDate != nil {
                document.noteFileChanged(modificationDate: nil, size: 0)
                document.markDirty()
            }
            return
        }
        let date = attributes[.modificationDate] as? Date
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard date != document.fileModificationDate || size != document.fileSize else { return }
        if !document.isDirty {
            reloadKeepingPosition(document)
        } else if !pendingExternalPrompt.contains(document.id), let window {
            pendingExternalPrompt.insert(document.id)
            let alert = NSAlert()
            alert.messageText = "“\(document.displayName)” has been changed by another application."
            alert.informativeText = "Do you want to reload it? Your unsaved changes will be lost."
            alert.addButton(withTitle: "Reload")
            alert.addButton(withTitle: "Keep My Changes")
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                self.pendingExternalPrompt.remove(document.id)
                if response == .alertFirstButtonReturn {
                    self.reloadKeepingPosition(document)
                } else {
                    document.noteFileChanged(modificationDate: date, size: size)
                }
            }
        }
    }

    private func reloadKeepingPosition(_ document: Document) {
        let isActive = document === activeDocument
        if isActive { editor.captureViewState() }
        load(document, full: !document.isPartial) { [weak self] in
            guard let self, isActive, self.activeDocument === document else { return }
            self.showActiveDocument()
        }
    }

    // MARK: Banner

    private func updateBanner() {
        guard let document = activeDocument else { return hideBanner() }
        if case .partial(let total) = document.state {
            showBanner(message: "This file is large (\(Self.format(total))). Only the first 1 MB is shown, read-only.",
                       actions: [.init(title: "Load Entire File") { [weak self] in self?.loadEntireFile() }])
        } else if document.isHeavy, document.highlightOverride == nil, settings.syntaxHighlighting, document.language.grammar != nil {
            showBanner(message: "Syntax highlighting is off for this large file.",
                       actions: [.init(title: "Turn On") { [weak self] in self?.toggleHighlighting() },
                                 .init(title: "Dismiss") { [weak self] in
                                     self?.activeDocument?.highlightOverride = false
                                     self?.hideBanner()
                                 }])
        } else if document.readOnlyOverride {
            showBanner(message: "This file appears to be binary and is open read-only.", symbol: "lock", actions: [])
        } else {
            hideBanner()
        }
    }

    private func showBanner(message: String, symbol: String = "info.circle", actions: [BannerView.Action]) {
        banner?.removeFromSuperview()
        let banner = BannerView(message: message, symbol: symbol, actions: actions)
        rootView.addSubview(banner)
        self.banner = banner
        layoutRoot()
    }

    private func hideBanner() {
        guard banner != nil else { return }
        banner?.removeFromSuperview()
        banner = nil
        layoutRoot()
    }

    private func loadEntireFile() {
        guard let document = activeDocument else { return }
        document.highlightOverride = nil
        load(document, full: true) { [weak self] in
            guard let self, self.activeDocument === document else { return }
            // Big files stay plain until highlighting is turned on in the status bar.
            if document.highlightOverride == nil { document.highlightOverride = false }
            self.showActiveDocument()
        }
    }

    // MARK: Status bar

    func updateStatus() {
        readingMarker?.viewsChanged()
        guard let document = activeDocument else { return }
        var content = StatusBarView.Content()
        if document.isLoaded {
            let selection = editor.textView.selectedRange()
            let index = document.lineIndex
            let line = index.line(containing: selection.location)
            let column = selection.location - index.start(ofLine: line) + 1
            content.position = "Ln \(line + 1), Col \(column)"
            if selection.length > 0 {
                let lines = index.line(containing: NSMaxRange(selection)) - line + 1
                content.position += lines > 1 ? " (\(selection.length) selected, \(lines) lines)" : " (\(selection.length) selected)"
            }
        }
        content.language = document.language.shortLabel
        content.encoding = document.encoding.shortLabel
        content.lineEnding = document.lineEnding.label
        content.rightToLeft = document.rightToLeft
        content.readOnly = document.isReadOnly
        content.speech = speechShown
        content.dictation = dictationShown
        // Over the preview the button is about `code`, which subtitles don't have.
        content.highlighting = !document.language.hasHighlighting || (showsOnlyPreview && document.language.isSubtitles) ? nil
            : showsOnlyPreview ? settings.previewCodeHighlight : editor.style.highlights(document)
        content.highlightsPreview = showsOnlyPreview
        if document.language.hasPreview, document.isLoaded { content.markdownMode = document.markdownMode ?? .source }
        content.splitButton = settings.splitButton
        statusBar.update(content)
    }

    // MARK: Per-file toggles

    func toggleDirection() {
        guard let document = activeDocument, document.isLoaded else { return }
        editor.captureViewState()
        document.rightToLeft.toggle()
        document.directionChosen = true
        editor.style.apply(to: document)
        editor.show(document)
        AppState.shared.updateFileState(for: document.fileURL) { $0.rightToLeft = document.rightToLeft }
        updateStatus()
        documentStyleChanged(document)
    }

    /// The bottom bar's palette: colours in the text, or behind `code` while only the preview shows.
    private func toggleShownHighlighting() {
        if showsOnlyPreview { AppState.shared.settings.update { $0.previewCodeHighlight.toggle() } } else { toggleHighlighting() }
    }

    func toggleHighlighting() {
        guard let document = activeDocument else { return }
        document.highlightOverride = !editor.style.highlights(document)
        AppState.shared.updateFileState(for: document.fileURL) { $0.highlighting = document.highlightOverride }
        updateBanner()
        updateStatus()
        documentStyleChanged(document)
    }

    func toggleWrap() {
        guard let document = activeDocument, !document.rightToLeft else { NSSound.beep(); return }
        document.wrapOverride = !editor.style.wraps(document)
        AppState.shared.updateFileState(for: document.fileURL) { $0.wrap = document.wrapOverride }
        editor.configureForDocument()
    }

    func setLanguage(_ language: Language) {
        guard let document = activeDocument else { return }
        document.language = language
        document.languageOverridden = true
        AppState.shared.updateFileState(for: document.fileURL) { $0.languageID = language.id }
        editor.configureForDocument()
        documentStyleChanged(document)
        updateStatus()
    }

    func setLineEnding(_ ending: LineEnding) {
        guard let document = activeDocument, document.lineEnding != ending else { return }
        document.lineEnding = ending
        document.markDirty()
        updateStatus()
    }

    func reopen(with encoding: TextEncoding) {
        guard let document = activeDocument, document.fileURL != nil else { return }
        let apply = { [weak self] in
            guard let self else { return }
            AppState.shared.updateFileState(for: document.fileURL) { $0.encoding = encoding }
            self.editor.captureViewState()
            self.load(document, full: !document.isPartial, encoding: encoding) { [weak self] in self?.showActiveDocument() }
        }
        guard document.isDirty, let window else { return apply() }
        let alert = NSAlert()
        alert.messageText = "Reopen “\(document.displayName)” with \(encoding.label)?"
        alert.informativeText = "Your unsaved changes will be lost."
        alert.addButton(withTitle: "Reopen")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { apply() } }
    }

    func save(with encoding: TextEncoding) {
        guard let document = activeDocument else { return }
        guard let url = document.fileURL else { return saveAs(document, encoding: encoding) }
        write(document, to: url, encoding: encoding) { [weak self] ok in
            if ok { AppState.shared.updateFileState(for: document.fileURL) { $0.encoding = nil } }
            self?.updateStatus()
        }
    }

    // Hooks filled in by the highlighting and Markdown extensions.
    func documentEdited(_ document: Document, range: NSRange, delta: Int) {
        app.documentEdited(document)
        highlightDocumentEdited(document, range: range, delta: delta)
        markdownDocumentEdited(document)
        detectAfterEdit(document, range: range)
    }

    func documentStyleChanged(_ document: Document) {
        highlightDocumentChanged(document)
        if document === activeDocument { markdownDocumentShown(document) }
    }

    private func visibleRangeChanged() {
        highlightVisibleRange()
        markdownEditorScrolled()
        if editor.textView.selectedRange().length > 0 { selectionMoved(in: editor.textView) }
    }

    /// The bars are a shade off the editor background.
    private func applyBarColors(_ style: EditorStyle) {
        let bar = style.background.blended(withFraction: 0.05, of: style.theme.isDark ? .white : .black) ?? style.background
        tabBar.barColor = bar
        statusBar.barColor = bar
        speechBar?.barColor = bar
        floatingPlayer?.barColor = bar
    }

    /// The buttons in the bottom bar, or the player's place, may have changed.
    func barSettingsChanged() {
        if !speechObservers.isEmpty { updateSpeechBar() }
        updateStatus()
    }

    func applyStyle(_ style: EditorStyle) {
        window?.backgroundColor = style.background
        applyBarColors(style)
        // Shown again below, at the same place and with the same selection.
        editor.captureViewState()
        for document in documents { style.apply(to: document) }
        editor.applyStyle(style)
        if let document = activeDocument, document.isLoaded { editor.show(document) }
        updateStatus()
        highlightStyleChanged()
        markdownStyleChanged()
    }

    // MARK: Session

    var windowState: WindowState? {
        if activeDocument?.isLoaded == true { editor.captureViewState() }
        var tabs: [TabState] = []
        var active = 0
        for (index, document) in documents.enumerated() {
            let unsaved = app.recovery.kept.contains(document.id) ? document.id : nil
            guard document.fileURL != nil || unsaved != nil else { continue }
            if index == activeIndex { active = tabs.count }
            tabs.append(TabState(path: document.fileURL?.path ?? "", selectionLocation: document.selection.location,
                                 selectionLength: document.selection.length, topCharacter: document.topCharacter,
                                 markdownMode: document.markdownMode, unsaved: unsaved))
        }
        return tabs.isEmpty ? nil : WindowState(tabs: tabs, activeIndex: active)
    }

    // MARK: Window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if closeApproved { return true }
        // Closing the last window quits here, and quitting doesn't ask.
        if settings.keepUnsavedChanges, !settings.keepRunningAfterLastWindowClosed, app.windows.count == 1,
           documents.contains(where: \.isDirty) {
            NSApp.terminate(nil)
            return false
        }
        confirmClose(documents, context: .window) { [weak self] ok in
            guard let self, ok else { return }
            for document in self.documents { self.app.noteClosedTab(document) }
            self.closeApproved = true
            self.window?.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        teardown()
        app.windowClosed(self)
    }

    /// Frees everything the window holds, so a closed window costs no memory.
    func teardown() {
        editor.clear()
        watchers.values.forEach { $0.cancel() }
        watchers.removeAll()
        speakButtonWork?.cancel()
        if dictatedDocument != nil { DictationController.shared.cancel() }
        speechObservers.removeAll()
        for document in documents { app.documentClosed(document) }
        documents.removeAll()
        teardownHighlighting()
    }

    /// Quitting: everything was confirmed already.
    func approveClose() { closeApproved = true }

    func windowDidBecomeKey(_ notification: Notification) {
        app.windowBecameKey(self)
    }

    func windowDidEnterFullScreen(_ notification: Notification) { layoutRoot() }
    func windowDidExitFullScreen(_ notification: Notification) { layoutRoot() }

    func windowDidChangeEffectiveAppearance() { app.appearanceChanged() }

    // MARK: Helpers

    func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        if let window, window.isVisible { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Lays out the window's bars over the editor and reports appearance changes.
final class WindowRootView: NSView {
    weak var controller: EditorWindowController?

    override func layout() {
        super.layout()
        controller?.layoutRoot()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        controller?.windowDidChangeEffectiveAppearance()
    }
}

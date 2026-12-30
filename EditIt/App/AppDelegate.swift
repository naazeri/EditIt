import AppKit
import Combine
import EditItCore

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    nonisolated(unsafe) private(set) static var shared: AppDelegate!

    private(set) var windows: [EditorWindowController] = []
    private weak var lastActiveWindow: EditorWindowController?
    private(set) var style: EditorStyle!
    private var styleIsDark = false
    private var launchFinished = false
    private var launchURLs: [URL] = []
    private var closedTabs: [URL] = []
    private var settingsSubscription: AnyCancellable?
    private var sessionWork: DispatchWorkItem?
    private var keyMonitor: KeyMonitor?
    private(set) var updates: UpdateChecker?
    private var settingsWindow: SettingsWindowController?
    let recovery = RecoveryController()
    private var state: AppState { AppState.shared }

    static func main() {
        // No command-line paths turned into a second open event, and no macOS window restoration
        // (the app restores its own tabs), which would otherwise ask "reopen windows?" after a crash.
        UserDefaults.standard.register(defaults: [
            "NSTreatUnknownArgumentsAsOpen": "NO",
            "ApplePersistenceIgnoreState": "YES",
            "NSQuitAlwaysKeepsWindows": false,
        ])
        Bench.processStarted()
        if ProcessInfo.processInfo.environment["EDITIT_CHECK_GRAMMARS"] != nil {
            // scripts/check-grammars.sh: load every grammar, compile its query, report, quit.
            let ids = Array(Set(LanguageRegistry.all.compactMap(\.grammar))).sorted()
            var failed = false
            for result in GrammarLoader.shared.checkAll(ids: ids) {
                print("\(result.ok ? "ok  " : "FAIL") \(result.id): \(result.detail)")
                failed = failed || (!result.ok && result.detail != "not bundled")
            }
            exit(failed ? 1 : 0)
        }
        let app = NSApplication.shared
        #if DEBUG
        // EDITIT_RENDER_MARKDOWN=in.md:out.png[:width[:rtl]] renders the Markdown preview to an image and quits.
        if let spec = ProcessInfo.processInfo.environment["EDITIT_RENDER_MARKDOWN"] {
            renderMarkdownSnapshot(spec)
            exit(0)
        }
        #endif
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    // MARK: Launch

    func applicationWillFinishLaunching(_ notification: Notification) {
        Signpost.event("willFinishLaunching")
        Bench.mark("willFinishLaunching")
        applyAppearance()
        style = makeStyle()
        Bench.mark("style")
        NSApp.mainMenu = MainMenuBuilder.build()
        Bench.mark("menu")
        launchURLs = CommandLine.arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Signpost.event("didFinishLaunching")
        Bench.mark("didFinishLaunching")
        var kept: [UUID: UnsavedMeta] = [:], crashed = false
        switch recovery.startSession() {
        case .normal(let copies): kept = copies
        case .crashed: crashed = true
        }
        Bench.mark("recovery marker")
        if windows.isEmpty {
            let restored = restoreSession(kept: kept)
            if !launchURLs.isEmpty {
                (restored ? currentWindow ?? newWindow() : newWindow()).open(launchURLs)
            } else if !restored {
                newWindow().newUntitled()
            }
        }
        Bench.mark("windows ready")
        launchFinished = true
        NSApp.activate()
        Bench.windowShown()

        // Everything below is off the launch path.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.keyMonitor = KeyMonitor()
            self.settingsSubscription = self.state.settings.$value
                .dropFirst()
                .removeDuplicates()
                .sink { [weak self] _ in DispatchQueue.main.async { self?.settingsChanged() } }
            if crashed { self.recovery.offerRecovery() }
            NotificationCenter.default.addObserver(self, selector: #selector(self.appDidBecomeActive),
                                                   name: NSApplication.didBecomeActiveNotification, object: nil)
        }
        // Recovering lost text comes first; the news can wait for the next launch.
        if !crashed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { WhatsNewWindow.showAfterUpdate() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.updates = UpdateChecker()
        }
    }

    /// Opens the last session's tabs, if Settings says so, and every document quit with unsaved changes.
    private func restoreSession(kept: [UUID: UnsavedMeta]) -> Bool {
        let reopening = state.settings.value.restoreSession
        guard reopening || !kept.isEmpty else { return false }
        var left = kept
        let saved = state.session.value.restorable(kept: &left, reopening: reopening) { FileManager.default.fileExists(atPath: $0) }
        for windowState in saved { newWindow().restore(windowState, kept: kept) }
        if !left.isEmpty {
            // No tab mentions them, but their text must not be lost.
            let tabs = left.sorted { $0.value.date < $1.value.date }.map { TabState(path: $0.value.path ?? "", unsaved: $0.key) }
            newWindow().restore(WindowState(tabs: tabs, activeIndex: 0), kept: kept)
        }
        return !windows.isEmpty
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Signpost.event("openEvent")
        var files: [URL] = []
        for url in urls {
            if url.scheme == "editit" {
                handleEditItURL(url)
            } else if url.isFileURL {
                files.append(url)
            }
        }
        guard !files.isEmpty else { return }
        // Command-line files arrive again as an open event during launch.
        if !launchFinished, Set(files.map(\.standardizedFileURL)) == Set(launchURLs.map(\.standardizedFileURL)) { return }
        if !launchFinished {
            launchURLs.append(contentsOf: files)
            return
        }
        let window = currentWindow ?? newWindow()
        window.open(files)
        window.showWindow(nil)
        NSApp.activate()
    }

    /// `editit://open?path=/some/new/file.txt` from the command-line tool, for files that don't exist yet.
    private func handleEditItURL(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = components.queryItems?.first(where: { $0.name == "path" })?.value else { return }
        let file = URL(fileURLWithPath: path)
        let open = { [weak self] in
            guard let self else { return }
            let window = self.currentWindow ?? self.newWindow()
            if FileManager.default.fileExists(atPath: file.path) { window.open([file]) } else { window.openNewFile(at: file) }
            window.showWindow(nil)
            NSApp.activate()
        }
        if launchFinished { open() } else { DispatchQueue.main.async { open() } }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if windows.isEmpty {
            newWindow().newUntitled()
        } else if !flag {
            currentWindow?.showWindow(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !state.settings.value.keepRunningAfterLastWindowClosed
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Quit

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if SpeechExporter.shared.isWorking {
            let alert = NSAlert()
            alert.messageText = "“\(SpeechExporter.shared.name)” is still being saved"
            alert.informativeText = "If you quit now, the sound file won't be made."
            alert.addButton(withTitle: "Keep Saving")
            alert.addButton(withTitle: "Quit")
            // It may have ended while the question was open.
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        let dirty = windows.flatMap { window in window.documents.filter(\.isDirty).map { (window, $0) } }
        guard !dirty.isEmpty else { return .terminateNow }
        if state.settings.value.keepUnsavedChanges, recovery.keep(dirty.map(\.1)) { return .terminateNow }
        // Save the session first: the tabs are what's open now, whatever the user answers.
        saveSessionNow()
        let reply: (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
        if dirty.count == 1 {
            let (window, document) = dirty[0]
            window.askToSave(document, completion: reply)
        } else {
            // One summary sheet; "Review Changes…" then walks every window's documents in turn.
            dirty[0].0.confirmClose(dirty.map(\.1), context: .quit, review: { [weak self] done in
                self?.review(dirty, completion: done)
            }, completion: reply)
        }
        return .terminateLater
    }

    private func review(_ queue: [(EditorWindowController, Document)], completion: @escaping (Bool) -> Void) {
        guard let (window, document) = queue.first else { return completion(true) }
        let rest = Array(queue.dropFirst())
        guard document.isDirty, window.window != nil else { return review(rest, completion: completion) }
        window.askToSave(document) { [weak self] ok in
            guard ok else { return completion(false) }
            self?.review(rest, completion: completion)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveSessionNow()
        state.saveAll()
        recovery.endSession()
        SpeechExporter.shared.quit()
    }

    // MARK: Windows

    @discardableResult
    func newWindow(frame: NSRect? = nil) -> EditorWindowController {
        let controller = EditorWindowController(style: style, autosaveFrame: windows.isEmpty)
        if let frame, let window = controller.window {
            // Already under the pointer: it shouldn't zoom into view.
            window.animationBehavior = .none
            window.setFrame(frame, display: false)
        } else if let previous = currentWindow?.window, let window = controller.window {
            window.setFrame(previous.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: previous.frame.minX, y: previous.frame.maxY)))
        }
        windows.append(controller)
        lastActiveWindow = controller
        controller.showWindow(nil)
        return controller
    }

    var currentWindow: EditorWindowController? {
        (NSApp.keyWindow?.windowController as? EditorWindowController)
            ?? (NSApp.mainWindow?.windowController as? EditorWindowController)
            ?? lastActiveWindow ?? windows.last
    }

    func windowBecameKey(_ window: EditorWindowController) {
        lastActiveWindow = window
        menuNeedsUpdate()
    }

    func windowClosed(_ window: EditorWindowController) {
        windows.removeAll { $0 === window }
        if lastActiveWindow === window { lastActiveWindow = windows.last }
        sessionChanged(soon: true)
        if windows.isEmpty {
            recovery.clearAll()
            // Give memory back while the app waits in the Dock.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MemoryRelief.release() }
        }
    }

    func nextUntitledNumber() -> Int {
        let used = Set(windows.flatMap(\.documents).filter(\.isUntitled).map(\.untitledNumber))
        var number = 1
        while used.contains(number) { number += 1 }
        return number
    }

    // MARK: Documents

    func noteClosedTab(_ document: Document) {
        guard let url = document.fileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        closedTabs.removeAll { $0 == url }
        closedTabs.append(url)
        if closedTabs.count > 30 { closedTabs.removeFirst() }
    }

    func documentShown(_ document: Document, in window: EditorWindowController) {
        lastActiveWindow = window
    }

    func documentEdited(_ document: Document) { recovery.documentEdited(document) }
    func documentSaved(_ document: Document) { recovery.documentSettled(document) }
    func documentClosed(_ document: Document) {
        recovery.documentSettled(document)
        if speechUsed, SpeechController.shared.document === document { SpeechController.shared.stop() }
    }
    /// Set by the first reading, so closing a tab doesn't set up speech for nothing.
    var speechUsed = false

    func documentDirtyStateChanged() {
        let anyDirty = windows.contains { $0.documents.contains(where: \.isDirty) }
        // While anything is unsaved, logout and shutdown must ask instead of killing the app.
        if anyDirty != suddenTerminationDisabled {
            suddenTerminationDisabled = anyDirty
            if anyDirty { ProcessInfo.processInfo.disableSuddenTermination() } else { ProcessInfo.processInfo.enableSuddenTermination() }
        }
    }

    private var suddenTerminationDisabled = false

    @objc private func appDidBecomeActive() {
        for window in windows { window.checkExternalChanges() }
    }

    // MARK: Session

    /// Saves the open tabs shortly; `soon` for structural changes, later for cursor moves.
    func sessionChanged(soon: Bool) {
        guard launchFinished else { return }
        sessionWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.captureSession() }
        sessionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 0.2 : 2), execute: work)
    }

    private func captureSession() {
        sessionWork = nil
        let ordered = windows.sorted { ($0.window?.orderedIndex ?? 0) > ($1.window?.orderedIndex ?? 0) }
        state.session.value = SessionState(windows: ordered.compactMap(\.windowState))
    }

    private func saveSessionNow() {
        captureSession()
        state.session.saveNow()
    }

    // MARK: Appearance and settings

    private func applyAppearance() {
        switch state.settings.value.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func isDark() -> Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func makeStyle() -> EditorStyle {
        styleIsDark = isDark()
        return EditorStyle(settings: state.settings.value, dark: styleIsDark)
    }

    func appearanceChanged() {
        guard isDark() != styleIsDark else { return }
        restyle()
    }

    private func settingsChanged() {
        applyAppearance()
        // Styling every open file again is slow in long ones, and these leave the text as it is.
        if state.settings.value.looksLike(style.settings) {
            for window in windows { window.barSettingsChanged() }
        } else {
            restyle()
        }
        updates?.applySettings()
        menuNeedsUpdate()
    }

    private func restyle() {
        style = makeStyle()
        for window in windows { window.applyStyle(style) }
    }

    func menuNeedsUpdate() {}

    // MARK: Actions

    @objc func newDocument(_ sender: Any?) {
        guard let window = currentWindow else { return newWindow().newUntitled() }
        window.newUntitled()
        window.showWindow(nil)
    }

    @objc func newWindowAction(_ sender: Any?) { newWindow().newUntitled() }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let directory = currentWindow?.activeDocument?.fileURL?.deletingLastPathComponent() { panel.directoryURL = directory }
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK else { return }
            let window = self.currentWindow ?? self.newWindow()
            window.open(panel.urls)
            window.showWindow(nil)
        }
        if let window = currentWindow?.window, window.isVisible { panel.beginSheetModal(for: window, completionHandler: handler) } else { panel.begin(completionHandler: handler) }
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            state.recents.value.remove(path)
            NSSound.beep()
            return
        }
        let window = currentWindow ?? newWindow()
        window.open([url])
        window.showWindow(nil)
    }

    @objc func clearRecent(_ sender: Any?) { state.recents.value.clear() }

    @objc func reopenClosedTab(_ sender: Any?) {
        while let url = closedTabs.popLast() {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let window = currentWindow ?? newWindow()
            window.open([url])
            window.showWindow(nil)
            return
        }
        NSSound.beep()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil { settingsWindow = SettingsWindowController() }
        settingsWindow?.show()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        if updates == nil { updates = UpdateChecker() }
        updates?.check()
    }

    @objc func installCommandLineTool(_ sender: Any?) { CLIInstaller.install() }

    @objc func showWhatsNew(_ sender: Any?) { WhatsNewWindow.show() }

    @objc func showProjectPage(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/\(UpdateChecker.repository)")!)
    }

    @objc func zoomIn(_ sender: Any?) { state.settings.update { $0.fontZoom = AppSettings.clampFontSize($0.fontSize + $0.fontZoom + 1) - $0.fontSize } }
    @objc func zoomOut(_ sender: Any?) { state.settings.update { $0.fontZoom = AppSettings.clampFontSize($0.fontSize + $0.fontZoom - 1) - $0.fontSize } }
    @objc func resetZoom(_ sender: Any?) { state.settings.update { $0.fontZoom = 0 } }

    @objc func toggleHighlightingGlobally(_ sender: Any?) { state.settings.update { $0.syntaxHighlighting.toggle() } }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(reopenClosedTab(_:)): return !closedTabs.isEmpty
        case #selector(resetZoom(_:)): return state.settings.value.fontZoom != 0
        case #selector(toggleHighlightingGlobally(_:)):
            item.state = state.settings.value.syntaxHighlighting ? .on : .off
            return true
        default: return true
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Hands freed memory back to the system after the last window closes.
enum MemoryRelief {
    static func release() {
        malloc_zone_pressure_relief(nil, 0)
    }
}

#if DEBUG
@MainActor
private func renderMarkdownSnapshot(_ spec: String) {
    let parts = spec.split(separator: ":").map(String.init)
    guard parts.count >= 2, let source = try? String(contentsOfFile: parts[0], encoding: .utf8) else { return }
    let width = parts.count > 2 ? CGFloat(Double(parts[2]) ?? 900) : 900
    let rtl = parts.count > 3 && parts[3] == "rtl"
    NSApp.appearance = NSAppearance(named: .darkAqua)
    var settings = AppSettings()
    if let font = ProcessInfo.processInfo.environment["EDITIT_FONT"] { settings.fontName = font }
    if let zoom = ProcessInfo.processInfo.environment["EDITIT_ZOOM"].flatMap(Double.init) { settings.fontZoom = zoom }
    let style = EditorStyle(settings: settings, dark: true)
    let url = URL(fileURLWithPath: parts[0])
    let text = MarkdownRenderer(style: style, rightToLeft: rtl, baseURL: url.deletingLastPathComponent()).render(source)
    // Same view as the app's preview, in a window off screen.
    let preview = MarkdownPreview()
    preview.apply(style: style)
    let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: width, height: 1200),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSApp.appearance
    window.contentView = preview.scrollView
    preview.show(text, rightToLeft: rtl, keepPosition: false)
    window.contentView?.layoutSubtreeIfNeeded()
    preview.textView.layoutManager?.ensureLayout(for: preview.textView.textContainer!)
    let view = preview.textView
    view.sizeToFit()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    if let strip = ProcessInfo.processInfo.environment["EDITIT_STRIPS"].flatMap(Double.init), let context = NSGraphicsContext(bitmapImageRep: rep) {
        // Draw the way scrolling does: a band at a time.
        var y: CGFloat = 0
        while y < view.bounds.height {
            view.displayIgnoringOpacity(NSRect(x: 0, y: y, width: view.bounds.width, height: CGFloat(strip)), in: context)
            y += CGFloat(strip)
        }
    } else {
        view.cacheDisplay(in: view.bounds, to: rep)
    }
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
}
#endif

import AppKit
import Combine
import EditItCore

nonisolated enum AppPaths {
    static let supportDirectory: URL = {
        #if DEBUG
        // Lets automated checks run against throwaway data: EDITIT_DATA_DIR=/some/folder
        if let custom = ProcessInfo.processInfo.environment["EDITIT_DATA_DIR"] {
            let url = URL(fileURLWithPath: custom, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("EditIt", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    static var sessionFile: URL { supportDirectory.appendingPathComponent("session.json") }
    static var fileStateFile: URL { supportDirectory.appendingPathComponent("files.json") }
    static var recentsFile: URL { supportDirectory.appendingPathComponent("recent.json") }
    static var recentLanguagesFile: URL { supportDirectory.appendingPathComponent("recent-languages.json") }
    static var backupsDirectory: URL { supportDirectory.appendingPathComponent("Backups", isDirectory: true) }
    static var runningMarker: URL { supportDirectory.appendingPathComponent("running") }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
    }
}

/// A value kept in a JSON file: loaded once, saved shortly after every change (and right away
/// on quit), so a force quit loses at most the last half second.
final class JSONStore<Value: Codable & Equatable>: ObservableObject {
    @Published var value: Value {
        didSet { if value != oldValue { scheduleSave() } }
    }

    private let url: URL
    private let delay: TimeInterval
    private var saveWork: DispatchWorkItem?

    init(url: URL, delay: TimeInterval = 0.5, default makeDefault: () -> Value) {
        self.url = url
        self.delay = delay
        value = JSONFile.load(Value.self, from: url) ?? makeDefault()
    }

    func update(_ change: (inout Value) -> Void) {
        var copy = value
        change(&copy)
        value = copy
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func saveNow() {
        guard saveWork != nil else { return }
        saveWork?.cancel()
        saveWork = nil
        let value = value
        let url = url
        do {
            try JSONFile.save(value, to: url)
        } catch {
            NSLog("Saving %@ failed: %@", url.lastPathComponent, error.localizedDescription)
        }
    }
}

typealias SettingsStore = JSONStore<AppSettings>

/// Everything the app keeps between launches.
final class AppState {
    static let shared = AppState()

    let settings = SettingsStore(url: AppPaths.settingsFile) { AppSettings() }
    let session = JSONStore(url: AppPaths.sessionFile, delay: 0.3) { SessionState() }
    // Read on first use, off the launch path.
    private(set) lazy var fileStates = JSONStore(url: AppPaths.fileStateFile, delay: 1) { FileStateTable() }
    private(set) lazy var recents = JSONStore(url: AppPaths.recentsFile, delay: 1) { RecentFiles() }
    private(set) lazy var recentLanguages = JSONStore(url: AppPaths.recentLanguagesFile) { RecentLanguages() }
    private var fileStatesLoaded = false, recentsLoaded = false, recentLanguagesLoaded = false

    func fileState(for url: URL?) -> FileState? {
        guard let url else { return nil }
        fileStatesLoaded = true
        return fileStates.value.state(for: url.path)
    }

    func updateFileState(for url: URL?, _ change: (inout FileState) -> Void) {
        guard let url else { return }
        fileStatesLoaded = true
        fileStates.value.update(url.path, change)
    }

    func noteRecent(_ url: URL) {
        recentsLoaded = true
        recents.value.add(url.path)
    }

    var recentPaths: [String] {
        recentsLoaded = true
        return recents.value.paths
    }

    func noteLanguage(_ language: Language) {
        recentLanguagesLoaded = true
        recentLanguages.value.add(language.id)
    }

    var lastPickedLanguages: [Language] {
        recentLanguagesLoaded = true
        return recentLanguages.value.languages
    }

    func saveAll() {
        settings.saveNow()
        session.saveNow()
        if fileStatesLoaded { fileStates.saveNow() }
        if recentsLoaded { recents.saveNow() }
        if recentLanguagesLoaded { recentLanguages.saveNow() }
    }
}

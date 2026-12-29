import AppKit
import Combine
import EditItCore

/// Saves a text as spoken sound. It has an engine of its own for as long as it takes, several times
/// faster than reading aloud, so the player isn't touched.
final class SpeechExporter: ObservableObject {
    static let shared = SpeechExporter()

    enum State: Equatable {
        case idle
        case working(Double)
        case done(URL)
    }
    @Published private(set) var state = State.idle

    /// The file's name.
    private(set) var name = ""
    private var started = Date()
    private var reader: SpeechReader?
    private var process: SpeechProcess?
    private var writer: AudioFileWriter?
    private var target: URL?
    private var folder: URL?
    private var onError: ((String) -> Void)?
    /// Goes up with every file, so late answers for an old one are ignored.
    private var round = 0
    private var lastID: UInt32 = 0
    private let queue = DispatchQueue(label: "EditIt audio file", qos: .userInitiated)
    /// Between sentences, as when it's read aloud.
    private nonisolated static let gap = Data(count: AudioFileWriter.rate / 4 * 2)

    private init() {}

    var isWorking: Bool { if case .working = state { true } else { false } }

    func save(_ text: String, as format: AudioFileFormat, to url: URL, onError: @escaping (String) -> Void) {
        cancel()
        round += 1
        let round = round
        do {
            // Made elsewhere first: a file that's there already is replaced only by a whole one.
            let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
            self.folder = folder
            writer = try AudioFileWriter.make(format, at: folder.appendingPathComponent("voice." + format.rawValue))
            process = try SpeechProcess(voice: VoiceStore.voice.folder) { [weak self] _, event in
                Task { @MainActor in
                    guard let self, self.round == round else { return }
                    switch event {
                    case .sound(let id, let sound): if id > 0 { self.write(sound) }
                    case .ended: self.fail("The speech engine stopped unexpectedly.")
                    }
                }
            }
        } catch {
            cleanUp()
            return onError(error.localizedDescription)
        }
        self.onError = onError
        target = url
        name = url.lastPathComponent
        started = Date()
        reader = SpeechReader(text)
        state = .working(0)
        next()
    }

    func cancel() {
        guard isWorking else { return }
        cleanUp()
        state = .idle
    }

    /// In words, once there's enough to go by.
    var timeLeft: String? {
        let passed = -started.timeIntervalSinceNow
        guard case .working(let share) = state, share > 0.02, passed > 3 else { return nil }
        let seconds = passed / share - passed
        return seconds < 60 ? "Less than a minute left" : "About \(Int((seconds / 60).rounded(.up))) minutes left"
    }

    /// The finished file needs no more mention.
    func dismiss() { if case .done = state { state = .idle } }

    /// Says for a while that the file is ready, longer if EditIt isn't in front.
    private func dismissLater() {
        let round = round
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.round == round else { return }
            if NSApp.isActive { dismiss() } else { dismissLater() }
        }
    }

    /// When EditIt quits: leaves no half-made file behind.
    func quit() {
        cancel()
        queue.sync {}
    }

    private func next() {
        guard let pieces = reader?.next() else { return finish() }
        lastID += 1
        do { try process?.send(id: lastID, pieces: pieces) } catch { fail("The speech engine stopped unexpectedly.") }
    }

    private func write(_ sound: Data) {
        let progress = reader?.progress ?? 1
        inBackground { writer in
            if !sound.isEmpty { try writer.write(sound + Self.gap) }
        } then: { [self] in
            state = .working(progress)
            next()
        }
    }

    private func finish() {
        inBackground { try $0.finish() } then: { [self] in
            guard let target, let folder, let name = try? FileManager.default.contentsOfDirectory(atPath: folder.path).first else {
                return fail(AudioFileWriter.Failure().localizedDescription)
            }
            do {
                let made = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: target.path) {
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: made)
                } else {
                    try FileManager.default.moveItem(at: made, to: target)
                }
                writer = nil
                cleanUp()
                state = .done(target)
                dismissLater()
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    private func inBackground(_ work: @escaping @Sendable (AudioFileWriter) throws -> Void, then: @escaping @MainActor () -> Void) {
        guard let writer else { return }
        let round = round
        queue.async {
            let result = Result { try work(writer) }
            Task { @MainActor in
                guard self.round == round else { return }
                switch result {
                case .success: then()
                case .failure(let error): self.fail(error.localizedDescription)
                }
            }
        }
    }

    private func fail(_ message: String) {
        let report = onError
        cleanUp()
        state = .idle
        report?(message)
    }

    private func cleanUp() {
        round += 1
        reader = nil
        onError = nil
        target = nil
        process?.stop()
        process = nil
        let writer = writer, folder = folder
        self.writer = nil
        self.folder = nil
        // After whatever is being written.
        queue.async {
            writer?.cancel()
            if let folder { try? FileManager.default.removeItem(at: folder) }
        }
    }
}

/// Picks the format in the save dialog; the file's ending follows.
final class AudioFormatPicker: NSView {
    private let formats = NSPopUpButton()
    private weak var panel: NSSavePanel?
    private(set) var format: AudioFileFormat

    init(_ panel: NSSavePanel) {
        self.panel = panel
        let last = AppState.shared.settings.value.audioFormat, available = AudioFileFormat.available
        format = available.contains(last) ? last : .m4a
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 44))
        formats.addItems(withTitles: available.map(\.title))
        formats.selectItem(at: available.firstIndex(of: format) ?? 0)
        formats.target = self
        formats.action = #selector(chosen)
        formats.setAccessibilityLabel("Format")
        let row = NSStackView(views: [NSTextField(labelWithString: "Format:"), formats])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: centerXAnchor), row.centerYAnchor.constraint(equalTo: centerYAnchor)])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() { if let type = format.type { panel?.allowedContentTypes = [type] } }

    @objc private func chosen() {
        format = AudioFileFormat.available[formats.indexOfSelectedItem]
        apply()
    }
}

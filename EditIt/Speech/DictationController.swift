import AVFAudio
import AppKit
import Combine
import EditItCore

/// Writes down what's said into the microphone. The engine (`editit-listen`) runs as its own
/// process for as long as the microphone is on; the sound goes only there and is never kept.
final class DictationController: ObservableObject {
    static let shared = DictationController()

    enum State: Equatable { case off, starting, listening, finishing }
    @Published private(set) var state = State.off
    /// The words heard last, which may still change.
    @Published private(set) var partial = ""
    /// How loud it is right now, 0 to 1.
    private(set) var level: Float = 0

    var isOn: Bool { state != .off }
    /// Without a word for this long, the microphone turns itself off.
    private static let patience: TimeInterval = 120

    private var microphone: Microphone?
    private var process: ListenProcess?
    private var onWords: ((String) -> Void)?
    private var onError: ((String) -> Void)?
    private var wasReady = false
    private var silenceWork: DispatchWorkItem?

    private init() {}

    /// Chosen in the dictation bar; before that Persian, if this Mac is used in it.
    static var language: DictationText.Language {
        get {
            AppState.shared.settings.value.dictationLanguage
                ?? (Locale.preferredLanguages.contains { $0.hasPrefix("fa") } || keyboardIsPersian ? .persian : .english)
        }
        set { AppState.shared.settings.update { $0.dictationLanguage = newValue } }
    }

    private static var keyboardIsPersian: Bool {
        NSTextInputContext.current?.keyboardInputSources?.contains { $0.localizedCaseInsensitiveContains("persian") } ?? false
    }

    /// Asks for the microphone if needed, then listens until `stop`. `onWords` gets words that are final.
    func start(onWords: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        guard state == .off else { return }
        SpeechController.shared.stop()
        self.onWords = onWords
        self.onError = onError
        state = .starting
        if Microphone.testFile != nil { return listen() }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: listen()
        case .undetermined:
            AVAudioApplication.requestRecordPermission { @Sendable granted in
                Task { @MainActor in
                    guard self.state == .starting else { return }
                    if granted { self.listen() } else { self.fail(Self.denied) }
                }
            }
        default: fail(Self.denied)
        }
    }

    private static let denied = "EditIt may not use the microphone. Allow it in System Settings → Privacy & Security → Microphone, then try again."

    private func listen() {
        do {
            wasReady = false
            let process = try ListenProcess(model: VoiceStore.dictation.folder, language: Self.language) { [weak self] process, event in
                Task { @MainActor in self?.heard(event, from: process) }
            }
            self.process = process
            // Listens at once: what's said while the engine loads waits for it.
            microphone = try Microphone { sound, level in
                process.send(sound)
                Task { @MainActor in DictationController.shared.level = level }
            }
            state = .listening
            waitForWords()
        } catch {
            fail("The microphone could not be used: \(error.localizedDescription)")
        }
    }

    private func heard(_ event: ListenProcess.Event, from process: ListenProcess) {
        guard process === self.process else { return }
        switch event {
        case .ready: wasReady = true
        case .partial(let words):
            if words != partial { partial = words; waitForWords() }
        case .final(let words):
            partial = ""
            waitForWords()
            onWords?(words)
        case .ended:
            if state == .finishing { return end() }
            fail(wasReady ? "The dictation engine stopped unexpectedly."
                 : "The dictation model could not be loaded. Remove it in Settings → Speech and download it again.")
        }
    }

    private func waitForWords() {
        silenceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        silenceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience, execute: work)
    }

    /// Turns the microphone off; the last words still come.
    func stop() {
        guard state == .listening else { return cancel() }
        state = .finishing
        closeMicrophone()
        process?.finish()
    }

    /// Ends it right now, taking the open words as they are.
    func finishNow() {
        guard isOn else { return }
        if !partial.isEmpty { onWords?(partial) }
        end()
    }

    /// Goes on listening in another language.
    func change(to language: DictationText.Language) {
        guard language != Self.language else { return }
        Self.language = language
        guard state == .listening, let onWords, let onError else { return }
        finishNow()
        start(onWords: onWords, onError: onError)
    }

    /// Ends it and drops what wasn't final.
    func cancel() { if isOn { end() } }

    private func fail(_ message: String) {
        let report = onError
        end()
        report?(message)
    }

    private func closeMicrophone() {
        silenceWork?.cancel()
        microphone?.close()
        microphone = nil
        level = 0
    }

    private func end() {
        closeMicrophone()
        process?.finish()
        process = nil
        onWords = nil
        onError = nil
        partial = ""
        state = .off
    }
}

/// The microphone as 16 kHz mono, in small pieces.
private final class Microphone {
    typealias Handler = @Sendable (_ sound: Data, _ level: Float) -> Void
    private var audio: AVAudioEngine?
    private let handler: Handler
    private var observer: (any NSObjectProtocol)?
    private var testTimer: Timer?

    /// EDITIT_DICTATION_FILE=in.wav (16 kHz, mono) stands in for the microphone in automated checks.
    static var testFile: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["EDITIT_DICTATION_FILE"]
        #else
        nil
        #endif
    }

    init(_ handler: @escaping Handler) throws {
        self.handler = handler
        if let path = Self.testFile { try play(path) } else { try open() }
    }

    private func open() throws {
        let audio = AVAudioEngine()
        let input = audio.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, let sampler = Sampler(rate: format.sampleRate) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "no microphone was found."])
        }
        let handler = handler
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { @Sendable buffer, _ in
            if let (sound, level) = sampler.sample(buffer) { handler(sound, level) }
        }
        try audio.start()
        self.audio = audio
        // Another microphone was plugged in or taken away: go on with the one there is now.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.audio != nil else { return }
                self.close()
                try? self.open()
            }
        }
    }

    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        audio?.inputNode.removeTap(onBus: 0)
        audio?.stop()
        audio = nil
        testTimer?.invalidate()
        testTimer = nil
    }

    private func play(_ path: String) throws {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard let sampler = Sampler(rate: file.processingFormat.sampleRate) else { return }
        testTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [handler] _ in
            MainActor.assumeIsolated {
                let count = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return }
                if file.framePosition >= file.length || (try? file.read(into: buffer, frameCount: count)) == nil {
                    buffer.frameLength = count
                    buffer.floatChannelData?[0].update(repeating: 0, count: Int(count))
                }
                if let (sound, level) = sampler.sample(buffer) { handler(sound, level) }
            }
        }
    }
}

/// Turns what the microphone gives into what the engine takes. Used by one thread at a time.
private nonisolated final class Sampler: @unchecked Sendable {
    private let mono: AVAudioFormat
    private let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let converter: AVAudioConverter

    init?(rate: Double) {
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: mono, to: output) else { return nil }
        self.mono = mono
        self.converter = converter
    }

    func sample(_ buffer: AVAudioPCMBuffer) -> (Data, Float)? {
        let count = Int(buffer.frameLength)
        guard count > 0, let source = buffer.floatChannelData?[0],
              let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let target = first.floatChannelData?[0],
              let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(Double(count) * 16_000 / mono.sampleRate) + 64)
        else { return nil }
        // Only the first channel: some microphones have many, and not all of them carry the voice.
        let step = buffer.stride
        for i in 0..<count { target[i] = source[i * step] }
        first.frameLength = buffer.frameLength
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let input = first
        var problem: NSError?
        converter.convert(to: result, error: &problem) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : input
        }
        guard problem == nil, result.frameLength > 0, let samples = result.floatChannelData?[0] else { return nil }
        let made = UnsafeBufferPointer(start: samples, count: Int(result.frameLength))
        let power = made.reduce(Float(0)) { $0 + $1 * $1 } / Float(made.count)
        // From a quiet room (−50 dB) to a loud voice (−10 dB).
        let level = min(max((10 * log10(max(power, 1e-9)) + 50) / 40, 0), 1)
        return (Data(buffer: made), level)
    }
}

/// The running engine: sound goes in, lines of JSON come back.
private nonisolated final class ListenProcess: @unchecked Sendable {
    enum Event: Sendable {
        case ready, partial(String), final(String), ended
    }

    private struct Line: Decodable {
        var ready: Bool?
        var partial: String?
        var final: String?
    }

    private let process = Process()
    private let input: FileHandle
    /// Writing waits while the engine loads, so it's never done on the caller's thread.
    private let writer = DispatchQueue(label: "EditIt dictation", qos: .userInitiated)

    init(model: URL, language: DictationText.Language, handler: @escaping @Sendable (ListenProcess, Event) -> Void) throws {
        let inPipe = Pipe(), outPipe = Pipe()
        input = inPipe.fileHandleForWriting
        // Writing to an engine that just died is an error to handle, not a signal that ends EditIt.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/editit-listen")
        process.arguments = [model.path, language.rawValue]
        // 50 MB instead of 250.
        process.environment = ProcessInfo.processInfo.environment.merging(["MallocSpaceEfficient": "1"]) { $1 }
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        try process.run()
        let output = outPipe.fileHandleForReading
        let thread = Thread { [self] in
            var rest = Data()
            while true {
                let part = output.availableData
                if part.isEmpty { break }
                rest.append(part)
                while let end = rest.firstIndex(of: 0x0A) {
                    let line = try? JSONDecoder().decode(Line.self, from: rest[..<end])
                    rest = Data(rest[(end + 1)...])
                    if line?.ready == true { handler(self, .ready) }
                    if let words = line?.partial { handler(self, .partial(words)) }
                    if let words = line?.final { handler(self, .final(words)) }
                }
            }
            handler(self, .ended)
        }
        thread.name = "EditIt dictation"
        thread.start()
    }

    func send(_ sound: Data) { writer.async { [input] in try? input.write(contentsOf: sound) } }

    /// Without more sound the engine finishes the last words and ends by itself.
    func finish() { writer.async { [input] in try? input.close() } }
}

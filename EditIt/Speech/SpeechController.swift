import AVFAudio
import AppKit
import Combine
import EditItCore

/// Reads text aloud. The engine (`editit-speak`) runs as its own process, started for the first
/// sentence and gone a minute after the last one, so its half gigabyte never belongs to EditIt.
///
/// What was said is kept for a while, so going back plays it again without the engine.
final class SpeechController: ObservableObject {
    static let shared = SpeechController()

    /// Whether something is being read, from the click until the last sound. Stays on while paused.
    @Published private(set) var isReading = false
    @Published private(set) var isPaused = false
    /// Goes up with every jump to another place.
    @Published private(set) var seeks = 0
    /// Goes up with every text that's read.
    private(set) var readings = 0
    /// The document being read; closing it stops the reading.
    private(set) weak var document: Document?
    /// Whether only a selection is being read.
    private(set) var readsSelection = false

    /// Sound made ahead of what's playing. Enough to never wait, little enough to stay small.
    private static let secondsAhead = 20.0
    /// Sound kept to go back to: 10 minutes are 29 MB.
    private static let secondsKept = 600.0
    private static let idleSeconds = 60.0
    private static let rate = 24_000.0
    private static let gap = 0.25

    private var reader: SpeechReader?
    private var onError: ((String) -> Void)?
    private var process: SpeechProcess?
    private var engineWasReady = false
    /// The sentence the engine is working on, and whether it's still wanted.
    private var pending: UInt32?
    private var pendingIsWanted = false
    private var pendingWords: [SpokenWord] = []
    private var pendingShare = 0.0
    private var lastID: UInt32 = 0
    private var idleWork: DispatchWorkItem?

    /// A sentence's sound with the silence after it; places are counted in samples from the start.
    private struct Clip {
        let start: Int
        let sound: Data
        let length: Int
        let words: [SpokenWord]
        /// The sample each word starts at, from the start of the clip.
        let wordStarts: [Int]
        /// How far into the text it begins, 0 to 1.
        let share: Double
        var end: Int { start + length }
    }
    private var clips: [Clip] = []
    private var made: Int { clips.last?.end ?? 0 }
    /// Where the player last was.
    private var heard = 0

    private var audio: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    /// The speed of the sound the player has.
    private var tempo = 1.0
    /// Where the player's own clock started, and how many clips it still has to play.
    private var base = 0
    private var scheduled = 0
    /// Everything before this was given to the player.
    private var fed = 0
    /// Goes up whenever the player is emptied, so late reports about old sound are ignored.
    private var round = 0
    private var routeObserver: (any NSObjectProtocol)?

    private init() {}

    func read(_ text: String, document: Document?, selection: Bool, onError: @escaping (String) -> Void) {
        stop()
        idleWork?.cancel()
        self.document = document
        self.onError = onError
        readsSelection = selection
        readings += 1
        reader = SpeechReader(text)
        isReading = true
        advance()
    }

    func stop() {
        guard isReading else { return }
        reader = nil
        onError = nil
        document = nil
        pendingIsWanted = false
        stopAudio()
        clips.removeAll()
        heard = 0
        isPaused = false
        isReading = false
        letEngineGo()
    }

    /// The engine stays a little, for the next thing to read.
    private func letEngineGo() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            // It may still be on the sentence it was asked for when the pause began.
            if self?.pending != nil, self?.isReading == true { self?.letEngineGo() } else { self?.endProcess() }
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleSeconds, execute: work)
    }

    /// Ends the engine and frees its memory.
    func shutDown() {
        stop()
        idleWork?.cancel()
        idleWork = nil
        endProcess()
    }

    private func endProcess() {
        process?.finish()
        process = nil
        pending = nil
    }

    private func fail(_ message: String) {
        let report = onError
        shutDown()
        report?(message)
    }

    // MARK: Player

    /// Faster or slower without changing the voice's pitch. The engine has no part in it.
    var speed: Double {
        get { AppState.shared.settings.value.readAloudSpeed }
        set {
            AppState.shared.settings.update { $0.readAloudSpeed = newValue }
            guard isReading else { return }
            // What the player already has is at the old speed.
            if !isPaused, scheduled > 0 { play(from: position) }
            advance()
        }
    }

    /// How the text shows what's being read.
    var marker: ReadAloudMarker {
        get { AppState.shared.settings.value.readAloudMarker }
        set {
            AppState.shared.settings.update { $0.readAloudMarker = newValue }
            objectWillChange.send()
        }
    }

    func togglePause() {
        guard isReading else { return }
        if isPaused {
            idleWork?.cancel()
            isPaused = false
            play(from: heard)
            advance()
        } else {
            _ = position
            isPaused = true
            stopAudio()
            letEngineGo()
        }
    }

    /// Seconds of speech, at normal speed, as the player bar shows them.
    struct Progress {
        var position = 0.0
        /// The part that can be played right now.
        var ready = 0.0...0.0
        /// How long it all is; a guess until the last sentence is made.
        var total = 0.0
    }

    var progress: Progress {
        let made = Double(made) / Self.rate, share = reader?.progress ?? 1
        return Progress(position: Double(position) / Self.rate,
                        ready: Double(clips.first?.start ?? 0) / Self.rate...made,
                        total: reader == nil || share <= 0 ? made : max(made, made / share))
    }

    /// The sentence being heard, for whoever shows it on screen.
    struct Sentence {
        /// Tells it from the others of this reading.
        let id: Int
        /// The one before it.
        let previous: Int?
        let words: [SpokenWord]
        /// How far into the text it begins, 0 to 1.
        let share: Double
        /// Seconds from now, in real time, until each word starts; negative once it did.
        let starts: [Double]
        let end: Double
    }

    var sentence: Sentence? {
        // The player's clock is ahead of the ears, with wireless headphones by a lot.
        let delay = isPaused ? 0 : (audio?.outputNode.presentationLatency ?? 0) * Self.rate * tempo
        let now = max(position - Int(delay), 0)
        guard isReading, let index = clips.lastIndex(where: { $0.start <= now }) else { return nil }
        let clip = clips[index]
        let pace = Self.rate * speed
        return Sentence(id: clip.start, previous: index > 0 ? clips[index - 1].start : nil, words: clip.words, share: clip.share, starts: clip.wordStarts.map { Double(clip.start + $0 - now) / pace },
                        end: Double(clip.end - now) / pace)
    }

    func skip(_ seconds: Double) { seek(to: Double(position) / Self.rate + seconds) }

    /// Goes to a place, as far as the sound for it is there.
    func seek(to seconds: Double) {
        guard isReading, let first = clips.first else { return }
        let target = min(max(Int(seconds * Self.rate), first.start), made)
        if target == made, reader == nil, pending == nil { return stop() }
        heard = target
        defer { seeks += 1 }
        if !isPaused { play(from: target) }
        advance()
    }

    /// The sample being played.
    private var position: Int {
        if !isPaused, let player, let node = player.lastRenderTime, node.isSampleTimeValid,
           let time = player.playerTime(forNodeTime: node) {
            heard = min(max(base + Int(Double(time.sampleTime) / time.sampleRate * Self.rate * tempo), heard), made)
        }
        return heard
    }

    // MARK: Engine

    /// Asks for the next sentence unless there's enough sound waiting, and ends the reading once
    /// everything was said.
    private func advance() {
        guard isReading, pending == nil else { return }
        guard Double(made - position) / Self.rate < Self.secondsAhead * max(speed, 1) else { return }
        pendingShare = reader?.progress ?? 1
        guard let pieces = reader?.next() else {
            reader = nil
            if !isPaused, scheduled == 0, heard >= made { stop() }
            return
        }
        lastID += 1
        pending = lastID
        pendingIsWanted = true
        pendingWords = reader?.words ?? []
        do {
            if process == nil { process = try startProcess() }
            try process?.send(id: lastID, pieces: pieces)
        } catch {
            fail("The speech engine could not be started.")
        }
    }

    private func startProcess() throws -> SpeechProcess {
        engineWasReady = false
        return try SpeechProcess(voice: VoiceStore.voice.folder) { [weak self] process, event in
            Task { @MainActor in
                // An engine that was already let go has nothing more to say.
                guard let self, self.process === process else { return }
                switch event {
                case .sound(let id, let data): self.received(id: id, data: data)
                case .ended: self.engineEnded()
                }
            }
        }
    }

    private func received(id: UInt32, data: Data) {
        if id == 0 { engineWasReady = true; return }
        guard id == pending else { return }
        pending = nil
        if pendingIsWanted, isReading, !data.isEmpty {
            #if DEBUG
            // EDITIT_SPEECH_DUMP=out.pcm keeps the sound, so a check can hear what was read.
            if let path = ProcessInfo.processInfo.environment["EDITIT_SPEECH_DUMP"] {
                if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
                if let file = FileHandle(forWritingAtPath: path) { file.seekToEndOfFile(); file.write(data); try? file.close() }
            }
            #endif
            add(data)
        }
        advance()
    }

    private func engineEnded() {
        let wasReading = isReading
        process = nil
        pending = nil
        guard wasReading else { return }
        fail(engineWasReady ? "The speech engine stopped unexpectedly."
             : "The voice could not be loaded. Remove it in Settings → Speech and download it again.")
    }

    // MARK: Sound

    private func add(_ sound: Data) {
        let clip = Clip(start: made, sound: sound, length: sound.count / 2 + Int(Self.gap * Self.rate), words: pendingWords,
                        wordStarts: SpokenWord.starts(of: pendingWords, in: Self.samples(of: sound), rate: Self.rate), share: pendingShare)
        // The player ran dry: its clock went on, so it starts again from here.
        let dry = scheduled == 0, oldest = position - Int(Self.secondsKept * Self.rate)
        clips.append(clip)
        clips.removeAll { $0.end < oldest }
        guard !isPaused else { return }
        if dry { play(from: heard) } else { feed() }
    }

    /// Plays from a place on, through a new round of the player.
    private func play(from place: Int) {
        do {
            if audio == nil { try startAudio() }
        } catch {
            return fail("The sound could not be played: \(error.localizedDescription)")
        }
        round += 1
        scheduled = 0
        player?.stop()
        heard = place
        base = place
        tempo = speed
        fed = place
        feed()
        player?.play()
    }

    /// Gives the player its next few sentences.
    private func feed() {
        for clip in clips where clip.end > fed {
            guard scheduled < 4 else { return }
            schedule(clip, from: max(fed, clip.start))
            fed = clip.end
        }
    }

    /// Opens the sound output.
    private func startAudio() throws {
        let audio = AVAudioEngine(), player = AVAudioPlayerNode()
        audio.attach(player)
        audio.connect(player, to: audio.mainMixerNode, format: Self.format)
        try audio.start()
        self.audio = audio
        self.player = player
        // Headphones going in or out stop the output: go on through the new one.
        routeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.outputChanged() }
        }
    }

    private static let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!

    private func schedule(_ clip: Clip, from place: Int) {
        let skipped = place - clip.start, samples = clip.sound.count / 2
        var sound = Self.samples(of: clip.sound.suffix(max(samples - skipped, 0) * 2))
        sound += [Float](repeating: 0, count: clip.length - skipped - sound.count)
        sound = VoiceTempo.change(sound, speed: tempo, rate: Self.rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(sound.count)),
              let output = buffer.floatChannelData?[0] else { return }
        output.update(from: sound, count: sound.count)
        buffer.frameLength = buffer.frameCapacity
        scheduled += 1
        let round = round
        player?.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in self?.played(round: round, upTo: clip.end) }
        }
    }

    private static func samples(of sound: Data) -> [Float] {
        sound.withUnsafeBytes { bytes in
            (0..<bytes.count / 2).map { Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
    }

    private func played(round: Int, upTo end: Int) {
        guard round == self.round, scheduled > 0 else { return }
        scheduled -= 1
        heard = max(heard, end)
        feed()
        advance()
    }

    private func outputChanged() {
        guard isReading, !isPaused, audio?.isRunning == false else { return }
        stopAudio()
        play(from: heard)
    }

    private func stopAudio() {
        round += 1
        scheduled = 0
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        player?.stop()
        audio?.stop()
        player = nil
        audio = nil
    }
}

/// The running engine: sentences go in as lines of JSON, sound comes back.
private nonisolated final class SpeechProcess: @unchecked Sendable {
    enum Event: Sendable {
        case sound(id: UInt32, Data)
        case ended
    }

    private struct Request: Encodable {
        let id: UInt32
        let pieces: [SpeechPiece]
    }

    private let process = Process()
    private let input: FileHandle

    init(voice: URL, handler: @escaping @Sendable (SpeechProcess, Event) -> Void) throws {
        let inPipe = Pipe(), outPipe = Pipe()
        input = inPipe.fileHandleForWriting
        // Writing to an engine that just died is an error to handle, not a signal that ends EditIt.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/editit-speak")
        process.arguments = [voice.path]
        // Otherwise the 400 MB used while loading stays with the engine.
        process.environment = ProcessInfo.processInfo.environment.merging(["MallocSpaceEfficient": "1"]) { $1 }
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        try process.run()
        let output = outPipe.fileHandleForReading
        let thread = Thread { [self] in
            while let header = Self.read(output, 8) {
                let id = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
                let count = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)) }
                guard let data = count == 0 ? Data() : Self.read(output, Int(count)) else { break }
                handler(self, .sound(id: id, data))
            }
            handler(self, .ended)
        }
        thread.name = "EditIt speech"
        thread.start()
    }

    func send(id: UInt32, pieces: [SpeechPiece]) throws {
        var line = try JSONEncoder().encode(Request(id: id, pieces: pieces))
        line.append(0x0A)
        try input.write(contentsOf: line)
    }

    /// Without input the engine ends by itself.
    func finish() { try? input.close() }

    private static func read(_ handle: FileHandle, _ count: Int) -> Data? {
        var data = Data()
        while data.count < count {
            guard let part = try? handle.read(upToCount: count - data.count), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }
}

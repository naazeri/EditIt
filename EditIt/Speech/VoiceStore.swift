import CommonCrypto
import Combine
import Foundation

/// A model that speech needs (the voice of Read Aloud, the ears of dictation): a separate download,
/// kept in Application Support.
///
/// Big files come in small pieces over several connections. Pieces that are done stay on
/// disk, so a paused or broken download goes on where it stopped.
final class VoiceStore: ObservableObject {
    static let voice = VoiceStore(.voice)
    static let dictation = VoiceStore(.dictation)

    enum State: Equatable {
        case missing
        case downloading(Double)
        case paused(Double)
        case ready

        /// How much is here, while a download is under way or paused.
        var fraction: Double? {
            switch self {
            case .downloading(let fraction), .paused(let fraction): fraction
            case .missing, .ready: nil
            }
        }
    }

    @Published private(set) var state: State = .missing
    /// Why the last download stopped, for the Settings window.
    @Published private(set) var failure: String?
    private var task: Task<Void, Never>?
    /// What stopping the running download is for.
    private enum Stop { case pause, cancel }
    private var stopping: Stop?
    private var completion: ((Bool, String?) -> Void)?

    let model: SpeechModel
    /// The downloaded model, as its engine takes it.
    var folder: URL { base.appendingPathComponent(model.folder, isDirectory: true) }
    private var partial: URL { base.appendingPathComponent(model.folder + ".partial", isDirectory: true) }
    private var base: URL { AppPaths.supportDirectory.appendingPathComponent("Voices", isDirectory: true) }

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: model.size, countStyle: .file) }

    private init(_ model: SpeechModel) {
        self.model = model
        if model.isComplete(in: folder) { state = .ready }
    }

    /// Whether part of the model is already here from a download that didn't finish.
    var hasPartial: Bool { FileManager.default.fileExists(atPath: partial.path) }

    /// Downloads the model, then calls back with whether it's there. Pausing doesn't call back.
    func download(completion: ((Bool, String?) -> Void)? = nil) {
        guard state == .missing else { return }
        self.completion = completion
        start(from: 0)
    }

    func resume() {
        guard case .paused(let fraction) = state else { return }
        start(from: fraction)
    }

    private func start(from fraction: Double) {
        failure = nil
        stopping = nil
        state = .downloading(fraction)
        let download = VoiceDownload(model, folder: partial) { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading(let shown) = self.state, fraction > shown else { return }
                self.state = .downloading(fraction)
            }
        }
        task = Task {
            var problem: String?
            do {
                try await download.run()
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.moveItem(at: partial, to: folder)
            } catch {
                problem = Task.isCancelled ? nil : error.localizedDescription
            }
            task = nil
            if model.isComplete(in: folder) { return finish(.ready) }
            if stopping == .pause, let fraction = state.fraction { state = .paused(fraction); return }
            if stopping == .cancel { try? FileManager.default.removeItem(at: partial) }
            finish(.missing, problem)
        }
    }

    private func finish(_ state: State, _ problem: String? = nil) {
        failure = problem
        self.state = state
        let completion = completion
        self.completion = nil
        completion?(state == .ready, problem)
    }

    /// Stops for now; what's here stays.
    func pause() { stop(for: .pause) }

    /// Stops and throws away what was downloaded.
    func cancel() {
        guard case .paused = state else { return stop(for: .cancel) }
        try? FileManager.default.removeItem(at: partial)
        finish(.missing)
    }

    private func stop(for reason: Stop) {
        guard let task else { return }
        stopping = reason
        task.cancel()
    }

    /// Deletes the model, and what's left of an unfinished download.
    func remove() {
        guard task == nil, state.fraction == nil else { return }
        // Whatever is using it stops first.
        if self === Self.voice { SpeechController.shared.shutDown() } else { DictationController.shared.cancel() }
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: partial)
        failure = nil
        state = .missing
    }
}

/// What a model is made of. Pinned to one revision, so it always matches its engine.
nonisolated struct SpeechModel: Sendable {
    struct File: Sendable {
        let path: String
        let size: Int64
        let sha256: String
    }

    /// What the dialogs call it.
    let name: String
    let folder: String
    let source: URL
    let files: [File]
    let size: Int64

    private init(name: String, folder: String, source: String, files: [File]) {
        self.name = name
        self.folder = folder
        self.files = files
        size = files.reduce(0) { $0 + $1.size }
        var url = URL(string: source)!
        #if DEBUG
        // Automated checks download from a local server.
        if let custom = ProcessInfo.processInfo.environment["EDITIT_VOICE_URL"], let local = URL(string: custom) { url = local }
        #endif
        self.source = url
    }

    /// Pokka, Persian and English.
    static let voice = SpeechModel(name: "voice", folder: "pokka-1",
                                   source: "https://huggingface.co/bgub/pokka/resolve/b446ce463298e0b45565b8885c6ab5d74b5e141e/pokka-q8/", files: [
        File(path: "assets/LICENSES.md", size: 1_659,
             sha256: "2aced9f3ec5c13760b577ca004a8031d8acff3d08f4fc4f380eebbae7539962a"),
        File(path: "voices/ATTRIBUTION.md", size: 7_961,
             sha256: "17b1ce618419fe2aa438b66138e4d65997b3bfd3c0bc01f5ea571c72f81e836a"),
        File(path: "config.json", size: 1_683,
             sha256: "fdae4ba6ff648fcf19ab3fa12643a368f14ce7aa0cdfb2a7eecb14850301c23f"),
        File(path: "tokenizer-v5.json", size: 961_201,
             sha256: "631b948cc618319785a833f1d210b2d4c4278e7a2690cc0d559578e771036b46"),
        File(path: "assets/en_us.json.gz", size: 1_347_651,
             sha256: "321b89f9cb51f374bee52c06d29a12af8bace6319266568d37c61185163f99b0"),
        File(path: "assets/en_pos.bin.gz", size: 1_289_314,
             sha256: "27a7d8252ec54e0d1606bc749c2bb6ca30bd135a6b5ca90b1f0f3fdc8dd636e0"),
        File(path: "voices/voices.json", size: 25_971,
             sha256: "615dabde306764eafbd84afba8a6a74f51e4f7ad661e0b83fb7453d7155beb7d"),
        File(path: "voices/presets/fa.safetensors", size: 8_568,
             sha256: "a833a0831d6aead58444c5a7dd1129a2ea5dec3543ac988719a14bff5df32ee4"),
        File(path: "model.safetensors", size: 486_576_568,
             sha256: "ab8ede4792d1efb9ac0d91825737ed9ae44c7ffdb93ef98463a57afc1f11b514"),
    ])

    /// TinyASR, Persian and English.
    static let dictation = SpeechModel(name: "dictation model", folder: "tinyasr-1",
                                       source: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/7a22af6ecb5b28aab96afb92be6b528b079a4d7d/", files: [
        File(path: "LICENSE", size: 35_149,
             sha256: "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986"),
        File(path: "models/silero_vad.onnx.gz", size: 1_936_861,
             sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13"),
        File(path: "models/en-fa.tzf.gz", size: 30_111_631,
             sha256: "026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411"),
    ])

    func isComplete(in folder: URL) -> Bool {
        files.allSatisfy { Self.sizeOnDisk(folder.appendingPathComponent($0.path)) == $0.size }
    }

    static func sizeOnDisk(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }
}

private nonisolated enum VoiceError: LocalizedError {
    case space(Int64), server(Int), damaged

    var errorDescription: String? {
        switch self {
        case .space(let bytes):
            "There isn’t enough free space on this Mac. The download needs \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) more."
        case .server(let code): "The server answered with error \(code). Try again later."
        case .damaged: "The download was damaged. Please try again."
        }
    }
}

/// One run of the download, off the main thread.
private actor VoiceDownload {
    private static let pieceSize: Int64 = 4 << 20
    private static let connections = 6

    private struct Piece: Sendable {
        let index: Int
        let file: SpeechModel.File
        let offset: Int64
        let length: Int64
    }

    private let model: SpeechModel
    private let folder: URL
    private let report: @Sendable (Double) -> Void
    private var waiting: [Piece] = []
    private var done: Set<Int> = []
    private var doneBytes: Int64 = 0
    private let arriving = Arriving()
    private var doneFile: URL { folder.appendingPathComponent("pieces.json") }

    init(_ model: SpeechModel, folder: URL, report: @escaping @Sendable (Double) -> Void) {
        self.model = model
        self.folder = folder
        self.report = report
    }

    func run() async throws {
        try prepare()
        // Counts the unfinished pieces too, or a slow connection would seem stuck.
        let progress = Task {
            while !Task.isCancelled {
                report(Double(doneBytes + arriving.bytes) / Double(model.size))
                try? await Task.sleep(for: .seconds(0.3))
            }
        }
        defer { progress.cancel() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<Self.connections { group.addTask { try await self.work() } }
            try await group.waitForAll()
        }
        for file in model.files {
            try Task.checkCancellation()
            guard try Self.hash(folder.appendingPathComponent(file.path)) == file.sha256 else {
                try? FileManager.default.removeItem(at: folder)
                throw VoiceError.damaged
            }
        }
        try FileManager.default.removeItem(at: doneFile)
    }

    private func prepare() throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        done = Set(JSONDecoder.decodeIfPossible([Int].self, at: doneFile) ?? [])
        var index = 0
        for file in model.files {
            let url = folder.appendingPathComponent(file.path)
            let whole = SpeechModel.sizeOnDisk(url) == file.size
            var offset: Int64 = 0
            while offset < file.size {
                let piece = Piece(index: index, file: file, offset: offset, length: min(Self.pieceSize, file.size - offset))
                if whole, done.contains(index) { doneBytes += piece.length } else { done.remove(index); waiting.append(piece) }
                offset += piece.length
                index += 1
            }
        }
        // The hole in a file being filled takes no space yet, so what's left must fit.
        let needed = model.size - doneBytes + 100_000_000
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < needed { throw VoiceError.space(needed - free) }
        for file in model.files {
            let url = folder.appendingPathComponent(file.path)
            guard SpeechModel.sizeOnDisk(url) != file.size else { continue }
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            files.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.size))
            try handle.close()
        }
        report(Double(doneBytes) / Double(model.size))
    }

    private func next() -> Piece? { waiting.isEmpty ? nil : waiting.removeFirst() }

    private func finished(_ piece: Piece, _ data: Data) throws {
        let handle = try FileHandle(forWritingTo: folder.appendingPathComponent(piece.file.path))
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(piece.offset))
        try handle.write(contentsOf: data)
        done.insert(piece.index)
        try JSONEncoder().encode(done.sorted()).write(to: doneFile, options: .atomic)
        doneBytes += piece.length
        report(Double(doneBytes) / Double(model.size))
    }

    /// One connection: takes piece after piece. Each worker has its own session, because one
    /// session would put them all on a single connection.
    private nonisolated func work() async throws {
        while let piece = await next() {
            var attempt = 0
            while true {
                try Task.checkCancellation()
                do {
                    let data = try await fetch(piece, patience: 45 * Double(1 << min(attempt, 4)))
                    try await finished(piece, data)
                    break
                } catch {
                    try Task.checkCancellation()
                    attempt += 1
                    // Gone, or not letting anyone in: asking again won't help.
                    if case VoiceError.server(let code) = error, (400..<500).contains(code), code != 408, code != 429 { throw error }
                    if (error as? CocoaError) != nil || attempt >= 8 { throw error }
                    try await Task.sleep(for: .seconds(attempt == 1 ? 0.3 : Double(min(attempt * 2, 15))))
                }
            }
        }
    }

    /// A connection that stalls, or crawls past its time, is dropped for a new one.
    private nonisolated func fetch(_ piece: Piece, patience: TimeInterval) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = patience
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: model.source.appendingPathComponent(piece.file.path))
        let end = piece.offset + piece.length - 1
        request.setValue("bytes=\(piece.offset)-\(end)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let counter = PieceCounter(arriving)
        defer { counter.end() }
        let (data, response) = try await session.data(for: request, delegate: counter)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 206 || (code == 200 && piece.length == piece.file.size) else {
            throw VoiceError.server(code)
        }
        guard data.count == piece.length else { throw URLError(.networkConnectionLost) }
        return data
    }

    private static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 4 << 20), !data.isEmpty else { return false }
            data.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG($0.count)) }
            return true
        }) {}
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// The bytes of pieces still coming in.
private nonisolated final class Arriving: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [URLSessionTask] = []

    var bytes: Int64 { lock.withLock { tasks.reduce(0) { $0 + $1.countOfBytesReceived } } }
    func add(_ task: URLSessionTask) { lock.withLock { tasks.append(task) } }
    func remove(_ task: URLSessionTask) { lock.withLock { tasks.removeAll { $0 === task } } }
}

private nonisolated final class PieceCounter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let arriving: Arriving
    private let lock = NSLock()
    private var task: URLSessionTask?

    init(_ arriving: Arriving) { self.arriving = arriving }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { self.task = task }
        arriving.add(task)
    }

    func end() { if let task = lock.withLock({ task }) { arriving.remove(task) } }
}

private nonisolated extension JSONDecoder {
    static func decodeIfPossible<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

import AVFAudio
import AudioToolbox
import EditItCore
import UniformTypeIdentifiers

/// Writes the voice (24 kHz, mono, 16 bit) to a compressed file, piece by piece. The bit rates are well
/// above what speech needs to sound the same as the original. Not for use from two threads at once.
nonisolated class AudioFileWriter: @unchecked Sendable {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The sound could not be written to the file." }
    }

    static let rate = 24_000

    static func make(_ format: AudioFileFormat, at url: URL) throws -> AudioFileWriter {
        switch format {
        case .m4a: try AACWriter(url)
        case .ogg: try OpusWriter(url)
        case .mp3: try MP3Writer(url)
        }
    }

    func write(_ sound: Data) throws {}
    func finish() throws {}
    /// Stops without a usable file.
    func cancel() {}

    fileprivate static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true)!

    fileprivate static func buffer(_ sound: Data) -> AVAudioPCMBuffer? {
        let count = sound.count / 2
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(count, 1))),
              let target = buffer.int16ChannelData?[0] else { return nil }
        sound.withUnsafeBytes { UnsafeMutableRawPointer(target).copyMemory(from: $0.baseAddress!, byteCount: count * 2) }
        buffer.frameLength = AVAudioFrameCount(count)
        return buffer
    }
}

private nonisolated final class AACWriter: AudioFileWriter, @unchecked Sendable {
    private var file: AVAudioFile?
    /// The file takes sound at its own rate only.
    private let converter: AVAudioConverter?
    private let url: URL

    init(_ url: URL) throws {
        self.url = url
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000,
            AVEncoderAudioQualityKey: AVAudioQuality.max.rawValue,
        ], commonFormat: .pcmFormatInt16, interleaved: true)
        self.file = file
        converter = AVAudioConverter(from: Self.format, to: file.processingFormat)
    }

    override func write(_ sound: Data) throws { try convert(Self.buffer(sound)) }

    private func convert(_ buffer: AVAudioPCMBuffer?) throws {
        guard let file, let converter else { throw Failure() }
        try converter.run(buffer) {
            AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000)
        } output: { try file.write(from: $0) }
    }

    override func finish() throws {
        try convert(nil)
        file = nil
        // The index goes to the front, so the file can play while it's still loading.
        var id: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readWritePermission, kAudioFileM4AType, &id) == noErr, let id else { return }
        AudioFileOptimize(id)
        AudioFileClose(id)
    }

    override func cancel() { file = nil }
}

private nonisolated final class OpusWriter: AudioFileWriter, @unchecked Sendable {
    private let file: FileHandle
    private let converter: AVAudioConverter
    private let opus: AVAudioFormat
    private var ogg: OggOpus?
    private var length = 0

    init(_ url: URL) throws {
        var description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                                      mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        guard let opus = AVAudioFormat(streamDescription: &description), let converter = AVAudioConverter(from: Self.format, to: opus),
              FileManager.default.createFile(atPath: url.path, contents: nil) else { throw Failure() }
        converter.bitRate = 64_000
        self.opus = opus
        self.converter = converter
        file = try FileHandle(forWritingTo: url)
    }

    override func write(_ sound: Data) throws {
        length += sound.count / 2
        try convert(Self.buffer(sound))
    }

    private func convert(_ buffer: AVAudioPCMBuffer?) throws {
        try converter.run(buffer) { [opus, converter] in
            AVAudioCompressedBuffer(format: opus, packetCapacity: 50, maximumPacketSize: max(converter.maximumOutputPacketSize, 1500))
        } output: { packets in
            if ogg == nil {
                var new = OggOpus(skip: Int(converter.primeInfo.leadingFrames))
                try file.write(contentsOf: new.head(inputRate: Self.rate))
                ogg = new
            }
            for i in 0..<Int(packets.packetCount) {
                guard let place = packets.packetDescriptions?[i] else { throw Failure() }
                let packet = Data(bytes: packets.data + Int(place.mStartOffset), count: Int(place.mDataByteSize))
                if let page = ogg?.add(packet, samples: 960), !page.isEmpty { try file.write(contentsOf: page) }
            }
        }
    }

    override func finish() throws {
        try convert(nil)
        guard let page = ogg?.end(length: length * 2) else { throw Failure() }
        try file.write(contentsOf: page)
        try file.close()
    }

    override func cancel() { try? file.close() }
}

/// macOS has no MP3 encoder, so this needs the `lame` command (as from Homebrew).
private nonisolated final class MP3Writer: AudioFileWriter, @unchecked Sendable {
    private let process = Process()
    private let input: FileHandle

    init(_ url: URL) throws {
        guard let lame = AudioFileFormat.lame else { throw Failure() }
        let pipe = Pipe()
        input = pipe.fileHandleForWriting
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = lame
        process.arguments = ["--quiet", "-r", "-s", "24", "--bitwidth", "16", "--signed", "--little-endian", "-m", "m", "-q", "0", "-b", "128", "-", url.path]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    override func write(_ sound: Data) throws { try input.write(contentsOf: sound) }

    override func finish() throws {
        try input.close()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure() }
    }

    override func cancel() {
        try? input.close()
        process.terminate()
    }
}

nonisolated extension AudioFileFormat {
    static let lame = ["/opt/homebrew/bin/lame", "/usr/local/bin/lame"].first(where: FileManager.default.isExecutableFile).map(URL.init(fileURLWithPath:))
    var type: UTType? { UTType(filenameExtension: rawValue) }
    /// What can be written on this Mac.
    static var available: [AudioFileFormat] { allCases.filter { $0 != .mp3 || lame != nil } }
}

private nonisolated extension AVAudioConverter {
    /// Converts one buffer, or with nil what's left inside, handing out the results as they come.
    func run<Output: AVAudioBuffer>(_ input: AVAudioPCMBuffer?, make: () -> Output?, output: (Output) throws -> Void) throws {
        nonisolated(unsafe) var waiting = input
        let ends = input == nil
        while true {
            guard let result = make() else { throw AudioFileWriter.Failure() }
            var problem: NSError?
            let status = convert(to: result, error: &problem) { _, state in
                if let buffer = waiting {
                    waiting = nil
                    state.pointee = .haveData
                    return buffer
                }
                state.pointee = ends ? .endOfStream : .noDataNow
                return nil
            }
            if status == .error { throw problem ?? AudioFileWriter.Failure() }
            let count = (result as? AVAudioPCMBuffer)?.frameLength ?? (result as? AVAudioCompressedBuffer)?.packetCount ?? 0
            if count > 0 { try output(result) }
            if status != .haveData { return }
        }
    }
}

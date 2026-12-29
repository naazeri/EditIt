import Foundation

/// Puts Opus packets into an Ogg file (RFC 3533 and RFC 7845): macOS makes the packets but writes
/// no such file. One mono stream; places are counted at Opus's fixed 48 kHz.
public struct OggOpus {
    private static let packetsPerPage = 50
    private var packets: [Data] = []
    private var page: UInt32 = 0
    private let skip: Int
    private var place: Int
    private let serial: UInt32

    /// - Parameter skip: samples at the start that come from the encoder, not from the sound.
    public init(skip: Int, serial: UInt32 = .random(in: 1 ... .max)) {
        self.skip = skip
        self.serial = serial
        place = 0
    }

    /// The two pages every file starts with.
    public mutating func head(inputRate: Int) -> Data {
        var head = Data("OpusHead".utf8) + [1, 1]
        head.append(little: UInt16(skip))
        head.append(little: UInt32(inputRate))
        head += [0, 0, 0]
        let maker = Data("EditIt".utf8)
        var tags = Data("OpusTags".utf8)
        tags.append(little: UInt32(maker.count))
        tags += maker
        tags.append(little: UInt32(0))
        return makePage([head], place: 0, first: true) + makePage([tags], place: 0)
    }

    /// Takes a packet, and gives a page once there are enough. The last ones wait for `end`.
    public mutating func add(_ packet: Data, samples: Int) -> Data {
        var result = Data()
        if packets.count == Self.packetsPerPage {
            result = makePage(packets, place: place)
            packets = []
        }
        packets.append(packet)
        place += samples
        return result
    }

    /// - Parameter length: samples of real sound, so players leave out the padding after it.
    public mutating func end(length: Int) -> Data { makePage(packets, place: min(place, skip + length), last: true) }

    private mutating func makePage(_ packets: [Data], place: Int, first: Bool = false, last: Bool = false) -> Data {
        var sizes: [UInt8] = []
        for packet in packets {
            sizes += [UInt8](repeating: 255, count: packet.count / 255)
            sizes.append(UInt8(packet.count % 255))
        }
        precondition(sizes.count <= 255)
        var data = Data("OggS".utf8) + [0, (first ? 2 : 0) | (last ? 4 : 0)]
        data.append(little: UInt64(place))
        data.append(little: serial)
        data.append(little: page)
        data.append(little: UInt32(0))
        data.append(UInt8(sizes.count))
        data += sizes
        for packet in packets { data += packet }
        withUnsafeBytes(of: Self.checksum(data).littleEndian) { data.replaceSubrange(22..<26, with: $0) }
        page += 1
        return data
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index) << 24) { sum, _ in sum & 0x8000_0000 != 0 ? sum << 1 ^ 0x04C1_1DB7 : sum << 1 }
    }

    static func checksum(_ data: Data) -> UInt32 {
        data.reduce(0) { $0 << 8 ^ table[Int(UInt8($0 >> 24) ^ $1)] }
    }
}

private extension Data {
    mutating func append(little value: some FixedWidthInteger) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}

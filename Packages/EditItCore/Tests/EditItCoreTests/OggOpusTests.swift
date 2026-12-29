import Foundation
import Testing
@testable import EditItCore

@Suite struct OggOpusTests {
    /// Splits a file into pages, checking each one's checksum.
    private func pages(_ file: Data) -> [(flags: UInt8, place: UInt64, number: UInt32, sizes: [UInt8], body: Data)] {
        var result: [(UInt8, UInt64, UInt32, [UInt8], Data)] = [], rest = [UInt8](file)
        while !rest.isEmpty {
            #expect(Array(rest[0..<4]) == Array("OggS".utf8))
            func number(_ at: Int, _ count: Int) -> UInt64 { (0..<count).reduce(0) { $0 | UInt64(rest[at + $1]) << (8 * UInt64($1)) } }
            let sizes = Array(rest[27..<27 + Int(rest[26])]), start = 27 + sizes.count, end = start + sizes.reduce(0) { $0 + Int($1) }
            var page = Data(rest[0..<end])
            let sum = UInt32(number(22, 4))
            page.replaceSubrange(22..<26, with: [0, 0, 0, 0])
            #expect(OggOpus.checksum(page) == sum)
            result.append((rest[5], number(6, 8), UInt32(number(18, 4)), sizes, Data(rest[start..<end])))
            rest.removeFirst(end)
        }
        return result
    }

    @Test func pagesHoldThePackets() {
        var ogg = OggOpus(skip: 312, serial: 7), file = ogg.head(inputRate: 24_000)
        // 255 needs a closing zero, 600 spans three parts.
        let packets = (0..<120).map { Data(repeating: UInt8($0), count: [160, 255, 600][$0 % 3]) }
        for packet in packets { file += ogg.add(packet, samples: 960) }
        file += ogg.end(length: 120 * 960 - 500)
        let all = pages(file)
        #expect(all.map(\.flags) == [2, 0, 0, 0, 4])
        #expect(all.map(\.number) == [0, 1, 2, 3, 4])
        #expect(all.map(\.place) == [0, 0, 48_000, 96_000, UInt64(120 * 960 - 500 + 312)])
        #expect(all[0].body.prefix(8) == Data("OpusHead".utf8) && all[0].body.count == 19)
        #expect(all[1].body.prefix(8) == Data("OpusTags".utf8))
        #expect(all.dropFirst(2).reduce(Data()) { $0 + $1.body } == packets.reduce(Data(), +))
        #expect(all.dropFirst(2).flatMap(\.sizes).count { $0 < 255 } == 120)
    }

    /// The checksum of a page any Ogg file could start with, worked out bit by bit.
    @Test func checksumMatchesTheDefinition() {
        let data = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 * 7) })
        var slow: UInt32 = 0
        for byte in data {
            slow ^= UInt32(byte) << 24
            for _ in 0..<8 { slow = slow & 0x8000_0000 != 0 ? slow << 1 ^ 0x04C1_1DB7 : slow << 1 }
        }
        #expect(OggOpus.checksum(data) == slow)
    }
}

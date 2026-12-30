import Foundation
import Testing
@testable import EditItCore

@Suite struct SubtitlesTests {
    static let srt = """
    1
    00:00:05,800 --> 00:00:07,000
    سلام،

    2
    00:00:07,240 --> 00:00:09,420
    <i>هوا امروز</i> خوب است.
    - {\\an8}دوم

    3
    00:00:10,000 --> 00:00:11,000
    2024

    4
    01:08:39,297 --> 01:08:43,117
    a < b &amp; c

    """

    private func marked(_ text: String, _ range: NSRange? = nil) -> [String] {
        let string = text as NSString
        return Subtitles.markup(in: string, range: range ?? NSRange(location: 0, length: string.length))
            .map { string.substring(with: $0).trimmingCharacters(in: .newlines) }
    }

    @Test func cues() {
        #expect(Subtitles.cues(in: Self.srt) == [
            .init(time: "00:05", lines: ["سلام،"]), .init(time: "00:07", lines: ["هوا امروز خوب است.", "- دوم"]),
            .init(time: "00:10", lines: ["2024"]), .init(time: "1:08:39", lines: ["a < b & c"]),
        ])
        #expect(Subtitles.cues(in: "just text\n12\n").isEmpty)
        #expect(Subtitles.cues(in: "").isEmpty)
    }

    @Test func dimsOnlyNumbersAndTimes() {
        #expect(marked(Self.srt) == ["1", "00:00:05,800 --> 00:00:07,000", "2", "00:00:07,240 --> 00:00:09,420",
                                     "3", "00:00:10,000 --> 00:00:11,000", "4", "01:08:39,297 --> 01:08:43,117"])
        // A piece of the file is judged by the lines around it.
        let two = (Self.srt as NSString).range(of: "2\n00:00:07")
        #expect(marked(Self.srt, NSRange(location: two.location, length: 2)) == ["2"])
        #expect(marked("a --> b\nx -> y\n5\n") == [])
        #expect(marked("1\n00:00:01,000 --> 00:00:02,000\nno blank line\n2\n00:00:03,000 --> 00:00:04,000\nb").count == 4)
    }

    @Test func webVTT() {
        let vtt = "WEBVTT Kind: captions\n\nNOTE not shown\n\nintro\n00:01.000 --> 00:02.000 align:start\n<v Anna>Hi <00:01.500>there\n\nSTYLE\n::cue {}\n\n00:03.000 --> 00:04.000\nBye."
        #expect(Subtitles.cues(in: vtt) == [.init(time: "00:01", lines: ["Hi there"]), .init(time: "00:03", lines: ["Bye."])])
        #expect(marked(vtt) == ["WEBVTT Kind: captions", "intro", "00:01.000 --> 00:02.000 align:start", "00:03.000 --> 00:04.000"])
        #expect(Subtitles.spoken(vtt) == "Hi there Bye.")
    }

    @Test func spoken() {
        #expect(Subtitles.spoken(Self.srt) == "سلام، هوا امروز خوب است.\n- دوم 2024 a < b & c")
        // Selected from the middle of the times to the next number.
        #expect(Subtitles.spoken("05,800 --> 00:00:07,000\nسلام،\n\n2\n00:00:07,240 --> 00:") == "سلام،")
        #expect(Subtitles.spoken("only words") == "only words")
        #expect(Subtitles.flowing(Array(repeating: "بدون نقطه", count: 200)).split(separator: "\n").allSatisfy { $0.count < 330 })
    }

    @Test func languages() {
        #expect(LanguageRegistry.detect(fileName: "فیلم.SRT").isSubtitles)
        #expect(LanguageRegistry.detect(fileName: "a.vtt").hasPreview)
        let ass = LanguageRegistry.detect(fileName: "a.ssa")
        #expect(ass.id == "ass" && !ass.hasPreview && !ass.hasHighlighting)
        #expect(ContentDetector.isRightToLeft(Self.srt) == true)
    }

    @Test func longFileIsFast() {
        let text = String(repeating: "12\n00:00:05,800 --> 00:00:07,000\nیک خط زیرنویس معمولی\n\n", count: 20_000)
        let clock = ContinuousClock()
        var count = 0
        let all = clock.measure { count = Subtitles.cues(in: text).count }
        #expect(count == 20_000)
        #expect(all < .seconds(4))
        print("20,000 subtitles:", all)
        let string = text as NSString
        #expect(clock.measure { _ = Subtitles.markup(in: string, range: string.lineRange(for: NSRange(location: 500_000, length: 4000))) } < .milliseconds(500))
    }
}

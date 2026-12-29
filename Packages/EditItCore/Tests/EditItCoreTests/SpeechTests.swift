import Foundation
import Testing
@testable import EditItCore

@Suite struct SpeechTests {
    @Test(arguments: [
        ("43%", "چهل و سه درصد"), ("۴۳٪", "چهل و سه درصد"), ("3.5", "سه ممیز پنج"), ("2.05", "دو ممیز صفر پنج"),
        ("7:45", "هفت و چهل و پنج دقیقه"), ("8:00", "هشت"), ("$1,250.50", "هزار و دویست و پنجاه ممیز پنجاه دلار"),
        ("0912 345 6789", "صفر نهصد و دوازده، سیصد و چهل و پنج، شصت و هفت، هشتاد و نه"),
        ("2026-12-26", "بیست و شش دسامبر دو هزار و بیست و شش"), ("۱۴۰۵/۱۰/۷", "هفت دی هزار و چهارصد و پنج"),
        ("1.2.1", "یک نقطه دو نقطه یک"), ("10-20", "ده تا بیست"), ("-5", "منفی پنج"),
        ("386,600", "سیصد و هشتاد و شش هزار و ششصد"), ("۱٬۲۵۰٬۰۰۰", "یک میلیون و دویست و پنجاه هزار"),
        ("007", "صفر صفر هفت"), ("0", "صفر"), ("0.5", "صفر ممیز پنج"), ("€20", "بیست یورو"),
        ("021-88", "صفر بیست و یک، هشتاد و هشت"), ("99:99:99", "نود و نه:نود و نه:نود و نه"),
        ("6037991234567890", "شش صفر سه هفت نه نه یک دو سه چهار پنج شش هفت هشت نه صفر"),
        ("1000", "هزار"), ("بدون عدد", "بدون عدد"),
    ])
    func numbers(text: String, spoken: String) {
        #expect(SpeechNumbers.spellOut(text) == spoken)
    }

    private func read(_ text: String) -> [[SpeechPiece]] {
        var reader = SpeechReader(text), all: [[SpeechPiece]] = []
        while let sentence = reader.next() { all.append(sentence) }
        return all
    }

    @Test func englishWordsStayInsideThePersianSentence() {
        #expect(read("فروش QuickBooks و CAD و Helcim است. بعدی چیست؟") == [
            [.fa("فروش "), .en("quick"), .en("books"), .fa(" و "), .en("C"), .ipa("ˈA"), .en("D"), .fa(" و "),
             .ipa("hˈɛlsɪm"), .fa(" است.")],
            [.fa("بعدی چیست؟")],
        ])
        #expect(read("پیام e-transfer و README و APIs") == [
            [.fa("پیام "), .en("e"), .en("transfer"), .fa(" و "), .en("read"), .en("me"), .fa(" و "),
             .ipa("ˈA"), .en("P"), .en("I's"), .fa(".")],
        ])
        #expect(read("مدل GPT-4 و M1") == [
            [.fa("مدل "), .en("G"), .en("P"), .en("T"), .fa(" چهار و "), .en("M"), .fa(" یک.")],
        ])
    }

    @Test func dotsBeforeEnglishWordsAreSaid() {
        #expect(read("قیمت .com در example.com است") == [
            [.fa("قیمت "), .en("dot"), .en("com"), .fa(" در "), .en("example"), .en("dot"), .en("com"), .fa(" است.")],
        ])
        #expect(read("راهنمای Cloudflare را ببین") == [
            [.fa("راهنمای "), .en("cloud"), .en("flare"), .fa(" را ببین.")],
        ])
        #expect(read("یعنی e.g. همین...سلام") == [[.fa("یعنی "), .en("e"), .fa("."), .en("g"), .fa(". همین...سلام.")]])
    }

    @Test func englishSentencesGoWhole() {
        #expect(read("This costs $5 now. Dr. Who? Yes.") == [
            [.english("This costs $5 now.")], [.english("Dr. Who?")], [.english("Yes.")],
        ])
        #expect(read("سلام خوبی. Nice to meet you.") == [[.fa("سلام خوبی.")], [.english("Nice to meet you.")]])
    }

    @Test func shortLinesAreSaidTogether() {
        #expect(read("نام\nمقدار\nHelcim\nتوضیح\nاین جمله به اندازه کافی بلند است.\nبعدی") == [
            [.fa("نام. مقدار.")], [.english("Helcim")], [.fa("توضیح. این جمله به اندازه کافی بلند است.")], [.fa("بعدی.")],
        ])
    }

    @Test func marksAreNotRead() {
        #expect(read("• مورد اول ✅\n\n---\n2. مورد **دوم**\n🎉") == [[.fa("مورد اول. دو، مورد دوم.")]])
        #expect(read("به https://www.github.com/a/b?c=1. برو") == [
            [.fa("به "), .en("github"), .en("dot"), .en("com"), .fa(".")], [.fa("برو.")],
        ])
        #expect(read("").isEmpty)
        #expect(read(" \n\n .. \n").isEmpty)
    }

    @Test func longSentencesAreSplit() {
        let long = Array(repeating: "این یک جمله خیلی بلند است", count: 40).joined(separator: "، ")
        let parts = read(long)
        #expect(parts.count > 4)
        for case .fa(let text) in parts.flatMap({ $0 }) { #expect(text.count <= SpeechReader.longest) }
        let words = long.components(separatedBy: " ").count
        #expect(parts.flatMap { $0 }.reduce(0) { n, p in if case .fa(let t) = p { n + t.components(separatedBy: " ").count } else { n } } == words)
        // One line without any space or end loses nothing.
        let solid = read(String(repeating: "ب", count: 9000)).flatMap { $0 }
        #expect(solid.reduce(0) { n, p in if case .fa(let t) = p { n + t.count { $0 == "ب" } } else { n } } == 9000)
    }

    @Test func piecesAreEncodedForTheEngine() throws {
        let json = try JSONEncoder().encode([SpeechPiece.fa("سلام"), .en("hi")])
        #expect(String(decoding: json, as: UTF8.self) == #"[{"fa":"سلام"},{"en":"hi"}]"#)
    }

    @Test func progressGoesFromNothingToAll() {
        var reader = SpeechReader("سلام، این جملهٔ اول است. این هم جملهٔ دوم است.\nو این یکی جملهٔ سوم در خط بعد است.\n")
        var last = reader.progress
        #expect(last == 0)
        while reader.next() != nil {
            #expect(reader.progress >= last)
            last = reader.progress
        }
        #expect(last == 1)
        #expect(SpeechReader("").progress == 1)
    }

    @Test(arguments: [
        ("سلام دنیا.", nil, nil, "سلام دنیا."), ("خوبی؟", ".", nil, " خوبی؟"), ("خوبی؟", " ", nil, "خوبی؟"), ("خوبی؟", "\n", nil, "خوبی؟"),
        ("hello", "(", ")", "hello"), ("، بعد", "د", nil, "، بعد"), ("one", "a", "b", " one "), ("  ", "a", "b", ""),
    ] as [(String, Character?, Character?, String)])
    func dictatedWordsFitIn(words: String, before: Character?, after: Character?, fitted: String) {
        #expect(DictationText.fitted(words, after: before, before: after) == fitted)
    }

    @Test func speechSettingsSurviveBadValues() throws {
        let read = { try JSONDecoder().decode(AppSettings.self, from: Data(($0 as String).utf8)) }
        #expect(try read(#"{"readAloudSpeed":9,"dictationLanguage":"xx"}"#).readAloudSpeed == 2)
        #expect(try read(#"{"dictationLanguage":"xx"}"#).dictationLanguage == nil)
        #expect(try read(#"{"dictationLanguage":"fa","readAloudSpeed":1.5}"#).dictationLanguage == .persian)
        let odd = try read(#"{"readAloudBack":0,"readAloudForward":500,"playerPlace":"moon"}"#)
        #expect(odd.readAloudBack == 1 && odd.readAloudForward == 60 && odd.playerPlace == .bottomBar)
        #expect(try read(#"{"readAloudBack":7,"playerPlace":"floating"}"#).readAloudBack == 7)
        #expect(try read(#"{"readAloudBack":7,"playerPlace":"floating"}"#).playerPlace == .floating)
    }

    /// Twice as fast must still be the same tone, as loud and without gaps.
    @Test(arguments: [0.75, 1.25, 1.5, 2.0]) func tempoKeepsThePitch(speed: Double) {
        let rate = 24_000.0, tone = (0..<48_000).map { Float(sin(2 * Double.pi * 200 * Double($0) / rate)) }
        let result = VoiceTempo.change(tone, speed: speed, rate: rate)
        #expect(result.count == Int((48_000 / speed).rounded()))
        let middle = Array(result[4000..<(result.count - 4000)])
        let waves = zip(middle, middle.dropFirst()).count { $0 < 0 && $1 >= 0 }
        #expect(abs(Double(waves) / (Double(middle.count) / rate) - 200) < 3)
        for i in stride(from: 0, to: middle.count - 480, by: 480) {
            #expect(abs((middle[i..<(i + 480)].map(abs).max() ?? 0) - 1) < 0.05)
        }
        #expect(VoiceTempo.change([0.5, 0.5], speed: speed, rate: rate) == [0.5, 0.5])
        #expect(VoiceTempo.change([], speed: speed, rate: rate).isEmpty)
    }

    // MARK: Following on screen

    /// Reads `text` and tells, sentence by sentence, which words of `shown` are found.
    private func followed(_ text: String, in shown: String) -> [[String?]] {
        var reader = SpeechReader(text), end = 0, result: [[String?]] = []
        let source = shown as NSString
        while reader.next() != nil {
            let ranges = SpokenWord.ranges(of: reader.words, in: source, near: end)
            end = ranges.compactMap { $0.map(NSMaxRange) }.max() ?? end
            result.append(ranges.map { $0.map(source.substring(with:)) })
        }
        return result
    }

    @Test func wordsAreFoundInTheText() {
        let text = "این یک جملهٔ آزمایشی است، با عدد 1405 و واژهٔ English.\nعلي کتاب را خواند و خوابید."
        #expect(followed(text, in: text) == [
            ["این", "یک", "جملهٔ", "آزمایشی", "است", "با", "عدد", "1405", "و", "واژهٔ", "English"],
            ["علي", "کتاب", "را", "خواند", "و", "خوابید"],
        ])
    }

    @Test func wordsAreFoundInMarkdownSource() {
        let shown = "# گزارش\n\nبرنامهٔ **EditIt** با [یک لینک](https://example.com/a/b) در آن است.\n"
        let found = followed("گزارش\nبرنامهٔ EditIt با یک لینک در آن است.\n", in: shown).flatMap { $0 }
        #expect(found == ["گزارش", "برنامهٔ", "EditIt", "با", "یک", "لینک", "در", "آن", "است"])
    }

    /// The second of two equal paragraphs is the one after the first.
    @Test func repeatedTextIsFollowedInOrder() {
        let line = "هوا امروز خیلی خوب است.\n", words = SpokenWord.words(in: line), text = (line + line) as NSString
        #expect(SpokenWord.ranges(of: words, in: text, near: 0).first??.location == 0)
        #expect(SpokenWord.ranges(of: words, in: text, near: line.utf16.count - 1).first??.location == line.utf16.count)
        #expect(SpokenWord.ranges(of: words, in: "چیز دیگری اینجا نوشته شده", near: 0).allSatisfy { $0 == nil })
        #expect(SpokenWord.ranges(of: words, in: "", near: 0).allSatisfy { $0 == nil })
    }

    /// Two tones with a pause between them: the word after the comma starts with the second.
    @Test func wordTimesFollowThePauses() {
        let tone = (0..<24_000).map { Float(sin(Double($0) / 10)) * 0.3 }
        let sound = tone + [Float](repeating: 0, count: 12_000) + tone + tone
        let starts = SpokenWord.starts(of: SpokenWord.words(in: "سلام خوبی، امروز هوا خوبست"), in: sound, rate: 24_000)
        #expect(starts[0] == 0 && starts == starts.sorted())
        #expect(abs(starts[2] - 36_000) <= 480)
        #expect(SpokenWord.starts(of: SpokenWord.words(in: "سلام"), in: [], rate: 24_000) == [0])
    }

    @Test func linksAreFoundWithoutTheirAddress() {
        let text = "این جملهٔ اول است.\nراهنمای GoDaddy: https://www.godaddy.com/help/a-1\n"
        #expect(followed(text, in: text).last?.prefix(3) == ["راهنمای", "GoDaddy", "godaddy"])
    }
}

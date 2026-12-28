import Foundation

/// A stretch of a sentence as the speech engine takes it (`Speech/editit-speak`).
public enum SpeechPiece: Equatable, Sendable, Encodable {
    /// Persian text, read as written.
    case fa(String)
    /// One English word inside a Persian sentence.
    case en(String)
    /// An English word given by its sounds, for names the engine's dictionary lacks.
    case ipa(String)
    /// A whole sentence in English.
    case english(String)

    enum CodingKeys: String, CodingKey { case fa, en, ipa, english }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .fa(let text): try c.encode(text, forKey: .fa)
        case .en(let text): try c.encode(text, forKey: .en)
        case .ipa(let text): try c.encode(text, forKey: .ipa)
        case .english(let text): try c.encode(text, forKey: .english)
        }
    }
}

/// Hands out a text sentence by sentence, ready for the speech engine. Works through the text as
/// it goes, so a long document costs nothing up front.
///
/// Each Persian sentence stays whole, with its English words marked: cutting it at them made the
/// voice change its tone at every one.
public struct SpeechReader {
    /// Longer sentences are split at a comma or space: the engine speaks up to 24 seconds at once.
    static let longest = 220
    static let shortest = 16

    private let text: NSString
    private var position = 0
    private var waiting: [Sentence] = []
    /// The words of the sentence handed out last, to follow it on screen.
    public private(set) var words: [SpokenWord] = []
    /// Whether numbers standing alone are read in Persian.
    private let persian: Bool

    struct Sentence {
        var pieces: [SpeechPiece]
        var words: [SpokenWord]
    }

    public init(_ text: String) {
        self.text = text as NSString
        persian = Self.arabicScript.found(in: String(text.prefix(4000)))
    }

    /// How much of the text was handed out, 0 to 1. Lets the player guess how long the rest will take.
    public var progress: Double {
        guard text.length > 0 else { return 1 }
        let left = waiting.reduce(0) { $0 + Self.length(of: $1.pieces) }
        return Double(max(position - left, 0)) / Double(text.length)
    }

    /// The next sentence. Very short ones (table cells, list items, headings) are said together:
    /// the voice needs a few words to be sure of itself.
    public mutating func next() -> [SpeechPiece]? {
        guard var sentence = nextSentence() else { return nil }
        while Self.length(of: sentence.pieces) < Self.shortest, let following = nextSentence() {
            guard Self.isPersian(sentence.pieces), Self.isPersian(following.pieces),
                  Self.length(of: sentence.pieces) + Self.length(of: following.pieces) < Self.longest else {
                waiting.insert(following, at: 0)
                break
            }
            sentence.pieces = Self.join(sentence.pieces, following.pieces)
            sentence.words += following.words
        }
        words = sentence.words
        return sentence.pieces
    }

    private static func isPersian(_ sentence: [SpeechPiece]) -> Bool {
        if case .english? = sentence.first { false } else { true }
    }

    private static func length(of sentence: [SpeechPiece]) -> Int {
        sentence.reduce(0) { total, piece in
            switch piece { case .fa(let text), .en(let text), .ipa(let text), .english(let text): total + text.count }
        }
    }

    private static func join(_ first: [SpeechPiece], _ second: [SpeechPiece]) -> [SpeechPiece] {
        guard case .fa(let end)? = first.last else { return first + second }
        guard case .fa(let start)? = second.first else { return first.dropLast() + [.fa(end + " ")] + second }
        return first.dropLast() + [.fa(end + " " + start)] + second.dropFirst()
    }

    private mutating func nextSentence() -> Sentence? {
        while waiting.isEmpty {
            guard position < text.length else { return nil }
            var range = text.lineRange(for: NSRange(location: position, length: 0))
            range = NSRange(location: position, length: NSMaxRange(range) - position)
            if range.length > 4000 {
                // One enormous line: take it in steps that end at a space.
                let step = NSRange(location: position, length: 4000)
                let space = text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: step)
                let end = space.location == NSNotFound ? NSMaxRange(step) : NSMaxRange(space)
                range = text.rangeOfComposedCharacterSequences(for: NSRange(location: position, length: end - position))
            }
            position = NSMaxRange(range)
            waiting = Self.sentences(in: text.substring(with: range), persian: persian)
        }
        return waiting.removeFirst()
    }

    static func sentences(in line: String, persian: Bool) -> [Sentence] {
        split(clean(line)).flatMap { sentence -> [Sentence] in
            let words = SpokenWord.words(in: sentence)
            if arabicScript.found(in: sentence) || (persian && !latin.found(in: sentence)) {
                let spoken = tidy(SpeechNumbers.spellOut(separateDigits(sentence)))
                // Without an end mark the voice is less sure where to stop.
                let ended = spoken.last.map { ".؟!…".contains($0) || "»\")".contains($0) } ?? true ? spoken : spoken + "."
                return share(words, among: chunks(ended, limit: longest)).map { Sentence(pieces: pieces($0), words: $1) }.filter { !$0.pieces.isEmpty }
            }
            guard speakable.found(in: sentence) else { return [] }
            return share(words, among: chunks(sentence, limit: 180).filter(speakable.found)).map { Sentence(pieces: [.english($0)], words: $1) }
        }
    }

    /// The words of a long sentence, given to its parts by their length.
    private static func share(_ words: [SpokenWord], among parts: [String]) -> [(String, [SpokenWord])] {
        guard parts.count > 1 else { return parts.map { ($0, words) } }
        let total = Double(parts.reduce(0) { $0 + $1.count }), weight = words.reduce(0) { $0 + $1.weight }
        var rest = words[...], said = 0.0, length = 0.0
        return parts.enumerated().map { i, part in
            length += Double(part.count)
            var own: [SpokenWord] = []
            while let word = rest.first, i == parts.count - 1 || said + word.weight / 2 < length / total * weight {
                own.append(word)
                said += word.weight
                rest = rest.dropFirst()
            }
            return (part, own)
        }
    }

    // MARK: Cleaning up

    /// List marks, emoji and the like go; links are read as their site's name.
    private static func clean(_ line: String) -> String {
        var s = line.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "ي", with: "ی").replacingOccurrences(of: "ك", with: "ک")
        s = link.replace(s) { m in m[1]!.replacingOccurrences(of: ".", with: " dot ") + (m[2] ?? "") }
        s = email.replace(s) { m in "\(m[1]!) at \(m[2]!.replacingOccurrences(of: ".", with: " dot "))" }
        s = listNumber.replace(s) { m in "\(m[1]!), " }
        s = listMark.replace(s) { _ in "" }
        s = unspoken.replace(s) { _ in " " }
        return space.replace(s) { _ in " " }.trimmingCharacters(in: .whitespaces)
    }

    /// Signs that mean something to `SpeechNumbers` but not to the voice.
    private static func tidy(_ sentence: String) -> String {
        var s = sentence.replacingOccurrences(of: "&", with: " و ").replacingOccurrences(of: "?", with: "؟")
            .replacingOccurrences(of: ",", with: "،").replacingOccurrences(of: ";", with: "؛")
        // ".com" and "example.com": a bare dot before an English word made the voice repeat itself.
        s = dotBeforeWord.replace(s) { _ in " dot " }
        s = signs.replace(s) { _ in " " }
        return space.replace(s) { _ in " " }.trimmingCharacters(in: .whitespaces)
    }

    /// "GPT-4" and "M1" as a word and a number.
    private static func separateDigits(_ sentence: String) -> String {
        digitAfterWord.replace(sentence) { _ in " " }
    }

    private static func split(_ line: String) -> [String] {
        let source = line as NSString
        var result: [String] = [], start = 0
        for gap in sentenceEnd.ranges(in: line) {
            let sentence = source.substring(with: NSRange(location: start, length: gap.location - start))
            // Very short ones ("Dr.") stay with what follows: alone they come out as noise.
            guard letters.ranges(in: sentence).count > 3 else { continue }
            result.append(sentence)
            start = NSMaxRange(gap)
        }
        let rest = source.substring(from: start)
        if letters.ranges(in: rest).count > 0 { result.append(rest) }
        return result
    }

    static func chunks(_ sentence: String, limit: Int) -> [String] {
        var rest = Substring(sentence), result: [String] = []
        while rest.count > limit {
            let head = rest.prefix(limit)
            let late = head.dropFirst(limit / 3)
            let cut = late.lastIndex { "،؛,;:".contains($0) }.map { rest.index(after: $0) }
                ?? late.lastIndex(of: " ") ?? head.endIndex
            result.append(String(rest[..<cut]))
            rest = rest[cut...].drop { $0 == " " }
        }
        if !rest.isEmpty { result.append(String(rest)) }
        return result
    }

    // MARK: English words

    static func pieces(_ sentence: String) -> [SpeechPiece] {
        let source = sentence as NSString
        var result: [SpeechPiece] = [], end = 0
        func persian(upTo location: Int) {
            let text = source.substring(with: NSRange(location: end, length: location - end))
            if !text.allSatisfy(\.isWhitespace) { result.append(.fa(text)) }
        }
        for run in latinRun.ranges(in: sentence) {
            persian(upTo: run.location)
            result += english(source.substring(with: run))
            end = NSMaxRange(run)
        }
        persian(upTo: source.length)
        return speakable.found(in: sentence) ? result : []
    }

    /// Joined words are split (QuickBooks), short capital ones spelled (CAD).
    private static func english(_ text: String) -> [SpeechPiece] {
        let plain = text.folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "’", with: "'")
        return words.matches(in: plain).flatMap { word -> [SpeechPiece] in
            if let known = known[word.lowercased()] { return known }
            let plural = word.count > 2 && word.hasSuffix("s") && word.dropLast().allSatisfy(\.isUppercase)
            let capitals = plural ? word.dropLast() : word[...]
            guard capitals.allSatisfy(\.isUppercase), capitals.count < 6 else { return [.en(word.lowercased())] }
            var letters = capitals.map { $0 == "A" ? SpeechPiece.ipa("ˈA") : .en(String($0)) }
            if plural { letters[letters.count - 1] = capitals.last == "A" ? .ipa("ˈAz") : .en("\(capitals.last!)'s") }
            return letters
        }
    }

    private static let known: [String: [SpeechPiece]] = [
        "cloudflare": [.en("cloud"), .en("flare")],
        "helcim": [.ipa("hˈɛlsɪm")],
        "interac": [.ipa("ˈɪntəɹˌæk")],
        "readme": [.en("read"), .en("me")],
        "todo": [.en("to"), .en("do")],
        "json": [.en("jason")],
        "nasa": [.en("nasa")],
        "ram": [.en("ram")],
    ]

    private static let arabicScript = Pattern(#"[\p{Arabic}&&\p{L}]"#)
    private static let latin = Pattern(#"\p{Latin}"#)
    private static let speakable = Pattern(#"[\p{L}\p{Nd}]"#)
    private static let letters = Pattern(#"[\p{L}\p{Nd}]"#)
    private static let latinRun = Pattern(#"\p{Latin}+(?:[ \-'’]\p{Latin}+)*"#)
    private static let words = Pattern(#"[A-Z]{2,}s(?![a-z])|[A-Z]{2,}(?![a-z])|[A-Z]?[a-z]+(?:'[a-z]+)?|[A-Z]"#)
    private static let link = Pattern(#"(?:https?://|(?<![\w.])www\.)(?:www\.)?([\w\-.]*\w)(?::\d+)?(?:/[^\s<>()«»"]*?)?([.,،؛!؟?]?)(?=[\s<>()«»"]|$)"#)
    private static let email = Pattern(#"(?<![\w.+\-])([\w.+\-]++)@([\w\-]+(?:\.[\w\-]+)+)"#)
    private static let listNumber = Pattern(#"^\s*(\d{1,3})[.)]\s+"#)
    private static let listMark = Pattern(#"^\s*(?:[-*+–—•◦▪‣·#>]+\s+)+"#)
    private static let unspoken = Pattern(#"[\p{So}\p{Sk}\p{Co}\p{Cn}\x{FE0F}\x{200D}\x{FFFC}\p{Cc}\x{200E}\x{200F}\x{061C}\x{202A}-\x{202E}\x{2066}-\x{2069}*_`|~#\\{}\[\]<>^=•◦▪‣]"#)
    private static let signs = Pattern(#"[/+@$€£%"“”]|(?<=\s)[-–—](?=\s)"#)
    private static let dotBeforeWord = Pattern(#"(?<![.\p{Arabic}])(?<!\b\p{Latin})\.(?=\p{Latin}{2})"#)
    private static let digitAfterWord = Pattern(#"(?<=\p{Latin})-?(?=\d)"#)
    private static let sentenceEnd = Pattern(#"(?<=[.؟!?…]|[.؟!?…][»"”)])\s+"#)
    private static let space = Pattern(#"[\s\x{00A0}]+"#)
}

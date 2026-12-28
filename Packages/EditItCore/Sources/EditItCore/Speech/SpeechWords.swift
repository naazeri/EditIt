import Foundation

/// A word of a sentence that is read aloud: what to look for on screen, and how long it takes to say.
public struct SpokenWord: Equatable, Sendable {
    /// The word as it's compared: lower case, with one kind of ی and ک.
    public let key: String
    /// How long it takes to say, against the other words; about its number of letters.
    public let weight: Double
    /// Whether a comma, full stop or the like follows, where the voice may pause.
    public let pauses: Bool

    static let pattern = Pattern(#"[\p{L}\p{M}\p{Nd}\x{200C}]*[\p{L}\p{Nd}][\p{L}\p{M}\p{Nd}\x{200C}]*"#)
    private static let mark = CharacterSet(charactersIn: ".،؛,;:؟!?…–—()«»\n")

    static func words(in text: String) -> [SpokenWord] {
        let source = text as NSString, ranges = pattern.ranges(in: text)
        return ranges.enumerated().map { i, range in
            let end = i + 1 < ranges.count ? ranges[i + 1].location : source.length
            let after = source.substring(with: NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range)))
            let word = source.substring(with: range)
            return SpokenWord(key: key(word), weight: weight(of: word), pauses: after.rangeOfCharacter(from: mark) != nil)
        }
    }

    static func key(_ word: String) -> String {
        word.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "ي", with: "ی").replacingOccurrences(of: "ك", with: "ک")
    }

    private static func weight(of word: String) -> Double {
        if word.contains(where: \.isNumber) {
            return SpeechNumbers.spellOut(word).split(separator: " ").reduce(0) { $0 + Double($1.count) + 1 }
        }
        // Capitals are spelled letter by letter.
        if word.count < 6, word.allSatisfy({ $0.isUppercase }) { return Double(word.count) * 3 }
        return Double(word.unicodeScalars.count { $0.properties.isAlphabetic && !$0.properties.isDiacritic }) + 1
    }

    // MARK: On screen

    /// Where the words of a sentence stand in the text on screen, looking around `location` first.
    ///
    /// What's read is not always what's shown: a Markdown file has marks and link addresses, a
    /// right-to-left table its cells the other way around, and the text may be edited meanwhile.
    /// So the words are looked up instead of counted. Nil for one that isn't there.
    public static func ranges(of words: [SpokenWord], in text: NSString, near location: Int) -> [NSRange?] {
        guard !words.isEmpty else { return [] }
        for reach in [6_000, 60_000] {
            let start = min(max(location - reach / 6, 0), text.length), end = min(max(location, 0) + reach, text.length)
            guard end > start else { break }
            let shown = pattern.ranges(in: text.substring(with: NSRange(location: start, length: end - start)))
                .map { NSRange(location: $0.location + start, length: $0.length) }
            let keys = shown.map { key(text.substring(with: $0)) }
            let near = shown.firstIndex { NSMaxRange($0) > location } ?? shown.count
            guard let (word, place) = firstMatch(of: words, in: keys, near: near) else {
                if start == 0, end == text.length { break }
                continue
            }
            var result = [NSRange?](repeating: nil, count: words.count), next = place
            for i in word..<words.count {
                let wanted = words[i].key
                func fits(_ p: Int) -> Bool {
                    guard keys.indices.contains(p), keys[p] == wanted else { return false }
                    // A short word further away may be any other one, unless the next one fits too.
                    return p == next || wanted.count > 3
                        || (i + 1 < words.count && p + 1 < keys.count && keys[p + 1] == words[i + 1].key)
                }
                guard let found = (next...next + 12).first(where: fits) ?? (1...30).lazy.map({ next - $0 }).first(where: fits) else { continue }
                result[i] = shown[found]
                next = found + 1
            }
            return result
        }
        return [NSRange?](repeating: nil, count: words.count)
    }

    /// The nearest place where three words in a row are the sentence's, or else two of them close by:
    /// a link's address is read without its "https" and "www".
    private static func firstMatch(of words: [SpokenWord], in keys: [String], near: Int) -> (word: Int, place: Int)? {
        for (count, farthest) in [(3, keys.count), (2, 60), (1, 40)] {
            guard words.count >= count, count > 1 || words.count == 1 else { continue }
            for first in 0...min(words.count - count, 7) {
                func fits(_ p: Int) -> Bool {
                    p >= 0 && p + count <= keys.count && (0..<count).allSatisfy { keys[p + $0] == words[first + $0].key }
                }
                for distance in 0...farthest {
                    if fits(near + distance) { return (first, near + distance) }
                    if distance > 0, fits(near - distance) { return (first, near - distance) }
                }
            }
        }
        return nil
    }

    // MARK: In the sound

    /// The sample at which each word starts, as near as the sound tells.
    ///
    /// The voice gives no times. Words share the time in which there is sound by their length, and
    /// the pauses in the sound are matched with the sentence's commas, so errors don't add up.
    public static func starts(of words: [SpokenWord], in sound: [Float], rate: Double) -> [Int] {
        let step = Int(rate / 100), frames = sound.count / step
        guard !words.isEmpty, frames > 0 else { return words.map { _ in 0 } }
        let loud = (0..<frames).map { f in
            var sum: Float = 0
            for i in f * step..<(f + 1) * step { sum += sound[i] * sound[i] }
            return sum > 0.0001 * Float(step)
        }
        // The frames with sound in them, and the pauses between: at which of those, and how long.
        var voiced: [Int] = [], pauses: [(at: Int, length: Int)] = [], quiet = 0
        for f in 0..<frames {
            guard loud[f] else { quiet += 1; continue }
            if quiet >= 12, !voiced.isEmpty { pauses.append((voiced.count, quiet)) }
            // Shorter ones are part of a word.
            else if !voiced.isEmpty { voiced += (f - quiet)..<f }
            voiced.append(f)
            quiet = 0
        }
        guard !voiced.isEmpty else { return words.map { _ in 0 } }

        var before = [0.0]
        for word in words { before.append(before.last! + word.weight) }
        let total = before.last!, length = Double(voiced.count)
        // Pairs of (weight said, frames with sound), the longest pause first.
        var fixed: [(weight: Double, frame: Double)] = [(0, 0), (total, length)]
        let commas = words.indices.dropLast().filter { words[$0].pauses }.map { before[$0 + 1] }
        for pause in pauses.sorted(by: { $0.length > $1.length }) {
            let at = Double(pause.at), right = fixed.firstIndex { $0.frame > at } ?? fixed.count - 1
            let a = fixed[right - 1], b = fixed[right]
            let guess = a.weight + (at - a.frame) / max(b.frame - a.frame, 1) * (b.weight - a.weight)
            guard let comma = commas.filter({ $0 > a.weight && $0 < b.weight }).min(by: { abs($0 - guess) < abs($1 - guess) }),
                  abs(comma - guess) / total * length < max(60, length * 0.12) else { continue }
            fixed.insert((comma, at), at: right)
        }
        return words.indices.map { i in
            let right = max(fixed.firstIndex { $0.weight > before[i] } ?? fixed.count - 1, 1)
            let a = fixed[right - 1], b = fixed[right]
            let frame = a.frame + (before[i] - a.weight) / max(b.weight - a.weight, 0.001) * (b.frame - a.frame)
            return voiced[min(max(Int(frame), 0), voiced.count - 1)] * step
        }
    }
}

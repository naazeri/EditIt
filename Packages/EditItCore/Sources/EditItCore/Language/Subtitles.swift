import Foundation

/// SubRip (.srt) and WebVTT (.vtt) subtitles: which lines are only about timing, and the text without them.
public enum Subtitles {
    public struct Cue: Equatable, Sendable {
        /// When it appears: "00:05", or "1:08:39" after the first hour.
        public var time: String
        public var lines: [String]
    }

    // MARK: Lines

    /// `00:00:05,800 --> 00:00:07,000`. Half of one counts too, for text selected from its middle.
    static func isTiming(_ line: some StringProtocol) -> Bool {
        guard let arrow = line.range(of: "-->") else { return false }
        return line[..<arrow.lowerBound].allSatisfy { isTimeCharacter($0) }
            && line[arrow.upperBound...].first { $0 != " " && $0 != "\t" }.map(isTimeCharacter) ?? true
    }

    private static func isTimeCharacter(_ c: Character) -> Bool { c.isASCII && (c.isNumber || ":,. \t\r".contains(c)) }

    private static func isBlank(_ line: some StringProtocol) -> Bool { line.allSatisfy(\.isWhitespace) }

    /// The number (or WebVTT name) of a cue: the line right above its times.
    private static func isLabel(_ line: some StringProtocol, previous: (some StringProtocol)?, next: (some StringProtocol)?) -> Bool {
        guard let next, isTiming(next), !isBlank(line), !isTiming(line) else { return false }
        return line.allSatisfy { $0.isNumber || $0.isWhitespace || $0 == "\u{FEFF}" } || previous.map { isBlank($0) } ?? true
    }

    private static func isHeader(_ text: some StringProtocol) -> Bool { text.hasPrefix("WEBVTT") || text.hasPrefix("\u{FEFF}WEBVTT") }

    /// The numbers and times in a range of whole lines, to be shown dimmed.
    public static func markup(in text: NSString, range: NSRange) -> [NSRange] {
        func line(at location: Int) -> (range: NSRange, content: String)? {
            guard location >= 0, location < text.length else { return nil }
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            return (range, text.substring(with: range))
        }
        var found: [NSRange] = []
        var previous = range.location == 0 ? nil : line(at: range.location - 1)
        var current = line(at: range.location)
        while let (place, content) = current, place.location < NSMaxRange(range) {
            let next = line(at: NSMaxRange(place))
            if isTiming(content) || isLabel(content, previous: previous?.content, next: next?.content)
                || (place.location == 0 && isHeader(content)) {
                found.append(place)
            }
            previous = current
            current = next
        }
        return found
    }

    // MARK: Text

    /// The subtitles in order, without numbers, end times and formatting.
    public static func cues(in text: String) -> [Cue] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let endsAtBlank = isHeader(text)
        var cues: [Cue] = [], ended = false
        for (i, line) in lines.enumerated() {
            if isTiming(line) {
                cues.append(Cue(time: startTime(of: line), lines: []))
                ended = false
            } else if isBlank(line) {
                // After a blank line WebVTT may have notes; a SubRip text may just hold an empty line.
                ended = endsAtBlank
            } else if !cues.isEmpty, !ended, !isLabel(line, previous: i > 0 ? lines[i - 1] : nil, next: i + 1 < lines.count ? lines[i + 1] : nil) {
                let shown = plain(line)
                if !shown.isEmpty { cues[cues.count - 1].lines.append(shown) }
            }
        }
        return cues.filter { !$0.lines.isEmpty }
    }

    /// The text to read aloud, from a whole file or a piece of one.
    public static func spoken(_ text: String) -> String {
        if isHeader(text) { return flowing(cues(in: text).flatMap(\.lines)) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return flowing(lines.indices.compactMap { i in
            if isTiming(lines[i]) || isBlank(lines[i]) { return nil }
            if isLabel(lines[i], previous: i > 0 ? lines[i - 1] : nil, next: i + 1 < lines.count ? lines[i + 1] : nil) { return nil }
            return plain(lines[i])
        })
    }

    /// Sentences go on from one subtitle to the next, so only the end of one ends a line.
    public static func flowing(_ lines: [String]) -> String {
        var result = "", length = 0
        for line in lines where !isBlank(line) {
            if let last = result.last {
                // Without any punctuation a pause still has to come at some point.
                let ends = ".!?؟…:؛".contains(last) || length > 300
                result.append(ends ? "\n" : " ")
                if ends { length = 0 }
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            result += trimmed
            length += trimmed.count + 1
        }
        return result
    }

    private static func startTime(of line: some StringProtocol) -> String {
        let start = line[..<(line.range(of: "-->")?.lowerBound ?? line.endIndex)].trimmingCharacters(in: .whitespaces)
        let parts = start.split(separator: ":").map { Int($0.prefix { $0.isNumber }) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return start }
        let numbers = parts.map { $0! }
        let short = numbers.suffix(2).map { $0 < 10 ? "0\($0)" : "\($0)" }.joined(separator: ":")
        return numbers.count == 3 && numbers[0] > 0 ? "\(numbers[0]):\(short)" : short
    }

    /// `<i>`, `<font …>`, `<v Name>`, `<00:01.000>` and `{\an8}`.
    private static let tags = try! NSRegularExpression(pattern: #"</?[A-Za-z][^<>]*>|<[0-9:.]+>|\{\\[^{}]*\}"#)

    private static func plain(_ line: some StringProtocol) -> String {
        var text = String(line)
        if text.contains("<") || text.contains("{\\") {
            text = tags.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
        }
        if text.contains("&") {
            for (name, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&lrm;", "\u{200E}"), ("&rlm;", "\u{200F}"), ("&amp;", "&")] {
                text = text.replacingOccurrences(of: name, with: character)
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}

import Foundation

/// Fits recognized words into the text around the caret.
public enum DictationText {
    /// Languages the dictation model hears, one at a time.
    public enum Language: String, Codable, CaseIterable, Sendable {
        case persian = "fa", english = "en"

        public var title: String { self == .persian ? "فارسی" : "English" }
    }

    /// `words` with a space before or after where the text next to them needs one.
    public static func fitted(_ words: String, after before: Character?, before after: Character?) -> String {
        var text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first, let last = text.last else { return "" }
        if let before, !before.isWhitespace, !"([{«“\"'/\u{200C}".contains(before), !".,;:!?،؛؟…)]}»".contains(first) { text = " " + text }
        if let after, after.isLetter || after.isNumber, !last.isWhitespace { text += " " }
        return text
    }
}

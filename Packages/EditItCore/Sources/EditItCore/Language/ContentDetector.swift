import Foundation

/// Guesses from the text itself: whether it reads right to left, and what format it is.
/// Only the start of the text is looked at, so the cost doesn't grow with the file.
public enum ContentDetector {
    /// UTF-16 units read from the start of the text.
    public static let sampleLength = 4000

    public static func sample(of text: String) -> String {
        let string = text as NSString
        guard string.length > sampleLength else { return text }
        return string.substring(to: string.rangeOfComposedCharacterSequence(at: sampleLength).location)
    }

    // MARK: Direction

    /// True when the first word is Persian (or another right-to-left script) or most words are.
    /// Nil when there are no words to judge by.
    public static func isRightToLeft(_ text: String) -> Bool? {
        var rightToLeft = 0, leftToRight = 0
        var inWord = false
        for unit in sample(of: text).utf16 {
            if unit == 0x20 || (unit >= 0x09 && unit <= 0x0D) || unit == 0xA0 { inWord = false; continue }
            // A word counts by its first letter; digits and punctuation don't decide.
            guard !inWord, let direction = letterIsRightToLeft(unit) else { continue }
            inWord = true
            if direction {
                if rightToLeft + leftToRight == 0 { return true }
                rightToLeft += 1
            } else {
                leftToRight += 1
            }
        }
        return rightToLeft + leftToRight == 0 ? nil : rightToLeft > leftToRight
    }

    private static func letterIsRightToLeft(_ unit: UInt16) -> Bool? {
        switch unit {
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x370...0x58F: false
        case 0x60C, 0x61B...0x61F, 0x660...0x66D, 0x6D4, 0x6F0...0x6F9: nil
        case 0x5D0...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC: true
        case 0x900...0x1FFF, 0x2C00...0x2DFF, 0x3040...0xD7FF: false
        default: nil
        }
    }

    // MARK: Format

    /// The format of a text with no file name to go by; nil when nothing stands out.
    public static func language(of text: String) -> Language? {
        let isWhole = text.utf16.count <= sampleLength
        let sample = Self.sample(of: text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.utf16.count >= 5 else { return nil }
        if let match = LanguageRegistry.fromShebang(sample.prefix { !$0.isNewline }) { return match }
        if let id = byOpening(sample, text: isWhole ? sample : text) { return LanguageRegistry.language(id: id) }

        // Code inside ``` fences says nothing about the document around it.
        let (body, fences) = withoutFences(sample)
        let range = NSRange(location: 0, length: (body as NSString).length)
        var best: (id: String, score: Int)?
        for rule in codeRules {
            let score = rule.regex.numberOfMatches(in: body, range: range)
            if score >= 2, score > best?.score ?? 0 { best = (rule.id, score) }
        }
        let markdown = markdownScore(body, range: range) + fences * 3
        if markdown >= 2, markdown > best?.score ?? 0 { best = ("markdown", markdown) }
        if best == nil || best?.id == "markdown" && fences == 0, looksLikeYAML(body) { best = ("yaml", 2) }
        return best.flatMap { LanguageRegistry.language(id: $0.id) }
    }

    /// Formats that give themselves away in their first characters.
    private static func byOpening(_ sample: String, text: String) -> String? {
        let start = sample.prefix(200).lowercased()
        if start.hasPrefix("<!doctype html") || start.hasPrefix("<html") { return "html" }
        if start.hasPrefix("<?php") { return "php" }
        if start.hasPrefix("<?xml") || start.hasPrefix("<svg") || start.hasPrefix("<!doctype plist") { return "xml" }
        if start.hasPrefix("diff --git ") || start.hasPrefix("--- ") && sample.contains("\n+++ ") { return "diff" }
        if start.hasPrefix("{") || start.hasPrefix("[") {
            if text.utf16.count <= 100_000,
               (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil { return "json" }
            if matches(jsonOpening, sample) { return "json" }
        }
        return nil
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    private static func withoutFences(_ text: String) -> (body: String, fences: Int) {
        guard text.contains("```") else { return (text, 0) }
        var lines: [Substring] = []
        var fences = 0
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.drop(while: { $0 == " " }).hasPrefix("```") {
                inside.toggle()
                if inside { fences += 1 }
            } else if !inside {
                lines.append(line)
            }
        }
        return (lines.joined(separator: "\n"), fences)
    }

    /// A heading set off by a blank line is enough; lists and quotes only support other signs,
    /// since plain notes have them too.
    private static func markdownScore(_ text: String, range: NSRange) -> Int {
        let strong = markdownStrong.numberOfMatches(in: text, range: range)
        let medium = markdownMedium.numberOfMatches(in: text, range: range)
        let weak = markdownWeak.numberOfMatches(in: text, range: range)
        return strong * 2 + medium + (weak >= 2 ? 1 : 0)
    }

    /// Every line is a key, a list item, a comment or indented, and something is nested.
    private static func looksLikeYAML(_ text: String) -> Bool {
        var keys = 0, nested = 0
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") || line.hasPrefix("---") || line.allSatisfy(\.isWhitespace) { continue }
            if line.hasPrefix("  ") || line.hasPrefix("- ") { nested += 1; continue }
            guard matches(yamlKey, String(line)) else { return false }
            keys += 1
        }
        return keys >= 2 && nested >= 1
    }

    // Compiled on first use, so launching the app doesn't pay for them.
    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options.union(.anchorsMatchLines))
    }

    private static let jsonOpening = regex(#"\A(?:\[\s*)?\{\s*"[^"\n]*"\s*:"#)
    private static let yamlKey = regex(#"^[A-Za-z_][\w.-]*:(?: |$)"#)
    private static let markdownStrong = regex(
        #"^#{1,6} \S.*\n[ \t]*(?:\n|\z)|^#{2,6} \S|^\|?[ \t]*:?-{3,}:?[ \t]*\|[ \t|:-]*$|^[-*] \[[ xX]\] |!?\[[^\]\n]+\]\((?:https?:|\.{0,2}/|#)[^)\n]*\)"#)
    private static let markdownMedium = regex(#"\*\*[^*\s][^*\n]*\*\*|^# \S|^> \S|(?<!`)`[^`\n]+`(?!`)"#)
    private static let markdownWeak = regex(#"^[ \t]*(?:[-*+]|\d+\.) \S"#)

    /// One match per telling line. Two are needed, and on a tie with Markdown the code wins:
    /// `# comment` looks like a heading.
    private static let codeRules: [(id: String, regex: NSRegularExpression)] = [
        ("swift", regex(#"^import (?:Foundation|SwiftUI|AppKit|UIKit|Combine)$|^\s*guard .+ else \{|^\s*(?:(?:public|private|internal|static|override|final|@\w+) )*(?:func \w+.*\{$|(?:struct|extension|protocol|enum) \w+.*\{$)|^\s*(?:let|var) \w+(?:: [\w\[\]?<>]+)? = .*[^;]$|^\s*if let \w+"#)),
        ("python", regex(#"^\s*(?:async )?def \w+\(.*:\s*$|^\s*class \w+.*:\s*$|^from [\w.]+ import |^import [\w.]+(?: as \w+)?$|^\s*(?:if|elif|for|while|with|try|except|else)\b.*:\s*$|^\s*print\("#)),
        ("typescript", regex(#"^(?:export )?(?:interface|type|enum) \w+.*[{=]|\b\w+\??: (?:string|number|boolean|void|any|unknown)\b|^import type |\bas const\b"#)),
        ("javascript", regex(#"^\s*(?:export )?(?:const|let|var) .+(?:;|[{(\[])$|^\s*(?:export )?(?:default )?(?:async )?function\b.*\{|^import .*['"];?$|\brequire\(['"]|\bconsole\.\w+\(|=> ?[{(]|^\s*(?:module\.)?exports\b|\bdocument\.\w+\("#)),
        ("sql", regex(#"^\s*(?:select\b.+|from \w+|insert into |update \w+ set |delete from |create (?:table|index|view|database|or replace) |alter table |drop table |(?:left |inner |right )?join \w+ |where \w+.*[=<>]|group by |order by )"#, .caseInsensitive)),
        ("go", regex(#"^package \w+$|^func (?:\([^)]*\) )?\w+\(.*\{$|^import (?:\(|")|\w+ := |^type \w+ (?:struct|interface) \{|\bfmt\.\w+\("#)),
        ("rust", regex(#"^\s*(?:pub )?(?:async )?fn \w+.*\{$|^\s*let mut |^(?:pub )?use [\w:]+.*;$|^\s*impl\b.*\{$|^#\[\w+|\bprintln!\(|^(?:pub )?struct \w+.*\{$"#)),
        ("cpp", regex(#"^#include <(?:iostream|vector|string|map|memory|algorithm|cstdio)>|\bstd::|^using namespace |^\s*template ?<|^\s*(?:public|private|protected):$"#)),
        ("c", regex(#"^#include [<"].+\.h[>"]|^#(?:define|ifdef|ifndef|endif)\b|^(?:static )?(?:int|void|char|float|double) \**\w+\(.*\)\s*\{?$|\bprintf\("#)),
        ("java", regex(#"^package [\w.]+;$|^import (?:static )?[\w.*]+;$|\bpublic (?:static |final |abstract )*(?:class|interface|enum|void|int|String)\b|\bSystem\.out\."#)),
        ("css", regex(#"^[ \t]*(?:[.#@:*]?[\w-][^;{}\n]*)\{[ \t]*$[\s\S]{0,40}?^\s*[\w-]+:[^;\n]+;|^\s+(?:color|margin|padding|display|width|height|background|font|border|position)[\w-]*:[^;\n]+;$"#)),
        ("dockerfile", regex(#"^FROM \S+(?: AS \w+)?$|^(?:RUN|COPY|WORKDIR|CMD|ENTRYPOINT|EXPOSE|ENV) \S"#)),
        ("toml", regex(#"^\[\[?[\w.-]+\]\]?$|^[\w-]+ = (?:"|\[|\{|\d|true|false)"#)),
        ("ini", regex(#"^\[[\w .:-]+\]$|^[\w.-]+=\S"#)),
        ("shell", regex(#"^\s*(?:export \w+=|if \[|fi$|done$|esac$|(?:for|while) .*; do$|echo |sudo |set -[a-z]+|cd |source |mkdir |curl |chmod |[A-Z_]+="?\$)"#)),
        ("html", regex(#"^\s*</?(?:head|body|div|span|p|ul|ol|li|a|table|tr|td|script|style|section|h[1-6]|form|input|button|img|nav)\b[^>]*>"#)),
    ]
}

import Foundation

/// One replacement in the buffer plus where the selection goes afterwards (UTF-16 offsets).
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String
    public var selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }

    /// Applies the edit to a string (for tests).
    public func apply(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

/// VS Code-style line commands, as pure functions from text and selection to an edit.
public enum LineOperations {
    /// The whole lines touched by the selection, including the final newline if there is one.
    /// A selection ending at the very start of a line doesn't include that line.
    public static func lineBlock(_ text: NSString, _ selection: NSRange) -> NSRange {
        var sel = selection
        if sel.length > 0, NSMaxRange(sel) <= text.length, NSMaxRange(sel) > 0,
           text.character(at: NSMaxRange(sel) - 1) == 0x0A {
            sel.length -= 1
        }
        return text.lineRange(for: sel)
    }

    private static func lines(_ text: NSString, _ range: NSRange) -> (lines: [String], trailingNewline: Bool) {
        var block = text.substring(with: range)
        let trailing = block.hasSuffix("\n")
        if trailing { block.removeLast() }
        return (block.components(separatedBy: "\n"), trailing)
    }

    // MARK: Move

    public static func moveLines(_ text: NSString, selection: NSRange, up: Bool) -> TextEdit? {
        let block = lineBlock(text, selection)
        if up {
            guard block.location > 0 else { return nil }
            let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let union = NSRange(location: previous.location, length: NSMaxRange(block) - previous.location)
            let (blockLines, blockTrailing) = lines(text, block)
            let (previousLines, _) = lines(text, previous)
            let result = (blockLines + previousLines).joined(separator: "\n") + (blockTrailing ? "\n" : "")
            let shift = previous.length
            return TextEdit(range: union, replacement: result,
                            selection: NSRange(location: selection.location - shift, length: selection.length))
        } else {
            guard NSMaxRange(block) < text.length else { return nil }
            let next = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            let union = NSRange(location: block.location, length: NSMaxRange(next) - block.location)
            let (blockLines, _) = lines(text, block)
            let (nextLines, nextTrailing) = lines(text, next)
            let result = (nextLines + blockLines).joined(separator: "\n") + (nextTrailing ? "\n" : "")
            let shift = (nextLines.joined(separator: "\n") as NSString).length + 1
            return TextEdit(range: union, replacement: result,
                            selection: NSRange(location: selection.location + shift, length: selection.length))
        }
    }

    // MARK: Copy

    public static func duplicateLines(_ text: NSString, selection: NSRange, up: Bool) -> TextEdit {
        let block = lineBlock(text, selection)
        let blockText = text.substring(with: block)
        if blockText.hasSuffix("\n") {
            let insertAt = block.location
            let shift = up ? 0 : (blockText as NSString).length
            return TextEdit(range: NSRange(location: insertAt, length: 0), replacement: blockText,
                            selection: NSRange(location: selection.location + shift, length: selection.length))
        }
        // The last line has no newline: add one between the copies.
        let insert = "\n" + blockText
        let shift = up ? 0 : (insert as NSString).length
        return TextEdit(range: NSRange(location: NSMaxRange(block), length: 0), replacement: insert,
                        selection: NSRange(location: selection.location + shift, length: selection.length))
    }

    // MARK: Delete

    public static func deleteLines(_ text: NSString, selection: NSRange) -> TextEdit {
        let block = lineBlock(text, selection)
        let column = selection.location - text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let blockText = text.substring(with: block)
        if !blockText.hasSuffix("\n"), block.location > 0 {
            // Last line: also remove the newline before it; the caret goes up a line.
            let previous = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let caret = previous.location + min(column, previous.length - 1)
            return TextEdit(range: NSRange(location: block.location - 1, length: block.length + 1), replacement: "",
                            selection: NSRange(location: caret, length: 0))
        }
        let remaining = (text.replacingCharacters(in: block, with: "") as NSString)
        let nextLine = remaining.lineRange(for: NSRange(location: min(block.location, remaining.length), length: 0))
        var lineLength = nextLine.length
        if lineLength > 0, NSMaxRange(nextLine) <= remaining.length, remaining.character(at: NSMaxRange(nextLine) - 1) == 0x0A { lineLength -= 1 }
        let caret = block.location + min(column, lineLength)
        return TextEdit(range: block, replacement: "", selection: NSRange(location: caret, length: 0))
    }

    // MARK: Insert line

    public static func insertLine(_ text: NSString, selection: NSRange, above: Bool) -> TextEdit {
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let lineText = text.substring(with: line)
        let indent = String(lineText.prefix(while: { $0 == " " || $0 == "\t" }))
        if above {
            let insert = indent + "\n"
            return TextEdit(range: NSRange(location: line.location, length: 0), replacement: insert,
                            selection: NSRange(location: line.location + (indent as NSString).length, length: 0))
        }
        let end = lineText.hasSuffix("\n") ? NSMaxRange(line) - 1 : NSMaxRange(line)
        let insert = "\n" + indent
        return TextEdit(range: NSRange(location: end, length: 0), replacement: insert,
                        selection: NSRange(location: end + (insert as NSString).length, length: 0))
    }

    // MARK: Comments

    /// ⌘/: adds or removes a line comment on every selected line; languages without line
    /// comments (HTML, CSS) get a block comment around the lines instead.
    public static func toggleLineComment(_ text: NSString, selection: NSRange, language: Language) -> TextEdit? {
        guard let token = language.lineComment else {
            return toggleBlockComment(text, selection: lineSelection(text, selection), language: language, keepSelection: selection)
        }
        let block = lineBlock(text, selection)
        let (lineList, trailing) = lines(text, block)
        let nonEmpty = lineList.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return nil }
        let allCommented = nonEmpty.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(token) }
        var result: [String] = []
        var firstLineDelta = 0
        if allCommented {
            for (index, line) in lineList.enumerated() {
                guard let range = line.range(of: token), line[..<range.lowerBound].allSatisfy({ $0 == " " || $0 == "\t" }) else {
                    result.append(line)
                    continue
                }
                var end = range.upperBound
                if end < line.endIndex, line[end] == " " { end = line.index(after: end) }
                let removed = (String(line[range.lowerBound..<end]) as NSString).length
                if index == 0 { firstLineDelta = -removed }
                result.append(String(line[..<range.lowerBound]) + String(line[end...]))
            }
        } else {
            let indent = nonEmpty.map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count }.min() ?? 0
            for (index, line) in lineList.enumerated() {
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    result.append(line)
                    continue
                }
                let split = line.index(line.startIndex, offsetBy: indent)
                result.append(String(line[..<split]) + token + " " + String(line[split...]))
                if index == 0 { firstLineDelta = (token as NSString).length + 1 }
            }
        }
        let replacement = result.joined(separator: "\n") + (trailing ? "\n" : "")
        let delta = (replacement as NSString).length - block.length
        let firstLineStart = block.location
        var newSelection: NSRange
        if selection.length == 0 {
            newSelection = NSRange(location: max(selection.location + firstLineDelta, firstLineStart), length: 0)
        } else {
            newSelection = NSRange(location: block.location, length: max(block.length + delta - (trailing ? 1 : 0), 0))
        }
        newSelection.location = min(newSelection.location, text.length + delta)
        return TextEdit(range: block, replacement: replacement, selection: newSelection)
    }

    private static func lineSelection(_ text: NSString, _ selection: NSRange) -> NSRange {
        var block = lineBlock(text, selection)
        if block.length > 0, text.character(at: NSMaxRange(block) - 1) == 0x0A { block.length -= 1 }
        // Skip leading indentation.
        while block.length > 0, [0x20, 0x09].contains(text.character(at: block.location)) {
            block.location += 1
            block.length -= 1
        }
        return block
    }

    /// ⇧⌥A: wraps the selection in a block comment, or removes one around it.
    public static func toggleBlockComment(_ text: NSString, selection: NSRange, language: Language, keepSelection: NSRange? = nil) -> TextEdit? {
        guard let (open, close) = language.blockComment.map({ ($0.open, $0.close) }) else { return nil }
        let target = selection.length > 0 ? selection : lineSelection(text, selection)
        let inner = text.substring(with: target)
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        let openLength = (open as NSString).length
        let closeLength = (close as NSString).length
        if trimmed.hasPrefix(open), trimmed.hasSuffix(close), (trimmed as NSString).length >= openLength + closeLength {
            var body = String(trimmed.dropFirst(open.count).dropLast(close.count))
            if body.hasPrefix(" ") { body.removeFirst() }
            if body.hasSuffix(" ") { body.removeLast() }
            let leading = String(inner.prefix(while: { $0 == " " || $0 == "\t" }))
            let replacement = leading + body
            let base = keepSelection ?? NSRange(location: target.location, length: (replacement as NSString).length)
            return TextEdit(range: target, replacement: replacement,
                            selection: keepSelection.map { NSRange(location: max($0.location - openLength - 1, target.location), length: 0) } ?? base)
        }
        let replacement = open + " " + inner + " " + close
        let selectionAfter = keepSelection.map { NSRange(location: $0.location + openLength + 1, length: 0) }
            ?? NSRange(location: target.location, length: (replacement as NSString).length)
        return TextEdit(range: target, replacement: replacement, selection: selectionAfter)
    }

    // MARK: Case

    public static func transformCase(_ text: NSString, selection: NSRange, upper: Bool) -> TextEdit? {
        guard selection.length > 0 else { return nil }
        let inner = text.substring(with: selection)
        let replacement = upper ? inner.uppercased() : inner.lowercased()
        return TextEdit(range: selection, replacement: replacement,
                        selection: NSRange(location: selection.location, length: (replacement as NSString).length))
    }
}

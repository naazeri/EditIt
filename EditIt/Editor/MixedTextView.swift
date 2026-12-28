import AppKit

/// A text view whose mouse selections are right in text that mixes Persian and English.
/// The editor and the Markdown preview are both one.
@MainActor
class MixedTextView: NSTextView {
    /// The text view leaves points in its inset margins to the clip view behind it, so a press
    /// at the very edge of a line, where a right-to-left line starts, selected nothing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) { return hit }
        return !isHidden && frame.contains(point) ? self : nil
    }

    /// Where a plain click-and-drag started, while the mouse is down.
    private var dragAnchor: Int?
    /// The word or paragraph a double or triple click started on, while the mouse is down.
    private var stepAnchor: (range: NSRange, step: NSSelectionGranularity)?

    /// AppKit selects what lies visually between the press and the mouse, as one range per
    /// direction run. In right-to-left lines with English words those pieces overlap, leave
    /// gaps across wrapped lines, and only the last one shows and gets copied. A plain drag here
    /// selects the text from the character where the press was to the one under the mouse, as
    /// any editor does. Shift-click extends from the selection's far end; column (⌥) and ⌘
    /// selections stay AppKit's.
    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        let index = insertionIndex(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 1 && flags.isEmpty {
            dragAnchor = index
        } else if event.clickCount == 1 && flags == .shift && selectedRanges.count == 1 {
            // Shift extends the selection: its far end stays put.
            let selection = selectedRange()
            dragAnchor = index < selection.location ? NSMaxRange(selection) : selection.location
        } else {
            dragAnchor = nil
        }
        stepAnchor = nil
        if event.clickCount > 1 && flags.isEmpty {
            let step: NSSelectionGranularity = event.clickCount == 2 ? .selectByWord : .selectByParagraph
            stepAnchor = stepRange(at: convert(event.locationInWindow, from: nil), step).map { ($0, step) }
        }
        defer { dragAnchor = nil; stepAnchor = nil }
        super.mouseDown(with: event)
    }

    /// The place between two characters nearest to a point. Past the ends of a right-to-left
    /// line that starts with an invisible direction mark, AppKit mixes up its start and end.
    private func insertionIndex(at point: NSPoint) -> Int {
        if let layout = layoutManager as? EditorLayoutManager, let textContainer, layout.numberOfGlyphs > 0 {
            let origin = textContainerOrigin
            let inside = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
            let glyph = layout.glyphIndex(for: inside, in: textContainer)
            if let edge = layout.rightToLeftEdge(at: inside, near: glyph, in: textContainer) { return edge.index }
        }
        return characterIndexForInsertion(at: point)
    }

    /// The word or paragraph under a point. In right-to-left lines AppKit often takes the one
    /// before it. A double click on a bracket or quote stays AppKit's: it selects up to its pair.
    private func stepRange(at point: NSPoint, _ step: NSSelectionGranularity) -> NSRange? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return nil }
        let text = string as NSString, origin = textContainerOrigin
        // The empty line after the text's last line break.
        if layoutManager.extraLineFragmentRect.height > 0, point.y - origin.y >= layoutManager.extraLineFragmentRect.minY { return nil }
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: textContainer)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        guard index < text.length else { return nil }
        if step == .selectByWord {
            let character = text.substring(with: text.rangeOfComposedCharacterSequence(at: index))
            guard character.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return nil }
        }
        return selectionRange(forProposedRange: NSRange(location: index, length: 0), granularity: step)
    }

    private func draggedRange() -> NSRange? {
        guard dragAnchor != nil || stepAnchor != nil, let event = NSApp.currentEvent, let window else { return nil }
        let location: NSPoint
        switch event.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: location = event.locationInWindow
        case .periodic: location = window.mouseLocationOutsideOfEventStream   // autoscrolling
        default: return nil
        }
        let point = convert(location, from: nil)
        if let stepAnchor {
            return stepRange(at: point, stepAnchor.step).map { NSUnionRange(stepAnchor.range, $0) } ?? stepAnchor.range
        }
        guard let anchor = dragAnchor else { return nil }
        let current = min(insertionIndex(at: point), (string as NSString).length)
        return NSRange(location: min(anchor, current), length: abs(current - anchor))
    }

    /// Double- and triple-click drags keep AppKit's word and line steps, as one stretch of text
    /// from the first piece it selects to the last.
    private func spannedMouseSelection(_ ranges: [NSValue]) -> [NSValue]? {
        guard ranges.count > 1, let event = NSApp.currentEvent,
              [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .periodic].contains(event.type),
              event.modifierFlags.intersection([.option, .command]).isEmpty else { return nil }
        let values = ranges.map(\.rangeValue)
        let start = values.map(\.location).min()!, end = values.map { NSMaxRange($0) }.max()!
        return [NSValue(range: NSRange(location: start, length: end - start))]
    }

    /// Ranges that overlap or touch are one selection; separate ones stay separate.
    static func merged(_ ranges: [NSValue]) -> [NSValue] {
        guard ranges.count > 1 else { return ranges }
        let sorted = ranges.map(\.rangeValue).sorted { $0.location < $1.location }
        var result: [NSRange] = [sorted[0]]
        for range in sorted.dropFirst() {
            if range.location <= NSMaxRange(result[result.count - 1]) {
                result[result.count - 1] = NSUnionRange(result[result.count - 1], range)
            } else {
                result.append(range)
            }
        }
        return result.count == ranges.count ? ranges : result.map { NSValue(range: $0) }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let chosen = draggedRange().map { [NSValue(range: $0)] } ?? spannedMouseSelection(ranges) ?? Self.merged(ranges)
        super.setSelectedRanges(chosen, affinity: affinity, stillSelecting: stillSelecting)
    }
}

/// Mouse hit testing that knows right-to-left lines.
///
/// For a point past either end of a line, AppKit picks the nearest glyph and says the point
/// is past it, as if the line ran left to right. Beyond the right edge of a right-to-left line
/// that gives the character after the rightmost glyph: the end of an English run that starts the
/// line, or the second letter of a Persian one, instead of the line's start. Dragging a
/// selection to either edge then stopped at the wrong place. Here the right edge of a
/// right-to-left line is its start and the left edge its end.
nonisolated class EditorLayoutManager: NSLayoutManager {
    override func glyphIndex(for point: NSPoint, in container: NSTextContainer,
                             fractionOfDistanceThroughGlyph fraction: UnsafeMutablePointer<CGFloat>?) -> Int {
        let glyph = super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: fraction)
        guard let edge = rightToLeftEdge(at: point, near: glyph, in: container) else { return glyph }
        fraction?.pointee = edge.fraction
        return edge.glyph
    }

    func rightToLeftEdge(at point: NSPoint, near glyph: Int, in container: NSTextContainer)
        -> (glyph: Int, fraction: CGFloat, index: Int)? {
        guard glyph < numberOfGlyphs, let storage = textStorage else { return nil }
        var lineGlyphs = NSRange()
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs, withoutAdditionalLayout: true)
        guard point.y >= line.minY, point.y < line.maxY else { return nil }
        var characters = characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
        let text = storage.string as NSString
        if characters.length > 0, text.character(at: NSMaxRange(characters) - 1) == 0x0A { characters.length -= 1 }
        guard characters.length > 0,
              let style = storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle,
              style.baseWritingDirection == .rightToLeft else { return nil }
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        // Not `boundingRect`: it counts the ink a font may draw past its letters, which with
        // Vazirmatn is wider than the margin, so no point was ever past the edge.
        let used = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
        let extent = used.insetBy(dx: min(container.lineFragmentPadding, used.width / 2), dy: 0)
        if point.x >= extent.maxX { return (glyphs.location, 0, characters.location) }
        if point.x <= extent.minX { return (NSMaxRange(glyphs) - 1, 1, NSMaxRange(characters)) }
        return nil
    }
}

extension NSLayoutManager {
    /// Where glyphs that share a line are, in the container: as wide as they are, as high as the line's text.
    ///
    /// AppKit's own answers don't do. `boundingRect` counts far more than the letters with fonts like
    /// Vazirmatn, and `enumerateEnclosingRects` gives an empty box at the line's edge for every word
    /// of some right-to-left lines.
    func extent(ofGlyphs glyphs: NSRange) -> NSRect? {
        guard let storage = textStorage, glyphs.length > 0, NSMaxRange(glyphs) <= numberOfGlyphs else { return nil }
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let used = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        var left = CGFloat.infinity, right = -CGFloat.infinity
        for glyph in glyphs.location..<NSMaxRange(glyphs) where !notShownAttribute(forGlyphAt: glyph) {
            let font = storage.attribute(.font, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) as? NSFont
            let x = line.minX + location(forGlyphAt: glyph).x
            left = min(left, x)
            right = max(right, x + (font?.advancement(forCGGlyph: cgGlyph(at: glyph)).width ?? 0))
        }
        return right > left ? NSRect(x: left, y: used.minY, width: right - left, height: used.height) : nil
    }
}

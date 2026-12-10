import AppKit
import EditItCore

/// Line numbers beside the text. A sibling of the scroll view rather than a ruler, so it can sit
/// on either side: left for left-to-right text, right for right-to-left.
final class LineNumberGutterView: NSView {
    weak var textView: EditorTextView?
    weak var document: Document?
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular) { didSet { needsDisplay = true } }
    var textColor: NSColor = .secondaryLabelColor
    var activeColor: NSColor = .labelColor
    var backgroundColor: NSColor = .textBackgroundColor
    var rightToLeft = false { didSet { needsDisplay = true } }
    /// Reported when the width needed for the line count changes.
    var onWidthChange: (() -> Void)?
    private(set) var requiredWidth: CGFloat = 40
    private var digits = 0

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var clipsToBounds: Bool { get { true } set {} }
    override var acceptsFirstResponder: Bool { false }

    func updateWidth() {
        let lines = document?.lineIndex.lineCount ?? 1
        let count = max(String(lines).count, 2)
        guard count != digits else { return }
        digits = count
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: font]).width
        requiredWidth = ceil(CGFloat(count) * digitWidth + 22)
        onWidthChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        backgroundColor.setFill()
        // Views don't clip to bounds by default (macOS 14+): never fill past our own edges.
        dirtyRect.intersection(bounds).fill()
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
              let document, let scrollView = textView.enclosingScrollView else { return }
        let visible = scrollView.contentView.bounds
        let containerOrigin = textView.textContainerOrigin
        let glyphRange = layoutManager.glyphRange(
            forBoundingRect: visible.offsetBy(dx: -containerOrigin.x, dy: -containerOrigin.y),
            in: container)
        let text = textView.string as NSString
        let index = document.lineIndex
        let selected = textView.selectedRange()
        let activeLine = index.line(containing: selected.location)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let activeAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: activeColor]
        let inset: CGFloat = 8

        func drawNumber(_ line: Int, lineRect: NSRect) {
            let y = convert(NSPoint(x: 0, y: lineRect.minY + containerOrigin.y), from: textView).y
            let label = String(line + 1) as NSString
            let attrs = line == activeLine ? activeAttributes : attributes
            let size = label.size(withAttributes: attrs)
            let baselineY = y + (lineRect.height - size.height) / 2
            let x = rightToLeft ? inset : bounds.width - inset - size.width
            label.draw(at: NSPoint(x: x, y: baselineY), withAttributes: attrs)
        }

        if text.length > 0, glyphRange.length > 0 {
            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            var line = index.line(containing: charRange.location)
            var glyph = glyphRange.location
            let end = NSMaxRange(glyphRange)
            while glyph < end {
                var fragmentRange = NSRange()
                let rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &fragmentRange, withoutAdditionalLayout: true)
                let charIndex = layoutManager.characterIndexForGlyph(at: fragmentRange.location)
                // Only the first fragment of a wrapped line gets a number.
                if charIndex == 0 || text.character(at: charIndex - 1) == 0x0A {
                    line = index.line(containing: charIndex)
                    drawNumber(line, lineRect: rect)
                }
                if fragmentRange.length == 0 { break }
                glyph = NSMaxRange(fragmentRange)
            }
        }
        // The empty last line after a final newline (or an empty document).
        let extra = layoutManager.extraLineFragmentRect
        if extra.height > 0, extra.maxY + containerOrigin.y >= visible.minY, extra.minY + containerOrigin.y <= visible.maxY {
            drawNumber(index.lineCount - 1, lineRect: extra)
        }
    }
}

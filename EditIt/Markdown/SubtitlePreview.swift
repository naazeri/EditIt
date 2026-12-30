import AppKit
import EditItCore

extension NSAttributedString.Key {
    /// Marks the time next to a subtitle, which isn't part of its text.
    static let subtitleTime = NSAttributedString.Key("editit.subtitleTime")
}

extension MarkdownRenderer {
    /// Subtitles as a list to read: when each one starts, and its text beside it.
    func renderSubtitles(_ source: String) -> NSAttributedString {
        let cues = Subtitles.cues(in: source)
        guard !cues.isEmpty else {
            return NSAttributedString(string: source, attributes: [.font: bodyFont, .foregroundColor: style.foreground])
        }
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: (bodyFont.pointSize * 0.82).rounded(), weight: .regular)
        let longest = cues.max { $0.time.count < $1.time.count }!.time
        let indent = ceil((longest as NSString).size(withAttributes: [.font: timeFont]).width + bodyFont.pointSize * 1.3)
        func paragraph(spacing: CGFloat) -> NSParagraphStyle {
            let paragraph = NSMutableParagraphStyle()
            paragraph.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
            paragraph.headIndent = indent
            paragraph.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
            paragraph.lineHeightMultiple = 1.15
            paragraph.paragraphSpacing = spacing
            return paragraph
        }
        let last = paragraph(spacing: bodyFont.pointSize * 0.45), inner = paragraph(spacing: 0)
        let out = NSMutableAttributedString()
        for cue in cues {
            for (i, line) in cue.lines.enumerated() {
                let shape = i == cue.lines.count - 1 ? last : inner
                out.append(NSAttributedString(string: (i == 0 ? cue.time : "") + "\t", attributes: [
                    .font: timeFont, .foregroundColor: style.color(for: .comment), .paragraphStyle: shape, .subtitleTime: true,
                ]))
                out.append(NSAttributedString(string: line + "\n", attributes: [
                    .font: bodyFont, .foregroundColor: style.foreground, .paragraphStyle: shape,
                ]))
            }
        }
        out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        assignArabicScriptFonts(out)
        return out
    }

    /// What's selected in that list, to be read aloud.
    static func spokenSubtitles(_ selected: NSAttributedString) -> String {
        let text = NSMutableString()
        selected.enumerateAttribute(.subtitleTime, in: NSRange(location: 0, length: selected.length)) { time, range, _ in
            if time == nil { text.append((selected.string as NSString).substring(with: range)) }
        }
        return Subtitles.flowing((text as String).components(separatedBy: "\n"))
    }
}

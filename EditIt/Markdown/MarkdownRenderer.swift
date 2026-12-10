import AppKit
import EditItCore

/// Turns Markdown into a styled NSAttributedString for the preview, using the system's own
/// CommonMark/GFM parser (Foundation), so the preview adds nothing to the app's size.
/// Supported: headings, paragraphs, emphasis, strikethrough, inline code, code blocks, block
/// quotes, nested lists, tables, rules, links and local images. No HTML, Mermaid or math.
@MainActor
struct MarkdownRenderer {
    let style: EditorStyle
    let rightToLeft: Bool
    /// The Markdown file's folder, for relative links and images.
    let baseURL: URL?
    /// Widest an image may be drawn.
    var maxImageWidth: CGFloat = 640

    private var base: CGFloat { CGFloat(style.settings.effectiveFontSize) + 1 }
    private var direction: NSWritingDirection { rightToLeft ? .rightToLeft : .natural }

    func render(_ source: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options, baseURL: baseURL) else {
            return NSAttributedString(string: source, attributes: [.font: bodyFont, .foregroundColor: style.foreground])
        }
        let out = NSMutableAttributedString()
        var lastBlock: Int?
        var lastBlockStyle: NSParagraphStyle?
        var lastListItem: Int?
        var tables: [Int: NSTextTable] = [:]
        var quoteBlocks: [Int: NSTextBlock] = [:]
        var codeBlocks: [Int: NSTextBlock] = [:]

        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first
            let blockID = block?.identity ?? -1
            let paragraph: NSParagraphStyle
            if blockID != lastBlock {
                // Close the previous paragraph with its own style.
                if out.length > 0 {
                    out.append(NSAttributedString(string: "\n", attributes: [
                        .font: bodyFont, .paragraphStyle: lastBlockStyle ?? NSParagraphStyle.default,
                    ]))
                }
                paragraph = paragraphStyle(for: components, tables: &tables, quotes: &quoteBlocks, codes: &codeBlocks)
                lastBlock = blockID
                lastBlockStyle = paragraph
                // The first paragraph of a list item starts with its bullet or number.
                if let item = components.first(where: { if case .listItem = $0.kind { true } else { false } }),
                   item.identity != lastListItem {
                    lastListItem = item.identity
                    out.append(NSAttributedString(string: marker(for: components) + "\t", attributes: [
                        .font: bodyFont, .foregroundColor: style.color(for: .punctuation), .paragraphStyle: paragraph,
                    ]))
                }
            } else {
                paragraph = lastBlockStyle ?? NSParagraphStyle.default
            }

            var text = String(parsed[run.range].characters)
            var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph, .foregroundColor: style.foreground]
            switch block?.kind {
            case .header(let level):
                attributes[.font] = NSFont.systemFont(ofSize: headerSize(level), weight: level <= 2 ? .bold : .semibold)
                attributes[.foregroundColor] = style.color(for: .heading)
            case .codeBlock:
                if text.hasSuffix("\n") { text.removeLast() }
                attributes[.font] = monoFont
            case .thematicBreak:
                text = "\u{00A0}"
                attributes[.font] = NSFont.systemFont(ofSize: 4)
            case .tableCell:
                attributes[.font] = components.contains(where: { $0.kind == .tableHeaderRow }) ? boldFont : bodyFont
            default:
                attributes[.font] = components.contains(where: { $0.kind == .blockQuote }) ? italicFont : bodyFont
                if components.contains(where: { $0.kind == .blockQuote }) {
                    attributes[.foregroundColor] = style.color(for: .comment)
                }
            }
            if let inline = run.inlinePresentationIntent {
                applyInline(inline, to: &attributes)
            }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = style.color(for: .link)
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            if let imageURL = run.imageURL, let attachment = imageAttachment(imageURL) {
                let image = NSMutableAttributedString(attachment: attachment)
                image.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: image.length))
                out.append(image)
                continue
            }
            out.append(NSAttributedString(string: text, attributes: attributes))
        }
        if !rightToLeft { Self.applyAutoDirection(out) }
        return out
    }

    /// In a left-to-right document, paragraphs that start in Persian/Arabic/Hebrew still read
    /// right to left (code blocks excepted), like most Markdown viewers.
    private static func applyAutoDirection(_ text: NSMutableAttributedString) {
        let string = text.string as NSString
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            guard let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  style.baseWritingDirection == .natural,
                  firstStrongIsRightToLeft(string.substring(with: range)) else { continue }
            let copy = style.mutableCopy() as! NSMutableParagraphStyle
            copy.baseWritingDirection = .rightToLeft
            text.addAttribute(.paragraphStyle, value: copy, range: range)
        }
    }

    private static func firstStrongIsRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x370...0x58F: return false
            default: continue
            }
        }
        return false
    }

    // MARK: Fonts

    private var bodyFont: NSFont { NSFont.systemFont(ofSize: base) }
    private var boldFont: NSFont { NSFont.systemFont(ofSize: base, weight: .semibold) }
    private var italicFont: NSFont { NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask) }
    private var monoFont: NSFont { EditorStyle.makeFont(name: style.settings.fontName, size: Double(base - 1)) }

    private func headerSize(_ level: Int) -> CGFloat {
        let scale: [CGFloat] = [1.9, 1.5, 1.25, 1.1, 1.0, 0.95]
        return (base * scale[min(max(level, 1), 6) - 1]).rounded()
    }

    private func applyInline(_ inline: InlinePresentationIntent, to attributes: inout [NSAttributedString.Key: Any]) {
        var font = attributes[.font] as? NSFont ?? bodyFont
        if inline.contains(.code) {
            font = monoFont
            attributes[.backgroundColor] = style.theme.currentLine.color.blended(withFraction: 0.5, of: style.foreground.withAlphaComponent(0.15)) ?? style.theme.currentLine.color
            attributes[.foregroundColor] = style.color(for: .string)
        }
        if inline.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if inline.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        attributes[.font] = font
    }

    // MARK: Paragraphs

    private func paragraphStyle(for components: [PresentationIntent.IntentType],
                                tables: inout [Int: NSTextTable],
                                quotes: inout [Int: NSTextBlock],
                                codes: inout [Int: NSTextBlock]) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = direction
        style.alignment = .natural
        style.paragraphSpacing = base * 0.6
        style.lineHeightMultiple = 1.15
        var blocks: [NSTextBlock] = []

        // Lists indent per level; the marker hangs in the first tab stop.
        let listDepth = components.filter { $0.kind == .unorderedList || $0.isOrderedList }.count
        if listDepth > 0 {
            let indent = CGFloat(listDepth) * base * 1.6
            style.headIndent = indent
            style.firstLineHeadIndent = indent - base * 1.2
            style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
            style.defaultTabInterval = base * 1.6
            style.paragraphSpacing = base * 0.25
        }

        for component in components.reversed() {
            switch component.kind {
            case .blockQuote:
                let block = quotes[component.identity] ?? {
                    let block = Self.fullWidthBlock()
                    block.setWidth(3, type: .absoluteValueType, for: .border, edge: rightToLeft ? .maxX : .minX)
                    block.setBorderColor(self.style.color(for: .comment).withAlphaComponent(0.6),
                                         for: rightToLeft ? .maxX : .minX)
                    block.setWidth(12, type: .absoluteValueType, for: .padding, edge: rightToLeft ? .maxX : .minX)
                    block.setWidth(4, type: .absoluteValueType, for: .padding, edge: .minY)
                    block.setWidth(4, type: .absoluteValueType, for: .padding, edge: .maxY)
                    return block
                }()
                quotes[component.identity] = block
                blocks.append(block)
            case .codeBlock:
                let block = codes[component.identity] ?? {
                    let block = Self.fullWidthBlock()
                    block.backgroundColor = self.style.theme.currentLine.color
                    block.setWidth(10, type: .absoluteValueType, for: .padding)
                    block.setWidth(6, type: .absoluteValueType, for: .margin, edge: .minY)
                    return block
                }()
                codes[component.identity] = block
                blocks.append(block)
                style.baseWritingDirection = .leftToRight
                style.alignment = .left
                style.lineHeightMultiple = 1.0
            case .table(let columns):
                let table = tables[component.identity] ?? {
                    let table = NSTextTable()
                    table.numberOfColumns = max(columns.count, 1)
                    table.layoutAlgorithm = .automaticLayoutAlgorithm
                    table.collapsesBorders = true
                    table.hidesEmptyCells = false
                    return table
                }()
                tables[component.identity] = table
                if case .tableCell(let column) = components.first?.kind {
                    let row = components.compactMap { component -> Int? in
                        switch component.kind {
                        case .tableHeaderRow: return 0
                        case .tableRow(let index): return index
                        default: return nil
                        }
                    }.first ?? 0
                    // Right-to-left tables read from the right: the first column goes last.
                    let position = rightToLeft ? max(columns.count - 1 - column, 0) : column
                    let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: position, columnSpan: 1)
                    cell.setWidth(1, type: .absoluteValueType, for: .border)
                    cell.setBorderColor(self.style.foreground.withAlphaComponent(0.25))
                    cell.setWidth(6, type: .absoluteValueType, for: .padding)
                    if row == 0 { cell.backgroundColor = self.style.theme.currentLine.color }
                    blocks.append(cell)
                    if column < columns.count {
                        switch columns[column].alignment {
                        case .center: style.alignment = .center
                        case .right: style.alignment = rightToLeft ? .left : .right
                        default: break
                        }
                    }
                    style.paragraphSpacing = 0
                }
            case .thematicBreak:
                let block = Self.fullWidthBlock()
                block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                block.setBorderColor(self.style.foreground.withAlphaComponent(0.25), for: .maxY)
                block.setWidth(8, type: .absoluteValueType, for: .margin, edge: .minY)
                blocks.append(block)
            case .header(let level):
                style.paragraphSpacingBefore = level <= 2 ? base * 0.8 : base * 0.4
                style.paragraphSpacing = base * 0.4
            default:
                break
            }
        }
        style.textBlocks = blocks
        return style
    }

    /// A text block spanning the full width (blocks have no width of their own).
    private static func fullWidthBlock() -> NSTextBlock {
        let block = NSTextBlock()
        block.setValue(100, type: .percentageValueType, for: .width)
        return block
    }

    private func marker(for components: [PresentationIntent.IntentType]) -> String {
        guard let itemIndex = components.firstIndex(where: { if case .listItem = $0.kind { true } else { false } }),
              case .listItem(let ordinal) = components[itemIndex].kind else { return "•" }
        let list = components.dropFirst(itemIndex + 1).first
        if list?.isOrderedList == true { return "\(ordinal)." }
        let depth = components.filter { $0.kind == .unorderedList }.count
        return ["•", "◦", "▪"][(depth - 1) % 3]
    }

    // MARK: Images

    private func imageAttachment(_ url: URL) -> NSTextAttachment? {
        // Local files only: the preview never touches the network.
        let resolved = url.isFileURL ? url : (url.scheme == nil ? URL(fileURLWithPath: url.relativePath, relativeTo: baseURL) : nil)
        guard let resolved, let image = NSImage(contentsOf: resolved) else { return nil }
        let attachment = NSTextAttachment()
        attachment.image = image
        let size = image.size
        let scale = size.width > maxImageWidth ? maxImageWidth / size.width : 1
        attachment.bounds = NSRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        return attachment
    }
}

private extension PresentationIntent.IntentType {
    var isOrderedList: Bool { kind == .orderedList }
}

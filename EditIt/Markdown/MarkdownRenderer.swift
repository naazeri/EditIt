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
        let tableWidths = Self.columnWidths(parsed)
        var lastCell: CellPosition?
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
                // Markdown drops empty cells: fill the gaps so every row has all its columns.
                let cell = Self.cellPosition(components)
                fillMissingCells(after: lastCell, before: cell, tables: tables, widths: tableWidths, into: out)
                lastCell = cell
                paragraph = paragraphStyle(for: components, tables: &tables, widths: tableWidths, quotes: &quoteBlocks, codes: &codeBlocks)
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
                attributes[.font] = proseFont(size: headerSize(level), bold: true)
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
        if lastCell != nil, Self.needsFill(after: lastCell, before: nil) {
            out.append(NSAttributedString(string: "\n", attributes: [
                .font: bodyFont, .paragraphStyle: lastBlockStyle ?? NSParagraphStyle.default,
            ]))
            fillMissingCells(after: lastCell, before: nil, tables: tables, widths: tableWidths, into: out)
        }
        if !rightToLeft { Self.applyAutoDirection(out) }
        Self.isolateTableCells(out, rightToLeft: rightToLeft)
        if rightToLeft { Self.mirrorTableRows(out) }
        assignArabicScriptFonts(out)
        return out
    }

    // MARK: Tables

    /// Where a paragraph sits in a table, if it is a table cell.
    struct CellPosition {
        let table: Int
        let row: Int
        let column: Int
        let columns: [PresentationIntent.TableColumn]
    }

    private static func cellPosition(_ components: [PresentationIntent.IntentType]) -> CellPosition? {
        guard case .tableCell(let column) = components.first?.kind else { return nil }
        var row = 0
        for component in components {
            switch component.kind {
            case .tableHeaderRow: row = 0
            case .tableRow(let index): row = index
            case .table(let columns):
                return CellPosition(table: component.identity, row: row, column: column, columns: columns)
            default: break
            }
        }
        return nil
    }

    /// Whether cells are missing between two consecutive paragraphs (end of a row, or a gap).
    private static func needsFill(after previous: CellPosition?, before next: CellPosition?) -> Bool {
        if let next, next.column > 0, previous?.table != next.table || previous?.row != next.row { return true }
        guard let previous else { return false }
        if let next, next.table == previous.table, next.row == previous.row {
            return next.column > previous.column + 1
        }
        return previous.column < previous.columns.count - 1
    }

    private func fillMissingCells(after previous: CellPosition?, before next: CellPosition?,
                                  tables: [Int: NSTextTable], widths: [Int: [CGFloat]], into out: NSMutableAttributedString) {
        guard Self.needsFill(after: previous, before: next) else { return }
        var gaps: [(CellPosition, Int)] = []
        if let previous {
            let end = (next?.table == previous.table && next?.row == previous.row) ? next!.column : previous.columns.count
            for column in (previous.column + 1)..<max(end, previous.column + 1) { gaps.append((previous, column)) }
        }
        if let next, next.column > 0, previous?.table != next.table || previous?.row != next.row {
            for column in 0..<next.column { gaps.append((next, column)) }
        }
        for (position, column) in gaps {
            guard let table = tables[position.table] else { continue }
            let style = NSMutableParagraphStyle()
            style.baseWritingDirection = direction
            style.textBlocks = [cellBlock(table: table, row: position.row, column: column, widths: widths[position.table])]
            out.append(NSAttributedString(string: "\u{00A0}\n", attributes: [.font: bodyFont, .paragraphStyle: style]))
        }
    }

    /// Column widths in percent, from the longest text in each column: short columns (numbers,
    /// dates) stay narrow and long text gets the room, as on GitHub.
    private static func columnWidths(_ parsed: AttributedString) -> [Int: [CGFloat]] {
        var cellLength: [String: Int] = [:]
        var longest: [Int: [Int: Int]] = [:]
        var counts: [Int: Int] = [:]
        for run in parsed.runs {
            guard let cell = cellPosition(run.presentationIntent?.components ?? []) else { continue }
            let key = "\(cell.table)-\(cell.row)-\(cell.column)"
            let length = (cellLength[key] ?? 0) + parsed[run.range].characters.count
            cellLength[key] = length
            longest[cell.table, default: [:]][cell.column] = max(longest[cell.table]?[cell.column] ?? 0, length)
            counts[cell.table] = max(cell.columns.count, counts[cell.table] ?? 0)
        }
        var result: [Int: [CGFloat]] = [:]
        for (table, count) in counts {
            // Long text wraps, so past ~70 characters more text doesn't need more width.
            let weights = (0..<count).map { CGFloat(min(longest[table]?[$0] ?? 1, 70) + 4) }
            let total = weights.reduce(0, +)
            var widths = weights.map { max($0 / total * 100, 6) }
            let sum = widths.reduce(0, +)
            // Cell widths are content widths; padding and borders come on top. Leave them room,
            // or the last column overflows into its neighbour.
            widths = widths.map { $0 / sum * Self.cellContentShare(columns: count) }
            result[table] = widths
        }
        return result
    }

    /// Percent of the table width left for cell text once padding and borders are taken
    /// (about 18 pt per column on a typical 700–900 pt preview).
    private static func cellContentShare(columns: Int) -> CGFloat {
        max(100 - CGFloat(columns) * 2.6, 50)
    }

    private func cellBlock(table: NSTextTable, row: Int, column: Int, widths: [CGFloat]?) -> NSTextTableBlock {
        // Columns are logical: in a right-to-left paragraph (every cell of a right-to-left
        // document) AppKit already places column 0 on the right.
        let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
        cell.setWidth(1, type: .absoluteValueType, for: .border)
        cell.setBorderColor(style.foreground.withAlphaComponent(0.25))
        cell.setWidth(8, type: .absoluteValueType, for: .padding, edge: .minX)
        cell.setWidth(8, type: .absoluteValueType, for: .padding, edge: .maxX)
        cell.setWidth(6, type: .absoluteValueType, for: .padding, edge: .minY)
        cell.setWidth(6, type: .absoluteValueType, for: .padding, edge: .maxY)
        if let widths, column < widths.count {
            cell.setValue(widths[column], type: .percentageValueType, for: .width)
        }
        if row == 0 { cell.backgroundColor = style.theme.currentLine.color }
        return cell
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
                  !style.textBlocks.contains(where: { $0 is NSTextTableBlock }),
                  firstStrongIsRightToLeft(string.substring(with: range)) else { continue }
            let copy = style.mutableCopy() as! NSMutableParagraphStyle
            copy.baseWritingDirection = .rightToLeft
            text.addAttribute(.paragraphStyle, value: copy, range: range)
        }
    }

    private static func firstStrongIsRightToLeft(_ text: String) -> Bool {
        firstStrongDirection(text) == true
    }

    /// true: right to left, false: left to right, nil: no letters (numbers, symbols).
    private static func firstStrongDirection(_ text: String) -> Bool? {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x370...0x58F: return false
            default: continue
            }
        }
        return nil
    }

    /// NSTextTable lays a row's cells out left to right in text order, whatever the writing
    /// direction. In a right-to-left document each row's cells are put in reverse text order
    /// (and their columns renumbered), so the first column sits on the right.
    private static func mirrorTableRows(_ text: NSMutableAttributedString) {
        // Every cell must end in a newline to be moved; the document's last one may not.
        if text.length > 0, (text.string as NSString).character(at: text.length - 1) != 0x0A {
            text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1, effectiveRange: nil)))
        }
        let string = text.string as NSString
        var runs: [(range: NSRange, cells: [NSRange])] = []
        var location = 0
        var current: (table: NSTextTable, row: Int, start: Int, cells: [NSRange])?
        func close() {
            if let run = current, run.cells.count > 1 {
                runs.append((NSRange(location: run.start, length: NSMaxRange(run.cells.last!) - run.start), run.cells))
            }
            current = nil
        }
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            guard let cell = style?.textBlocks.last as? NSTextTableBlock,
                  string.character(at: NSMaxRange(range) - 1) == 0x0A else { close(); continue }
            if let run = current, run.table === cell.table, run.row == cell.startingRow {
                current?.cells.append(range)
            } else {
                close()
                current = (cell.table, cell.startingRow, range.location, [range])
            }
        }
        close()
        // Back to front, so replacing a row doesn't move the rows still to do.
        for run in runs.reversed() {
            let mirrored = NSMutableAttributedString()
            for cell in run.cells.reversed() {
                let piece = NSMutableAttributedString(attributedString: text.attributedSubstring(from: cell))
                piece.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: piece.length)) { value, range, _ in
                    guard let style = value as? NSParagraphStyle, let block = style.textBlocks.last as? NSTextTableBlock else { return }
                    let flipped = NSTextTableBlock(table: block.table, startingRow: block.startingRow, rowSpan: block.rowSpan,
                                                   startingColumn: block.table.numberOfColumns - block.startingColumn - block.columnSpan,
                                                   columnSpan: block.columnSpan)
                    flipped.backgroundColor = block.backgroundColor
                    flipped.verticalAlignment = block.verticalAlignment
                    for edge in [NSRectEdge.minX, .maxX, .minY, .maxY] {
                        for layer in [NSTextBlock.Layer.padding, .border, .margin] {
                            flipped.setWidth(block.width(for: layer, edge: edge), type: block.widthValueType(for: layer, edge: edge),
                                             for: layer, edge: edge)
                        }
                        flipped.setBorderColor(block.borderColor(for: edge), for: edge)
                    }
                    flipped.setValue(block.value(for: .width), type: block.valueType(for: .width), for: .width)
                    let copy = style.mutableCopy() as! NSMutableParagraphStyle
                    copy.textBlocks = Array(style.textBlocks.dropLast()) + [flipped]
                    piece.addAttribute(.paragraphStyle, value: copy, range: range)
                }
                mirrored.append(piece)
            }
            text.replaceCharacters(in: run.range, with: mirrored)
        }
    }

    /// NSTextTable places a cell by its paragraph's writing direction, so cells of one table
    /// that mix directions land in the wrong columns. Every cell gets the table's direction;
    /// a cell whose text reads the other way is wrapped in a Unicode directional isolate and
    /// aligned to its own side, which reads the same as giving it its own direction.
    private static func isolateTableCells(_ text: NSMutableAttributedString, rightToLeft: Bool) {
        let string = text.string as NSString
        var paragraphs: [NSRange] = []
        var location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            paragraphs.append(range)
            location = NSMaxRange(range)
        }
        // Back to front, so inserting characters doesn't move the ranges still to do.
        for range in paragraphs.reversed() {
            guard let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  style.textBlocks.contains(where: { $0 is NSTextTableBlock }) else { continue }
            let copy = style.mutableCopy() as! NSMutableParagraphStyle
            copy.baseWritingDirection = rightToLeft ? .rightToLeft : .leftToRight
            var content = range
            if content.length > 0, string.character(at: NSMaxRange(content) - 1) == 0x0A { content.length -= 1 }
            let cellRTL = cellDirection(string.substring(with: content), rightToLeft: rightToLeft)
            if let cellRTL, cellRTL != rightToLeft, content.length > 0 {
                if copy.alignment == .natural { copy.alignment = cellRTL ? .right : .left }
                let attributes = text.attributes(at: content.location, effectiveRange: nil)
                text.insert(NSAttributedString(string: "\u{2069}", attributes: attributes), at: NSMaxRange(content))
                text.insert(NSAttributedString(string: cellRTL ? "\u{2067}" : "\u{2066}", attributes: attributes), at: content.location)
                text.addAttribute(.paragraphStyle, value: copy, range: NSRange(location: range.location, length: range.length + 2))
            } else {
                text.addAttribute(.paragraphStyle, value: copy, range: range)
            }
        }
    }

    /// In a right-to-left table a cell with any Persian/Arabic/Hebrew in it reads right to left,
    /// even when it starts with an English word ("live برای شما"); only a cell without any reads
    /// left to right. In a left-to-right table the first letter decides.
    private static func cellDirection(_ text: String, rightToLeft: Bool) -> Bool? {
        let first = firstStrongDirection(text)
        guard rightToLeft, first == false else { return first }
        return text.unicodeScalars.contains { firstStrongDirection(String($0)) == true }
    }

    // MARK: Fonts

    /// Persian/Arabic text gets its font up front instead of from font fallback: the font chosen
    /// in Settings when it has Arabic letters (Vazirmatn, say), everywhere; otherwise Geeza Pro,
    /// inside tables only. Fallback inside an NSTextTable cell picks SF Arabic, and a cell set
    /// in SF Arabic throws the following cells of its row into the wrong columns (an AppKit bug).
    private func assignArabicScriptFonts(_ text: NSMutableAttributedString) {
        let chosen = chosenArabicFont
        let string = text.string as NSString
        var cache: [String: NSFont] = [:]
        var index = 0
        while index < string.length {
            guard Self.isArabicScript(string.character(at: index)) else { index += 1; continue }
            var end = index + 1
            while end < string.length {
                let c = string.character(at: end)
                if Self.isArabicScript(c) || c == 0x200C || c == 0x200D { end += 1 } else { break }
            }
            let range = NSRange(location: index, length: end - index)
            index = end
            if chosen == nil {
                guard let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                      style.textBlocks.contains(where: { $0 is NSTextTableBlock }) else { continue }
            }
            text.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? NSFont else { return }
                // Code keeps its own font (the same chosen font, with its fallbacks).
                if chosen == nil, font.isFixedPitch { return }
                let bold = Self.isBold(font)
                let key = "\(font.pointSize)-\(bold)"
                let arabic = cache[key] ?? {
                    if let chosen { return Self.font(chosen, size: font.pointSize, bold: bold) }
                    return NSFont(name: bold ? "GeezaPro-Bold" : "GeezaPro", size: font.pointSize) ?? font
                }()
                cache[key] = arabic
                text.addAttribute(.font, value: arabic, range: run)
            }
        }
    }

    /// The font chosen in Settings, if it has Arabic letters.
    private var chosenArabicFont: NSFont? {
        guard let font = NSFont(name: style.settings.fontName, size: base),
              font.coveredCharacterSet.contains(Unicode.Scalar(0x0627)!) else { return nil }
        return font
    }

    private static func isBold(_ font: NSFont) -> Bool {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        return font.fontDescriptor.symbolicTraits.contains(.bold) || (traits?[.weight] as? CGFloat ?? 0) > 0.2
    }

    private static func font(_ font: NSFont, size: CGFloat, bold: Bool) -> NSFont {
        let sized = NSFontManager.shared.convert(font, toSize: size)
        return bold ? NSFontManager.shared.convert(sized, toHaveTrait: .boldFontMask) : sized
    }

    private static func isArabicScript(_ c: unichar) -> Bool {
        (0x0600...0x06FF).contains(c) || (0x0750...0x077F).contains(c) || (0x08A0...0x08FF).contains(c)
            || (0xFB50...0xFDFF).contains(c) || (0xFE70...0xFEFF).contains(c)
    }

    /// Prose is set in the font chosen in Settings when that is a text (proportional) font,
    /// otherwise in the system font.
    private func proseFont(size: CGFloat, bold: Bool) -> NSFont {
        if let chosen = NSFont(name: style.settings.fontName, size: size), !chosen.isFixedPitch {
            return Self.font(chosen, size: size, bold: bold)
        }
        return NSFont.systemFont(ofSize: size, weight: bold ? (size > base * 1.3 ? .bold : .semibold) : .regular)
    }

    private var bodyFont: NSFont { proseFont(size: base, bold: false) }
    private var boldFont: NSFont { proseFont(size: base, bold: true) }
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
            if style.settings.previewCodeHighlight {
                attributes[.backgroundColor] = style.theme.currentLine.color.blended(withFraction: 0.5, of: style.foreground.withAlphaComponent(0.15)) ?? style.theme.currentLine.color
                attributes[.foregroundColor] = style.color(for: .string)
            }
        }
        if inline.contains(.stronglyEmphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if inline.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        attributes[.font] = font
    }

    // MARK: Paragraphs

    private func paragraphStyle(for components: [PresentationIntent.IntentType],
                                tables: inout [Int: NSTextTable],
                                widths: [Int: [CGFloat]],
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
                    // Fixed layout with percentage widths per column; the table spans the page.
                    table.layoutAlgorithm = .automaticLayoutAlgorithm
                    table.setValue(100, type: .percentageValueType, for: .width)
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
                    blocks.append(cellBlock(table: table, row: row, column: column, widths: widths[component.identity]))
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

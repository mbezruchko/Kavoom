import AppKit
import NaturalLanguage

/// A reply's Markdown as text to read in the chat: paragraphs, headings, lists, quotes, tables and code drawn in
/// Kavoom's type, words in bold, italics, code and links inline. Only web links are links. Read again from the start as a
/// reply grows, so a fence or a list still open mid-stream reads as it will once it's closed.
enum AIReplyText {
    /// `given`: the picture addresses the model was given (the pages' pictures, what `find_pictures` found). Only those
    /// show as pictures; any other address it writes as one reads as a link and is never fetched, since a page it read
    /// could have it write one carrying what it read (`?q=…`), and showing it would send that off with no click.
    static func attributed(_ markdown: String, accent: NSColor, font: NSFont = Tokens.Font.body(), given: Set<String> = []) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var paragraph: [String] = []
        var code: [String]?
        /// Pictures in a row, drawn together as one gallery when what follows isn't one.
        var pictures: [AIImageRef] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            append(inline(paragraph.joined(separator: "\n"), font: font, accent: accent), style: body(font))
            paragraph = []
        }
        func flushPictures() {
            guard !pictures.isEmpty else { return }
            append(gallery(pictures), style: galleryStyle(font))
            pictures = []
        }
        func append(_ text: NSAttributedString, style: NSParagraphStyle?) {
            // An empty block (a fence opened, nothing in it yet) shows nothing, and takes no line.
            guard text.length > 0 else { return }
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
            let block = NSMutableAttributedString(attributedString: text)
            if let style { block.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: block.length)) }
            out.append(block)
        }

        var next = 0
        while next < lines.count {
            var line = lines[next]
            next += 1
            if let open = code {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    append(codeBlock(open, font: font), style: codeStyle(font))
                    code = nil
                } else {
                    code = open + [line]
                }
                continue
            }
            if line.contains("![") { line = Self.ungivenPicturesAsLinks(line, given: given) }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushPictures()
                code = []
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            // Pictures (`![what it shows](address)`): a gallery of tiles, the words beside them a paragraph of their own.
            if trimmed.contains("!["), case let found = Self.pictures(in: trimmed, given: given), !found.refs.isEmpty {
                flushParagraph()
                if !found.rest.isEmpty {
                    flushPictures()
                    append(inline(found.rest, font: font, accent: accent), style: body(font))
                }
                pictures += found.refs
                continue
            }
            flushPictures()
            // A table: a row of cells, the line under it dashes, then its rows. Its cells carry their own styles.
            if trimmed.hasPrefix("|"), next < lines.count, let alignments = tableSeparator(lines[next]) {
                flushParagraph()
                var rows = [cells(of: trimmed)]
                next += 1
                while next < lines.count, lines[next].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(of: lines[next].trimmingCharacters(in: .whitespaces)))
                    next += 1
                }
                append(table(rows, alignments: alignments, font: font, accent: accent), style: nil)
                continue
            }
            if let (level, title) = heading(trimmed) {
                flushParagraph()
                let size = level <= 2 ? Tokens.TypeSize.heading : Tokens.TypeSize.row
                append(inline(title, font: .systemFont(ofSize: size, weight: .semibold), accent: accent), style: headingStyle(font))
                continue
            }
            if trimmed.count >= 3, Set(trimmed.replacingOccurrences(of: " ", with: "")).isSubset(of: ["-", "*", "_"]),
               trimmed.replacingOccurrences(of: " ", with: "").count >= 3 {
                // A rule between parts: a blank line's worth of room.
                flushParagraph()
                continue
            }
            if let (marker, rest, depth) = listItem(line) {
                flushParagraph()
                let item = NSMutableAttributedString(string: marker + "\t", attributes: [.font: font, .foregroundColor: Tokens.Color.textSecondary])
                item.append(inline(rest, font: font, accent: accent))
                append(item, style: listStyle(font, depth: depth))
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let quoted = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                let text = NSMutableAttributedString(attributedString: inline(quoted, font: font, accent: accent))
                text.addAttribute(.foregroundColor, value: Tokens.Color.textSecondary, range: NSRange(location: 0, length: text.length))
                append(text, style: quoteStyle(font))
                continue
            }
            paragraph.append(line)
        }
        flushParagraph()
        flushPictures()
        // A fence still open (the reply is on its way): what's in it so far.
        if let open = code, !open.isEmpty { append(codeBlock(open, font: font), style: codeStyle(font)) }
        return out
    }

    /// A reply split where what's before can't change as more comes: at its last blank line outside a code fence.
    /// Blocks are drawn each on their own, so the start drawn once and the rest drawn after it read as the whole drawn
    /// at once: a reply coming has only its last part drawn again.
    static func split(_ markdown: String) -> (settled: String, rest: String) {
        var settledEnd: String.Index?
        var fenceOpen = false
        var lineStart = markdown.startIndex
        var previousBlank = false
        while lineStart < markdown.endIndex {
            let lineEnd = markdown[lineStart...].firstIndex(of: "\n") ?? markdown.endIndex
            let line = markdown[lineStart..<lineEnd].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { fenceOpen.toggle() }
            let blank = line.isEmpty
            // A blank line after a block, outside a fence, with the next line already begun: the block before is done.
            if blank, !previousBlank, !fenceOpen, lineEnd < markdown.endIndex, lineStart > markdown.startIndex {
                settledEnd = markdown.index(before: lineStart)
            }
            previousBlank = blank
            lineStart = lineEnd < markdown.endIndex ? markdown.index(after: lineEnd) : markdown.endIndex
        }
        guard let settledEnd else { return ("", markdown) }
        return (String(markdown[..<settledEnd]), String(markdown[markdown.index(after: settledEnd)...]))
    }

    // MARK: Blocks

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, line.dropFirst(hashes).trimmingCharacters(in: CharacterSet(charactersIn: " #")))
    }

    /// "- item", "* item", "1. item": the marker to show, the item's words, and how deep it's nested.
    private static func listItem(_ line: String) -> (String, String, Int)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        let depth = min(indent / 2, 3)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            return ("•", String(rest.dropFirst(2)), depth)
        }
        let digits = rest.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, let after = rest.dropFirst(digits.count).first, after == "." || after == ")",
           rest.dropFirst(digits.count + 1).first == " " {
            return (digits + ".", String(rest.dropFirst(digits.count + 2)), depth)
        }
        return nil
    }

    // MARK: Pictures

    private static let picturePattern = try! NSRegularExpression(pattern: #"!\[([^\]]*)\]\((\S+?)(?:\s+"[^"]*")?\)"#)

    /// The pictures in a line, web addresses the model was given only, and its words without them.
    static func pictures(in line: String, given: Set<String>) -> (refs: [AIImageRef], rest: String) {
        let range = NSRange(line.startIndex..., in: line)
        var refs: [AIImageRef] = []
        for match in picturePattern.matches(in: line, range: range) {
            guard let alt = Range(match.range(at: 1), in: line), let address = Range(match.range(at: 2), in: line),
                  let url = URL(string: String(line[address])), AIImages.isWeb(url), given.contains(url.absoluteString) else { continue }
            let title = String(line[alt]).trimmingCharacters(in: .whitespaces)
            refs.append(AIImageRef(url: url, link: url, title: title.isEmpty ? nil : title))
        }
        guard !refs.isEmpty else { return ([], line) }
        let rest = picturePattern.stringByReplacingMatches(in: line, range: range, withTemplate: "").trimmingCharacters(in: .whitespaces)
        return (refs, rest)
    }

    /// The line with each picture whose address the model wasn't given written as a link to it (the words only, for
    /// an address that isn't a web one): shown as a link, never fetched.
    static func ungivenPicturesAsLinks(_ line: String, given: Set<String>) -> String {
        let out = NSMutableString(string: line)
        for match in picturePattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
            guard let alt = Range(match.range(at: 1), in: line), let address = Range(match.range(at: 2), in: line) else { continue }
            let url = URL(string: String(line[address]))
            if let url, AIImages.isWeb(url), given.contains(url.absoluteString) { continue }
            let words = String(line[alt]).trimmingCharacters(in: .whitespaces)
            let replacement = if let url, AIImages.isWeb(url) { "[\(words.isEmpty ? url.host() ?? url.absoluteString : words)](\(line[address]))" } else { words }
            out.replaceCharacters(in: match.range, with: replacement)
        }
        return out as String
    }

    /// Pictures as a row of tiles, wrapping as the pane allows (`AIImageCell`).
    static func gallery(_ refs: [AIImageRef]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for ref in refs {
            let attachment = NSTextAttachment()
            attachment.attachmentCell = AIImageCell(ref)
            out.append(NSAttributedString(attachment: attachment))
        }
        return out
    }

    private static func galleryStyle(_ font: NSFont) -> NSParagraphStyle {
        let style = base(font)
        style.lineHeightMultiple = 1
        style.paragraphSpacing = Tokens.Space.x2
        return style
    }

    // MARK: Tables

    /// The line under a table's head (`|---|:--:|`): each column's alignment, or nil for any other line.
    private static func tableSeparator(_ line: String) -> [NSTextAlignment]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") || trimmed.hasPrefix("-") || trimmed.hasPrefix(":") else { return nil }
        let parts = cells(of: trimmed)
        guard !parts.isEmpty else { return nil }
        var alignments: [NSTextAlignment] = []
        for part in parts {
            let cell = part.replacingOccurrences(of: " ", with: "")
            guard !cell.isEmpty, cell.allSatisfy({ $0 == "-" || $0 == ":" }), cell.contains("-") else { return nil }
            alignments.append(cell.hasPrefix(":") && cell.hasSuffix(":") ? .center : cell.hasSuffix(":") ? .right : .natural)
        }
        return alignments
    }

    /// A row's cells: between its bars, trimmed; a bar escaped (`\|`) stays in its cell.
    private static func cells(of row: String) -> [String] {
        var text = row
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|") { text.removeLast() }
        var cells: [String] = [], current = "", escaped = false
        for character in text {
            if escaped {
                if character != "|" { current.append("\\") }
                current.append(character)
                escaped = false
                continue
            }
            if character == "\\" { escaped = true; continue }
            if character == "|" { cells.append(current); current = ""; continue }
            current.append(character)
        }
        cells.append(current)
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The rows as a table across the reply's width, a card with continuous corners: hairlines round it and between
    /// the cells (`AIReplyTableCell` draws them), its head on a soft fill in the heading's weight, each cell's words
    /// wrapping in it, columns as wide as their words ask (`AIReplyTable`).
    private static func table(_ rows: [[String]], alignments: [NSTextAlignment], font: NSFont, accent: NSColor) -> NSAttributedString {
        let columns = max(alignments.count, rows.map(\.count).max() ?? 0)
        let table = AIReplyTable()
        table.numberOfColumns = columns
        // The columns' widths are the cells' own, which the table sets as it's laid out.
        table.layoutAlgorithm = .fixedLayoutAlgorithm
        table.hidesEmptyCells = false
        table.setContentWidth(100, type: .percentageValueType)
        var needs = Array(repeating: AIReplyTable.Need(least: 0, most: 0), count: columns)
        let out = NSMutableAttributedString()
        let head = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let language = Self.language(of: rows.flatMap { $0 }.joined(separator: " "))
        for (r, row) in rows.enumerated() {
            for c in 0..<columns {
                let block = AIReplyTableCell(table: table, row: r, column: c, lastRow: r == rows.count - 1)
                table.add(block)
                block.setWidth(Tokens.Space.x2, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(Tokens.Space.x2, type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setWidth(Tokens.Space.x1, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(Tokens.Space.x1, type: .absoluteValueType, for: .padding, edge: .maxY)
                if r == 0 { block.backgroundColor = Tokens.Color.fieldFill }
                // Room under the table, as under a paragraph.
                if r == rows.count - 1 { block.setWidth(Tokens.Space.x2, type: .absoluteValueType, for: .margin, edge: .maxY) }
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                style.lineBreakMode = .byWordWrapping
                style.lineHeightMultiple = 1.08
                // A word too long for its column breaks between syllables, with a hyphen, not at any letter; a word
                // that would only leave a line short wraps whole.
                style.hyphenationFactor = 0.1
                style.alignment = c < alignments.count ? alignments[c] : .natural
                let cell = NSMutableAttributedString(attributedString: inline(c < row.count ? row[c] : "", font: r == 0 ? head : font, accent: accent))
                // Its words hyphenated by the table's language's rules, not the Mac's: told from all its text, as a cell
                // of a word or two is easily taken for another (Bulgarian, whose letters SF draws in other shapes).
                if let language { cell.addAttribute(Self.language, value: language, range: NSRange(location: 0, length: cell.length)) }
                Self.softHyphenate(cell, language: language)
                let asks = need(of: cell)
                needs[c].least = max(needs[c].least, asks.least)
                needs[c].most = max(needs[c].most, asks.most)
                // Each cell is a paragraph of its own: it ends in a line break, but for the table's last.
                if r < rows.count - 1 || c < columns - 1 { cell.append(NSAttributedString(string: "\n", attributes: [.font: font])) }
                cell.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: cell.length))
                out.append(cell)
            }
        }
        table.needs = needs
        return out
    }

    /// What a cell's words ask for: its widest word, which a table with room for it never breaks, and the whole of it
    /// on one line. Words are what's between spaces, a comma after one with it: a line never breaks between them.
    private static func need(of text: NSAttributedString) -> AIReplyTable.Need {
        guard text.length > 0 else { return AIReplyTable.Need(least: 0, most: 0) }
        // One line of it, measured once: a word's width is how far along it its end is from its start.
        let line = CTLineCreateWithAttributedString(text)
        var least: CGFloat = 0
        for word in wordPattern.matches(in: text.string, range: NSRange(location: 0, length: text.length)) {
            let start = CTLineGetOffsetForStringIndex(line, word.range.location, nil)
            let end = CTLineGetOffsetForStringIndex(line, NSMaxRange(word.range), nil)
            least = max(least, abs(end - start))
        }
        return AIReplyTable.Need(least: ceil(least), most: ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
    }

    private static let wordPattern = try! NSRegularExpression(pattern: #"\S+"#)

    /// Soft hyphens (U+00AD) at the syllable breaks of the long words in `text`, by `language`'s rules (the Mac's
    /// when nil). TextKit hyphenates no word wider than a whole line, so a word too long for its column broke at any
    /// letter ("объясняетс/я"); at a soft hyphen it breaks with a hyphen ("объясня-/ется"), and nowhere else it fits.
    static func softHyphenate(_ text: NSMutableAttributedString, language: String?) {
        let locale = Locale(identifier: language ?? Locale.current.identifier) as CFLocale
        guard CFStringIsHyphenationAvailableForLocale(locale) else { return }
        let string = text.string as NSString
        for match in longWord.matches(in: text.string, range: NSRange(location: 0, length: string.length)).reversed() {
            let word = string.substring(with: match.range) as CFString
            let length = CFStringGetLength(word)
            var points: [Int] = []
            var before = length
            while before > 2 {
                let point = CFStringGetHyphenationLocationBeforeIndex(word, before, CFRange(location: 0, length: length), 0, locale, nil)
                guard point != kCFNotFound, point >= 2, point < before else { break }
                if point <= length - 2 { points.append(point) }
                before = point
            }
            // From the end back, so the places further in stay where they are.
            for point in points { text.replaceCharacters(in: NSRange(location: match.range.location + point, length: 0), with: "\u{AD}") }
        }
    }

    /// A word long enough to be worth breaking.
    private static let longWord = try! NSRegularExpression(pattern: #"\p{L}{9,}"#)

    /// The language `text` is in, when that's clear (most of the recognizer's confidence); nil leaves it to the Mac's.
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (best, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence > 0.6 else { return nil }
        return best.rawValue
    }

    /// The language text is in, as Core Text reads it (`kCTLanguageAttributeName`): its hyphenation follows it.
    static let language = NSAttributedString.Key(kCTLanguageAttributeName as String)

    private static func codeBlock(_ lines: [String], font: NSFont) -> NSAttributedString {
        NSAttributedString(string: lines.joined(separator: "\n"),
                           attributes: [.font: Tokens.Font.code(font.pointSize - 1), .foregroundColor: Tokens.Color.textPrimary])
    }

    // MARK: Inline

    static func inline(_ text: String, font: NSFont, accent: NSColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Tokens.Color.textPrimary])
        }
        for run in parsed.runs {
            let words = String(parsed[run.range].characters)
            var runFont = font
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: Tokens.Color.textPrimary]
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { runFont = Tokens.Font.code(font.pointSize - 1) }
                if intent.contains(.stronglyEmphasized) { runFont = NSFontManager.shared.convert(runFont, toHaveTrait: .boldFontMask) }
                if intent.contains(.emphasized) { runFont = NSFontManager.shared.convert(runFont, toHaveTrait: .italicFontMask) }
                if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            }
            if let url = run.link, WhatsNew.isWebLink(url) {
                attributes[.foregroundColor] = accent
                attributes[.link] = url
                attributes[.toolTip] = url.absoluteString
            }
            attributes[.font] = runFont
            out.append(NSAttributedString(string: words, attributes: attributes))
        }
        return out
    }

    // MARK: Paragraph styles

    private static func base(_ font: NSFont) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineHeightMultiple = 1.12
        style.paragraphSpacing = Tokens.Space.x2
        return style
    }

    private static func body(_ font: NSFont) -> NSParagraphStyle { base(font) }

    private static func headingStyle(_ font: NSFont) -> NSParagraphStyle {
        let style = base(font)
        style.paragraphSpacingBefore = Tokens.Space.x1
        style.paragraphSpacing = Tokens.Space.x1
        return style
    }

    private static func listStyle(_ font: NSFont, depth: Int) -> NSParagraphStyle {
        let style = base(font)
        let indent = Tokens.Space.x4 * CGFloat(depth)
        style.firstLineHeadIndent = indent
        style.headIndent = indent + Tokens.Space.x5
        style.tabStops = [NSTextTab(textAlignment: .left, location: indent + Tokens.Space.x5)]
        style.paragraphSpacing = Tokens.Space.x1
        return style
    }

    private static func quoteStyle(_ font: NSFont) -> NSParagraphStyle {
        let style = base(font)
        style.firstLineHeadIndent = Tokens.Space.x3
        style.headIndent = Tokens.Space.x3
        return style
    }

    private static func codeStyle(_ font: NSFont) -> NSParagraphStyle {
        let style = base(font)
        style.lineHeightMultiple = 1.05
        style.firstLineHeadIndent = Tokens.Space.x2
        style.headIndent = Tokens.Space.x2
        return style
    }
}

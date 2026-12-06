import AppKit
import Testing
@testable import Kavoom

/// A table in a chat reply: drawn as one card inside the reply's width, its edge all round it, its columns as wide as
/// their words ask.
@MainActor
struct AIReplyTableTests {
    static let markdown = """
    | Страница | Тема | Что объясняется | Примеры и детали |
    |---|---|---|---|
    | 1–3 | Введение | Зачем нужна книга и как её читать по порядку | Схема глав и короткий словарь терминов |
    | 4–12 | Основы | Как устроены таблицы и почему углы скругляются | Три примера с картинками и пояснениями |
    | 13–20 | Практика | Что делать, когда текст не помещается в ячейку | Длинные слова, переносы и узкие колонки |
    """

    /// A short column of numbers beside one of addresses too long for any line.
    static let addresses = """
    | № | Ссылка |
    |---:|---|
    | 1 | https://example.com/articles/2026/tables-in-chat-replies?ref=kavoom-browser |
    | 12 | https://developer.apple.com/documentation/appkit/nstexttable |
    | 1024 | короткая |
    """

    /// The reply laid out as the chat lays it out (`ChatTextView`): no padding in its container, `width` wide.
    func textView(_ markdown: String, width: CGFloat) -> NSTextView {
        let storage = NSTextStorage(attributedString: AIReplyText.attributed(markdown, accent: .systemBlue))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let text = NSTextView(frame: .zero, textContainer: container)
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.appearance = NSAppearance(named: .darkAqua)
        layout.ensureLayout(for: container)
        text.frame = NSRect(x: 0, y: 0, width: width, height: ceil(layout.usedRect(for: container).height))
        return text
    }

    /// Each cell's rect as laid out.
    func cells(of text: NSTextView) -> [(block: NSTextTableBlock, rect: NSRect)] {
        guard let storage = text.textStorage, let layout = text.layoutManager else { return [] }
        var found: [(NSTextTableBlock, NSRect)] = []
        storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let block = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock,
                  !found.contains(where: { $0.0 === block }) else { return }
            found.append((block, layout.boundsRect(for: block, at: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil)))
        }
        return found
    }

    @Test func theTableFillsTheReplysWidthAndNoMore() {
        let wide = "| Колонка | Ещё колонка | Длиннющееслововячейкекотороенепереносится | И ещё | Последняя |\n|---|---|---|---|---|\n| а | б | в | г | д |"
        for (markdown, width) in [(Self.markdown, 300), (Self.markdown, 360), (Self.markdown, 450), (wide, 300)] as [(String, CGFloat)] {
            let found = cells(of: textView(markdown, width: width))
            #expect(!found.isEmpty)
            #expect(found.allSatisfy { $0.block is AIReplyTableCell })
            // From the reply's left edge to its right one (its columns are whole points wide, so up to a few short of
            // it), never past it: the line on its right shows.
            let right = found.map(\.rect.maxX).max() ?? 0
            #expect(found.map(\.rect.minX).min() == 0)
            #expect(right <= width && right > width - 5, "at \(width): \(right)")
        }
    }

    @Test func itsEdgeShowsAllRoundWithRoundedCorners() throws {
        let width: CGFloat = 360
        let text = textView(Self.markdown, width: width)
        let found = cells(of: text)
        let table = found.reduce(NSRect.null) { $0.union($1.rect) }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(text.bounds.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = text.bounds.size
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { text.cacheDisplay(in: text.bounds, to: rep) }
        func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            rep.colorAt(x: Int(x * CGFloat(rep.pixelsWide) / width), y: Int(y * CGFloat(rep.pixelsHigh) / text.bounds.height))?.alphaComponent ?? 0
        }
        let middle = table.midY
        // A line on each side, halfway down.
        #expect(alpha(table.minX, middle) > 0.02)
        #expect(alpha(table.maxX - 0.5, middle) > 0.02)
        #expect(alpha(table.midX, table.minY) > 0.02)
        // The corners are cut away: nothing in the very corner, top or bottom.
        #expect(alpha(table.minX, table.minY) < 0.01)
        #expect(alpha(table.maxX - 0.5, table.minY) < 0.01)
        // The bottom corners too, above the room kept under the table.
        let last = try #require(found.last)
        let floor = last.rect.maxY - last.block.width(for: .margin, edge: .maxY)
        #expect(alpha(table.midX, floor - 0.5) > 0.02)
        #expect(alpha(table.minX, floor - 0.5) < 0.01)
        #expect(alpha(table.maxX - 0.5, floor - 0.5) < 0.01)
    }

    @Test func columnsGetTheirWidestWordFirstThenShareWhatsLeft() {
        typealias Need = AIReplyTable.Need
        // Room for every widest word: each has its own, the rest shared by how much more each asks, none past that.
        let needs = [Need(least: 10, most: 20), Need(least: 30, most: 100), Need(least: 20, most: 60)]
        let widths = AIReplyTable.widths(for: needs, room: 120)
        #expect(widths.reduce(0, +) == 120)
        #expect(zip(widths, needs).allSatisfy { $0 >= $1.least && $0 <= $1.most })
        #expect(widths == [15, 65, 40])
        // Room for all of it: every column more than it asks, the table still across the whole room.
        #expect(AIReplyTable.widths(for: [Need(least: 10, most: 20), Need(least: 30, most: 40)], room: 100) == [33, 67])
        // Too narrow for the widest words: a short column keeps its own, the long one has what's left.
        #expect(AIReplyTable.widths(for: [Need(least: 20, most: 20), Need(least: 400, most: 800)], room: 200) == [20, 180])
        #expect(AIReplyTable.widths(for: [Need(least: 300, most: 300), Need(least: 300, most: 300)], room: 200) == [100, 100])
        // Never fractions, never nothing.
        let even = AIReplyTable.widths(for: [Need(least: 0, most: 0), Need(least: 0, most: 0), Need(least: 0, most: 0)], room: 100)
        #expect(even.reduce(0, +) == 100 && even.allSatisfy { $0 == 33 || $0 == 34 })
    }

    /// Each column's text width as laid out, and what it asks for.
    func columns(of text: NSTextView) throws -> [(width: CGFloat, need: AIReplyTable.Need)] {
        let storage = try #require(text.textStorage), layout = try #require(text.layoutManager)
        var widths: [Int: CGFloat] = [:]
        var table: AIReplyTable?
        storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let block = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock else { return }
            table = block.table as? AIReplyTable
            widths[block.startingColumn] = layout.layoutRect(for: block, at: layout.glyphIndexForCharacter(at: range.location), effectiveRange: nil).width
        }
        let needs = try #require(table).needs
        return needs.indices.map { (widths[$0] ?? 0, needs[$0]) }
    }

    @Test func aWideEnoughReplyBreaksNoWord() throws {
        let text = textView(Self.markdown, width: 450)
        let columns = try columns(of: text)
        #expect(columns.count == 4)
        #expect(columns.allSatisfy { $0.width >= $0.need.least }, "\(columns)")
        // The short first column narrower than the long ones.
        #expect(columns[0].width < columns[2].width && columns[0].width < columns[3].width)
    }

    @Test func aShortColumnKeepsItsNumbersBesideALongAddress() throws {
        let columns = try columns(of: textView(Self.addresses, width: 300))
        #expect(columns[0].width >= columns[0].need.least)
        #expect(columns[1].width < columns[1].need.least)
    }

    @Test func theColumnsFollowTheChatsWidth() throws {
        let text = textView(Self.markdown, width: 450)
        let wide = try columns(of: text).map(\.width)
        // The chat made narrower: the same reply laid out again at the new width.
        let container = try #require(text.textContainer), layout = try #require(text.layoutManager)
        container.size = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let narrow = try columns(of: text).map(\.width)
        #expect(narrow != wide)
        #expect(cells(of: text).map(\.rect.maxX).max() == 300)
        #expect(cells(of: text).map(\.rect.minX).min() == 0)
    }
}

import AppKit

/// A reply's table (`AIReplyText`), its columns as wide as their words ask at whatever width it's laid out at: the
/// chat can be resized, and its replies are then laid out again at the new width, so the columns are worked out each
/// time it changes, never once for good. Each column is first as wide as its widest word, so no word breaks while
/// those fit; what's left is shared out by how much more each column's longest cell asks, never past that, and once
/// every column has all it asks, by how much each has, the table always across the whole width. When even the widest
/// words don't fit, the columns that ask least keep theirs and the others share what's left evenly, breaking their
/// longest words (a long address, say) but not a short column's numbers.
///
/// The widths are the cells' own, set as the table is laid out: AppKit's own sizing gave every column the same width
/// whatever was in it, breaking words in a narrow chat.
nonisolated final class AIReplyTable: NSTextTable {
    /// What a column's text asks for: its widest word, and its longest cell on one line.
    struct Need: Equatable {
        var least: CGFloat
        var most: CGFloat
    }

    /// Each column's need, measured as the table is made.
    var needs: [Need] = []
    /// Its cells, whose widths are set as it's laid out.
    private let cells = NSHashTable<NSTextTableBlock>.weakObjects()
    /// The width the cells' widths were last set for.
    private var sizedFor: CGFloat?

    func add(_ cell: NSTextTableBlock) {
        cells.add(cell)
    }

    override func rect(for block: NSTextTableBlock, layoutAt startingPoint: NSPoint, in rect: NSRect,
                       textContainer: NSTextContainer, characterRange charRange: NSRange) -> NSRect {
        // Laid out at a width it hasn't been yet (its first layout, or the chat resized): every cell's width for it,
        // before the first cell is placed.
        if rect.width != sizedFor {
            sizedFor = rect.width
            size(across: rect.width, inset: textContainer.lineFragmentPadding)
        }
        return super.rect(for: block, layoutAt: startingPoint, in: rect, textContainer: textContainer, characterRange: charRange)
    }

    /// Each cell's width for the table `width` wide. `inset`: the container's padding at each end of a line, which
    /// a cell's lines keep inside it too.
    private func size(across width: CGFloat, inset: CGFloat) {
        let all = cells.allObjects
        // What each column takes besides its text: its cells' padding and lines.
        var around = [CGFloat](repeating: 0, count: numberOfColumns)
        for cell in all where cell.startingColumn < numberOfColumns {
            let sides = cell.width(for: .padding, edge: .minX) + cell.width(for: .padding, edge: .maxX)
                + cell.width(for: .border, edge: .minX) + cell.width(for: .border, edge: .maxX) + inset * 2
            around[cell.startingColumn] = max(around[cell.startingColumn], sides)
        }
        var asked = needs
        if asked.count < numberOfColumns { asked += Array(repeating: Need(least: 0, most: 0), count: numberOfColumns - asked.count) }
        let texts = Self.widths(for: Array(asked.prefix(numberOfColumns)), room: width - around.reduce(0, +))
        for cell in all where cell.startingColumn < texts.count {
            cell.setContentWidth(texts[cell.startingColumn] + inset * 2, type: .absoluteValueType)
        }
    }

    /// The columns' text widths across `room`, in whole points that add up to it.
    static func widths(for needs: [Need], room: CGFloat) -> [CGFloat] {
        guard !needs.isEmpty else { return [] }
        // Laid out to be measured unwrapped, a table is given endless room: a bounded one shows all of it the same.
        let room = min(max(room, CGFloat(needs.count)), 100_000)
        let least = needs.map { max($0.least, 1) }
        let most = zip(needs, least).map { max($0.most, $1) }
        let leastTotal = least.reduce(0, +), mostTotal = most.reduce(0, +)
        var widths: [CGFloat]
        if leastTotal > room {
            // Too narrow for the widest words: the level the widest columns are cut to, what's left once every
            // column under it has its own, shared evenly.
            var left = room, count = CGFloat(needs.count), level = room / count
            for width in least.sorted() {
                guard width <= left / count else { level = left / count; break }
                left -= width
                count -= 1
            }
            widths = least.map { min($0, level) }
        } else if mostTotal > room {
            let spare = room - leastTotal
            let asks = zip(most, least).map { $0 - $1 }, asked = asks.reduce(0, +)
            widths = zip(least, asks).map { $0 + spare * $1 / asked }
        } else {
            let spare = room - mostTotal
            widths = most.map { $0 + spare * $0 / mostTotal }
        }
        // Whole points: the points rounding leaves over go to the columns that lost most to it.
        var whole = widths.map { floor($0) }
        var left = floor(room) - whole.reduce(0, +)
        for i in widths.indices.sorted(by: { widths[$0] - whole[$0] > widths[$1] - whole[$1] }) where left >= 1 {
            whole[i] += 1
            left -= 1
        }
        return whole
    }
}

/// A cell of a reply's table that draws its part of the table itself, so the table reads as one card: the head's
/// fill, a hairline round the table with continuous corners where the table's own corners are, and hairlines between
/// the cells. AppKit's borders can't round; and collapsed, they're centered on the cells' edges with the table moved
/// in by half a line yet still the container's whole width, so its right-hand line fell just past the text view's
/// edge and never showed.
///
/// Its borders only keep room for the lines, never collapsed: every cell a line's width at its left and top, a cell
/// on the table's right edge or bottom one there too. The table and all its lines then lie inside the container.
nonisolated final class AIReplyTableCell: NSTextTableBlock {
    /// The cell at `row` and `column`; `lastRow`: whether its row is the table's last.
    @MainActor convenience init(table: NSTextTable, row: Int, column: Int, lastRow: Bool) {
        self.init(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
        let line = Tokens.Metric.hairline
        setWidth(line, type: .absoluteValueType, for: .border, edge: .minX)
        setWidth(line, type: .absoluteValueType, for: .border, edge: .minY)
        setWidth(column == table.numberOfColumns - 1 ? line : 0, type: .absoluteValueType, for: .border, edge: .maxX)
        setWidth(lastRow ? line : 0, type: .absoluteValueType, for: .border, edge: .maxY)
        setBorderColor(Tokens.Color.separator)
    }

    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange,
                                 layoutManager: NSLayoutManager) {
        // Text is drawn on the main thread.
        nonisolated(unsafe) let cell = self
        MainActor.assumeIsolated { cell.draw(in: frameRect, view: controlView) }
    }

    /// Which of the table's own edges the cell is on.
    private struct Edges {
        var left, right, top, bottom: Bool
    }

    @MainActor private func draw(in frameRect: NSRect, view: NSView?) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let line = width(for: .border, edge: .minX)
        let edges = Edges(left: startingColumn == 0, right: width(for: .border, edge: .maxX) > 0,
                          top: startingRow == 0, bottom: width(for: .border, edge: .maxY) > 0)
        // The cell without the room kept round the table (the text system's y runs down the page), on the screen's
        // pixels: its neighbor rounds the edge they share the same way, so the two still meet.
        var cell = frameRect
        cell.origin.x += width(for: .margin, edge: .minX)
        cell.origin.y += width(for: .margin, edge: .minY)
        cell.size.width -= width(for: .margin, edge: .minX) + width(for: .margin, edge: .maxX)
        cell.size.height -= width(for: .margin, edge: .minY) + width(for: .margin, edge: .maxY)
        cell = view?.backingAlignedRect(cell, options: .alignAllEdgesNearest) ?? cell
        let shape = Self.outline(of: cell, edges: edges)
        let radius = Self.radius
        let ink = (borderColor(for: .minX) ?? Tokens.Color.separator).cgColor
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: cell)
        if let fill = backgroundColor {
            // Inside the lines: under one, it would show the line brighter there than elsewhere.
            context.saveGState()
            context.clip(to: NSRect(x: cell.minX + line, y: cell.minY + line, width: cell.width - line, height: cell.height - line))
            context.addPath(MaterialShape.rounded(shape.insetBy(dx: line, dy: line), radius: radius - line))
            context.setFillColor(fill.cgColor)
            context.fillPath()
            context.restoreGState()
        }
        // The table's own edge, the line all inside it.
        context.addPath(MaterialShape.rounded(shape.insetBy(dx: line / 2, dy: line / 2), radius: radius - line / 2))
        context.setStrokeColor(ink)
        context.setLineWidth(line)
        context.strokePath()
        // The lines between cells: at its top and its left, each stopping where another line is, so none crosses one.
        context.setFillColor(ink)
        if !edges.top {
            let start = edges.left ? line : 0, end = edges.right ? line : 0
            context.fill(NSRect(x: cell.minX + start, y: cell.minY, width: cell.width - start - end, height: line))
        }
        if !edges.left {
            context.fill(NSRect(x: cell.minX, y: cell.minY + line, width: line, height: cell.height - line - (edges.bottom ? line : 0)))
        }
    }

    /// The table's corners: a grouped card's.
    @MainActor private static var radius: CGFloat { Tokens.Radius.group }

    /// The table's outline as far as the cell can tell: the cell's own sides where they're the table's edges, run on
    /// past it where they aren't, far enough that the corners other cells hold fall outside it.
    @MainActor private static func outline(of cell: NSRect, edges: Edges) -> NSRect {
        let reach = radius * 2
        var shape = cell
        if !edges.left { shape.origin.x -= reach; shape.size.width += reach }
        if !edges.right { shape.size.width += reach }
        if !edges.top { shape.origin.y -= reach; shape.size.height += reach }
        if !edges.bottom { shape.size.height += reach }
        return shape
    }
}

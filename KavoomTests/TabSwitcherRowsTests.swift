import AppKit
import Testing
@testable import Kavoom

/// Control+Tab with pages from several spaces: a row a space (`TabSwitcher.spaceRows`).
struct TabSwitcherRowsTests {
    let here = UUID(), work = UUID(), home = UUID()

    /// Rows in the sidebar's order of spaces, whichever you're in; in a row, most recent first. The page you were just
    /// on stays among those shown, wherever it is, for a quick Control+Tab.
    @Test func aRowASpaceInTheSidebarsOrder() {
        // Most recent first: here, work, here, home, work, home. The sidebar lists home, here, work.
        let spaces = [here, work, here, home, work, home]
        let laid = TabSwitcher.spaceRows(spaces, current: here, sidebar: [home, here, work], perRow: 8, rows: 5)
        #expect(laid.kept == [0, 1, 2, 3, 4, 5])
        #expect(laid.rows == [[3, 5], [0, 2], [1, 4]])
        // The page before this one (the second most recent) is kept, in work's row.
        #expect(laid.rows[2].contains(1))
    }

    /// Rows hold at most so many, the most recent; with more spaces than rows, the one you're in and those you were in
    /// last are shown, still in the sidebar's order.
    @Test func rowsAndPagesAreCapped() {
        let spaces = [here, work, here, here, here, home]
        let laid = TabSwitcher.spaceRows(spaces, current: here, sidebar: [home, work, here], perRow: 2, rows: 2)
        // Here's two most recent and work's one; home's row doesn't fit. Work comes before here, as in the sidebar.
        #expect(laid.kept == [0, 1, 2])
        #expect(laid.rows == [[1], [0, 2]])
    }

    /// A space you're in with nothing recent: the others' rows only.
    @Test func noPagesHereNoRowForIt() {
        let laid = TabSwitcher.spaceRows([work, home, work], current: here, sidebar: [here, work, home], perRow: 8, rows: 5)
        #expect(laid.rows == [[0, 2], [1]])
    }

    /// Cards as big as usual when the longest row fits, narrower when it doesn't, smaller when the rows are too tall.
    @Test func cardsFitTheRows() {
        let full = Tokens.Metric.switcherThumbWidth
        #expect(TabSwitcher.rowCardWidth(longest: 2, rows: 2, room: NSSize(width: 2000, height: 2000), aspect: 0.6, chrome: 30, gap: 8) == full)
        let narrow = TabSwitcher.rowCardWidth(longest: 8, rows: 2, room: NSSize(width: 900, height: 2000), aspect: 0.6, chrome: 30, gap: 8)
        #expect(narrow < full && narrow * 8 + 7 * 8 <= 900)
        let low = TabSwitcher.rowCardWidth(longest: 3, rows: 5, room: NSSize(width: 2000, height: 800), aspect: 0.6, chrome: 30, gap: 8)
        #expect(low < full && 5 * (low * 0.6 + 30 + TabSwitcher.rowLabelHeight) + 4 * 8 <= 800.5)
        // Never smaller than a readable card, however low the room: the panel then keeps inside the window instead.
        let least = TabSwitcher.rowCardWidth(longest: 3, rows: 5, room: NSSize(width: 2000, height: 300), aspect: 0.6, chrome: 30, gap: 8)
        #expect(least >= Tokens.Metric.switcherThumbMinWidth * 0.6)
    }
}

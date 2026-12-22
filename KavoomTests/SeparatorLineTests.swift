import AppKit
import Testing
@testable import Kavoom

/// The line between the pinned tabs and today's stands on one whole row of the screen's pixels. Astride two, its edges
/// ran through the pixels' middles, and now and then the window server left it, or a part of it, out.
@MainActor struct SeparatorLineTests {
    @Test(arguments: [1, 1.1, 1.25, 1.5] as [CGFloat]) func theLineStandsOnWholePixels(scale: CGFloat) throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = try #require(window.contentView)
        content.setBoundsSize(NSSize(width: 240 / scale, height: 200 / scale))
        let row = SeparatorRowView(frame: NSRect(x: 0, y: 0, width: 240 / scale, height: Tokens.Sidebar.labelHeight))
        content.addSubview(row)
        row.needsLayout = true
        row.layoutSubtreeIfNeeded()
        let line = try #require(row.subviews.first { $0 is ColorView })
        let onScreen = line.convert(line.bounds, to: nil).applying(CGAffineTransform(scaleX: window.backingScaleFactor, y: window.backingScaleFactor))
        #expect(abs(onScreen.minY - onScreen.minY.rounded()) < 0.01, "\(onScreen)")
        #expect(abs(onScreen.height - 1) < 0.01, "\(onScreen)")
        #expect(line.frame.width > 0)
    }

    /// A folder's row, as a group's, takes no wash under the pointer or a press, with a color of its own or without.
    @Test func aFoldersRowTakesNoWash() {
        for tabGroup in [false, true] {
            for color in [nil, FolderColor(id: "red")] {
                let row = FolderRowView(frame: NSRect(x: 0, y: 0, width: 240, height: Tokens.Sidebar.rowHeight))
                row.configure(name: "Global Search", open: true, count: 5, color: color, tabGroup: tabGroup)
                row.isHovered = true
                #expect(row.layer?.backgroundColor == nil)
                row.isPressed = true
                #expect(row.layer?.backgroundColor == nil)
            }
        }
    }
}

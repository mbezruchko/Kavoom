import AppKit
import Testing
@testable import Kavoom

/// A download whose file is gone swipes off the list as a row in an iOS list does.
@MainActor
struct DownloadSwipeTests {
    private func row(missing: Bool = true) throws -> DownloadRowView {
        var url = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)/photo.jpg")
        if !missing {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
            try Data("here".utf8).write(to: url)
        }
        let row = DownloadRowView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        row.configure(DownloadItem.debugFinished("photo.jpg", at: url))
        row.layout()
        return row
    }

    /// A trackpad scroll as macOS sends it: point deltas, continuous, with the gesture's phase (`CGScrollPhase`), `ms`
    /// into the gesture (a trackpad sends one about every 8 ms).
    private func scroll(_ row: DownloadRowView, dx: Double = 0, dy: Double = 0, phase: Int64, ms: Double) {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
        cg.timestamp = CGEventTimestamp((1_000 + ms) * 1_000_000)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
        cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
        if let event = NSEvent(cgEvent: cg) { row.scrollWheel(with: event) }
    }

    private let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

    @Test func halfwayItStaysOpenAndAClickPutsItBack() throws {
        let row = try row()
        #expect(row.canSwipe)
        // Slowly, 80pt over a third of a second, then held.
        scroll(row, phase: began, ms: 0)
        for i in 1...8 { scroll(row, dx: -10, phase: changed, ms: Double(i) * 40) }
        scroll(row, phase: changed, ms: 420)
        scroll(row, phase: ended, ms: 520)
        #expect(row.isSwipedOpen)
        row.closeSwipe()
        #expect(!row.isSwipedOpen)
    }

    @Test func aLittleWaySpringsBack() throws {
        let row = try row()
        scroll(row, phase: began, ms: 0)
        for i in 1...4 { scroll(row, dx: -5, phase: changed, ms: Double(i) * 40) }
        scroll(row, phase: ended, ms: 260)
        #expect(!row.isSwipedOpen)
    }

    /// Short but quick, as a flick: it opens, as an iOS row does.
    @Test func aFlickOpensIt() throws {
        let row = try row()
        scroll(row, phase: began, ms: 0)
        for i in 1...4 { scroll(row, dx: -8, phase: changed, ms: Double(i) * 8) }
        scroll(row, phase: ended, ms: 40)
        #expect(row.isSwipedOpen)
    }

    @Test func farEnoughItGoes() async throws {
        let row = try row()
        var removed = false
        row.onRemove = { removed = true }
        scroll(row, phase: began, ms: 0)
        for i in 1...8 { scroll(row, dx: -30, phase: changed, ms: Double(i) * 16) }
        scroll(row, phase: ended, ms: 150)
        for _ in 0..<40 where !removed { try await Task.sleep(for: .milliseconds(25)) }
        #expect(removed)
    }

    @Test func upOrDownFirstIsAScroll() throws {
        let row = try row()
        scroll(row, phase: began, ms: 0)
        scroll(row, dx: -2, dy: 20, phase: changed, ms: 16)
        scroll(row, dx: -80, phase: changed, ms: 32)
        scroll(row, phase: ended, ms: 48)
        #expect(!row.isSwipedOpen)
    }

    @Test func aFileStillThereDoesntSwipe() throws {
        let row = try row(missing: false)
        #expect(!row.canSwipe)
        scroll(row, phase: began, ms: 0)
        scroll(row, dx: -80, phase: changed, ms: 16)
        scroll(row, phase: ended, ms: 32)
        #expect(!row.isSwipedOpen)
    }

    /// What moves aside is laid out as the row is: the name over what's said under it.
    @Test func theNameReadsAboveItsStatus() throws {
        let row = try row()
        func label(_ text: String) -> NSRect? {
            var found: NSView? = row
            var queue = [NSView](row.subviews)
            found = nil
            while let view = queue.first {
                queue.removeFirst()
                if let label = view as? NSTextField, label.stringValue == text { found = label; break }
                queue += view.subviews
            }
            return found.map { $0.convert($0.bounds, to: row) }
        }
        let name = try #require(label("photo.jpg")), status = try #require(label("Moved or deleted"))
        #expect(name.minY < status.minY)
    }

    /// Swiping adds Delete; a gone file fetched from the web still offers to download it again.
    @Test func aGoneFileStillDownloadsAgain() throws {
        let row = DownloadRowView(frame: NSRect(x: 0, y: 0, width: 300, height: 56))
        row.configure(DownloadItem.debugFinished("photo.jpg", at: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)/photo.jpg"),
                                                 from: URL(string: "https://example.com/photo.jpg")))
        #expect(row.canSwipe)
        #expect(row.actionButton.symbol == "arrow.down" && !row.actionButton.isHidden)
    }

    @Test func voiceOverOffersDeleteWhereASwipeWould() throws {
        #expect(try row().accessibilityCustomActions()?.contains { $0.name == SwipeDeleteButton.title } == true)
        #expect(try row(missing: false).accessibilityCustomActions()?.contains { $0.name == SwipeDeleteButton.title } != true)
    }
}

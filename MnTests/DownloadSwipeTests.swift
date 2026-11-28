import AppKit
import Testing
@testable import Mn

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

    /// A trackpad scroll as macOS sends it: point deltas, continuous, with the gesture's phase (`CGScrollPhase`).
    private func scroll(_ row: DownloadRowView, dx: Double = 0, dy: Double = 0, phase: Int64) {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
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
        scroll(row, phase: began)
        scroll(row, dx: -10, phase: changed)
        scroll(row, dx: -70, phase: changed)
        scroll(row, phase: ended)
        #expect(row.isSwipedOpen)
        row.closeSwipe()
        #expect(!row.isSwipedOpen)
    }

    @Test func aLittleWaySpringsBack() throws {
        let row = try row()
        scroll(row, phase: began)
        scroll(row, dx: -20, phase: changed)
        scroll(row, phase: ended)
        #expect(!row.isSwipedOpen)
    }

    @Test func farEnoughItGoes() async throws {
        let row = try row()
        var removed = false
        row.onRemove = { removed = true }
        scroll(row, phase: began)
        for _ in 0..<8 { scroll(row, dx: -30, phase: changed) }
        scroll(row, phase: ended)
        for _ in 0..<40 where !removed { try await Task.sleep(for: .milliseconds(25)) }
        #expect(removed)
    }

    @Test func upOrDownFirstIsAScroll() throws {
        let row = try row()
        scroll(row, phase: began)
        scroll(row, dx: -2, dy: 20, phase: changed)
        scroll(row, dx: -80, phase: changed)
        scroll(row, phase: ended)
        #expect(!row.isSwipedOpen)
    }

    @Test func aFileStillThereDoesntSwipe() throws {
        let row = try row(missing: false)
        #expect(!row.canSwipe)
        scroll(row, phase: began)
        scroll(row, dx: -80, phase: changed)
        scroll(row, phase: ended)
        #expect(!row.isSwipedOpen)
    }

    @Test func voiceOverOffersDeleteWhereASwipeWould() throws {
        #expect(try row().accessibilityCustomActions()?.contains { $0.name == SwipeDeleteButton.title } == true)
        #expect(try row(missing: false).accessibilityCustomActions()?.contains { $0.name == SwipeDeleteButton.title } != true)
    }
}

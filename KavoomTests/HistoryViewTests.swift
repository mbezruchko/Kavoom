import AppKit
import Foundation
import Testing
@testable import Kavoom

/// History over the pages, as Settings are: its days in the sidebar, named as people say them, newest first.
@MainActor
struct HistoryViewTests {
    /// Today and Yesterday by name, the rest of the past week by weekday, older days by their date, with the year once
    /// it isn't this one.
    @Test func daysAreNamedAsPeopleSayThem() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 11)))
        func day(_ offset: Int) throws -> Date { try #require(calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))) }
        let today = String(localized: "Today", comment: "History's day in the sidebar, and the title over its pages.")
        let yesterday = String(localized: "Yesterday", comment: "History's day in the sidebar, and the title over its pages.")
        #expect(HistoryView.name(of: try day(0), now: now, calendar: calendar) == today)
        #expect(HistoryView.name(of: try day(1), now: now, calendar: calendar) == yesterday)
        let weekday = HistoryView.name(of: try day(2), now: now, calendar: calendar)
        #expect(weekday != today && weekday != yesterday && !weekday.contains(where: \.isNumber))
        let older = HistoryView.name(of: try day(10), now: now, calendar: calendar)
        #expect(older.contains("22") && !older.contains("2026"))
        let lastYear = HistoryView.name(of: try day(400), now: now, calendar: calendar)
        #expect(lastYear.contains("2025"))
    }

    /// The days with pages, newest first, once each, however many pages each has.
    @Test func theStoreListsItsDaysNewestFirst() throws {
        let store = HistoryStore(path: ":memory:")
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let noon = try #require(calendar.date(byAdding: .hour, value: 12, to: today))
        let threeDaysAgo = try #require(calendar.date(byAdding: .day, value: -3, to: noon))
        store.recordVisit(url: URL(string: "https://example.com/a")!, title: "A", at: threeDaysAgo)
        store.recordVisit(url: URL(string: "https://example.com/b")!, title: "B", at: noon)
        store.recordVisit(url: URL(string: "https://example.com/c")!, title: "C", at: noon.addingTimeInterval(60))
        let days = store.days()
        #expect(days == [today, calendar.startOfDay(for: threeDaysAgo)])
    }

    /// The day at the top of History is lit in the sidebar, and a day chosen there is the one lit.
    @Test func theColumnLightsOneDay() throws {
        let column = HistorySidebarColumn()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let earlier = try #require(calendar.date(byAdding: .day, value: -5, to: today))
        column.show(days: [today, earlier])
        column.frame = NSRect(x: 0, y: 0, width: 240, height: 400)
        column.layoutSubtreeIfNeeded()
        var picked: Date?
        column.onPick = { picked = $0 }
        column.select(earlier.addingTimeInterval(3600), animated: false)
        #expect(column.selected == earlier)
        column.select(nil, animated: false)
        #expect(column.selected == nil)
        #expect(picked == nil)
        #expect(column.days == [today, earlier])
    }
}

import Foundation
import Testing
@testable import Kavoom

/// Dark pages On a Schedule: which hours are dark, spans past midnight, when it next changes, and the days the clocks
/// change for summer time.
struct DarkScheduleTests {
    private static let night = DarkSchedule(start: 21 * 60, end: 7 * 60)
    private static let office = DarkSchedule(start: 9 * 60, end: 17 * 60)

    private static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private static let berlin = calendar("Europe/Berlin")

    /// A time on Berlin's clock; `summer`, for the hour the clock goes through twice: the first time (summer time).
    private static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, second: Int = 0, summer: Bool? = nil,
                           in calendar: Calendar = berlin) -> Date {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let summer else { return calendar.date(from: parts)! }
        // Each of the two: the first is in summer time, an hour before the second.
        let first = calendar.nextDate(after: calendar.date(from: DateComponents(year: year, month: month, day: day))!, matching: DateComponents(hour: hour, minute: minute, second: second),
                                      matchingPolicy: .strict, repeatedTimePolicy: .first, direction: .forward)!
        return summer ? first : first.addingTimeInterval(3600)
    }

    private static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar("UTC").date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: Which hours

    @Test func darkFromTheStartUpToTheEnd() {
        let calendar = Self.berlin
        func dark(_ schedule: DarkSchedule, _ hour: Int, _ minute: Int, second: Int = 0) -> Bool {
            schedule.isDark(at: Self.at(2026, 6, 10, hour, minute, second: second), calendar: calendar)
        }
        #expect(!dark(Self.office, 8, 59, second: 59))
        #expect(dark(Self.office, 9, 0))
        #expect(dark(Self.office, 16, 59, second: 59))
        #expect(!dark(Self.office, 17, 0))
        #expect(!dark(Self.office, 23, 0))
        #expect(!dark(Self.office, 0, 0))
    }

    @Test func aSpanEndingBeforeItStartsRunsPastMidnight() {
        let calendar = Self.berlin
        func dark(_ hour: Int, _ minute: Int, second: Int = 0) -> Bool {
            Self.night.isDark(at: Self.at(2026, 6, 10, hour, minute, second: second), calendar: calendar)
        }
        #expect(!dark(20, 59, second: 59))
        #expect(dark(21, 0))
        #expect(dark(23, 59, second: 59))
        #expect(dark(0, 0))
        #expect(dark(6, 59, second: 59))
        #expect(!dark(7, 0))
        #expect(!dark(12, 0))
    }

    @Test func theSameStartAndEndAreNeverDark() {
        let same = DarkSchedule(start: 7 * 60, end: 7 * 60)
        #expect(!(0..<(24 * 60)).contains { same.contains(minute: $0) })
        #expect(same.nextChange(after: Self.at(2026, 6, 10, 12, 0), calendar: Self.berlin) == nil)
    }

    /// The hours are the clock's, in its own time zone: 21:00 in Berlin is 21:00 on a Mac in New York too.
    @Test func theHoursAreTheClocksWhereverTheMacIs() {
        let moment = Self.utc(2026, 6, 10, 2, 0)
        // 04:00 in Berlin, 22:00 the day before in New York, 11:00 in Tokyo.
        #expect(Self.night.isDark(at: moment, calendar: Self.calendar("Europe/Berlin")))
        #expect(Self.night.isDark(at: moment, calendar: Self.calendar("America/New_York")))
        #expect(!Self.night.isDark(at: moment, calendar: Self.calendar("Asia/Tokyo")))
    }

    // MARK: The next change

    @Test func theNextChangeIsTheNextStartOrEnd() {
        let calendar = Self.berlin
        func next(after date: Date) -> Date? { Self.night.nextChange(after: date, calendar: calendar) }
        #expect(next(after: Self.at(2026, 6, 10, 12, 0)) == Self.at(2026, 6, 10, 21, 0))
        #expect(next(after: Self.at(2026, 6, 10, 20, 59, second: 59)) == Self.at(2026, 6, 10, 21, 0))
        #expect(next(after: Self.at(2026, 6, 10, 21, 0)) == Self.at(2026, 6, 11, 7, 0))
        #expect(next(after: Self.at(2026, 6, 10, 23, 30)) == Self.at(2026, 6, 11, 7, 0))
        #expect(next(after: Self.at(2026, 6, 11, 0, 30)) == Self.at(2026, 6, 11, 7, 0))
        #expect(next(after: Self.at(2026, 6, 11, 7, 0)) == Self.at(2026, 6, 11, 21, 0))
        #expect(Self.office.nextChange(after: Self.at(2026, 6, 10, 18, 0), calendar: calendar) == Self.at(2026, 6, 11, 9, 0))
    }

    /// Followed from change to change, it goes dark and light in turn, each change at a start or an end.
    @Test func changesComeInTurn() throws {
        let calendar = Self.berlin
        var date = Self.at(2026, 6, 10, 12, 0)
        var dark = Self.night.isDark(at: date, calendar: calendar)
        for _ in 0..<10 {
            let next = try #require(Self.night.nextChange(after: date, calendar: calendar))
            #expect(next > date)
            #expect(Self.night.isDark(at: next, calendar: calendar) == !dark)
            #expect(Self.night.isDark(at: next.addingTimeInterval(-1), calendar: calendar) == dark)
            #expect([21 * 60, 7 * 60].contains(DarkSchedule.minute(of: next, in: calendar)))
            date = next
            dark.toggle()
        }
    }

    // MARK: Days the clocks change

    /// 29 March 2026 in Berlin: 2:00 becomes 3:00, so that night is an hour shorter.
    @Test func theNightTheClocksGoForward() {
        let calendar = Self.berlin
        let evening = Self.at(2026, 3, 28, 22, 0)
        let morning = Self.at(2026, 3, 29, 7, 0)
        #expect(Self.night.nextChange(after: evening, calendar: calendar) == morning)
        #expect(morning.timeIntervalSince(evening) == 8 * 3600)
        // A start the clock skips comes as it goes past: 3:00, an hour after 1:00.
        let skipped = DarkSchedule(start: 2 * 60 + 30, end: 7 * 60)
        let one = Self.at(2026, 3, 29, 1, 0)
        let start = skipped.nextChange(after: one, calendar: calendar)
        #expect(start == Self.utc(2026, 3, 29, 1, 0))
        #expect(start.map { DarkSchedule.minute(of: $0, in: calendar) } == 3 * 60)
        #expect(start.map { skipped.isDark(at: $0, calendar: calendar) } == true)
        #expect(!skipped.isDark(at: one, calendar: calendar))
        // An end it skips, the same.
        let late = DarkSchedule(start: 22 * 60, end: 2 * 60 + 30)
        #expect(late.nextChange(after: Self.at(2026, 3, 29, 1, 0), calendar: calendar) == Self.utc(2026, 3, 29, 1, 0))
        #expect(!late.isDark(at: Self.utc(2026, 3, 29, 1, 0), calendar: calendar))
    }

    /// Hours inside the one the clock skips aren't there that night: nothing changes, and the next change is the
    /// next night's start, not none (which would leave no timer for every night after).
    @Test func aSpanTheClockSkipsWholeComesTheNightAfter() throws {
        let calendar = Self.berlin
        let noon = Self.at(2026, 3, 28, 12, 0)
        for (start, end) in [(2 * 60, 2 * 60 + 30), (2 * 60 + 30, 3 * 60), (2 * 60, 3 * 60)] {
            let skipped = DarkSchedule(start: start, end: end)
            let next = try #require(skipped.nextChange(after: noon, calendar: calendar), "\(start) to \(end)")
            #expect(next == Self.at(2026, 3, 30, start / 60, start % 60), "\(start) to \(end)")
            #expect(skipped.isDark(at: next, calendar: calendar))
            // Asked in the skipped night itself, the same.
            #expect(skipped.nextChange(after: Self.at(2026, 3, 29, 1, 0), calendar: calendar) == next)
            #expect(skipped.nextChange(after: Self.utc(2026, 3, 29, 1, 0), calendar: calendar) == next)
            #expect(skipped.nextChange(after: next, calendar: calendar) == Self.at(2026, 3, 30, end / 60, end % 60))
        }
        // New York's clocks go forward on 8 March 2026.
        let newYork = Self.calendar("America/New_York")
        let short = DarkSchedule(start: 2 * 60, end: 2 * 60 + 30)
        let next = short.nextChange(after: Self.at(2026, 3, 7, 12, 0, in: newYork), calendar: newYork)
        #expect(next == Self.at(2026, 3, 9, 2, 0, in: newYork))
    }

    /// 25 October 2026 in Berlin: 3:00 becomes 2:00 again, so that night is an hour longer, and 2:00 to 3:00 comes twice.
    @Test func theNightTheClocksGoBack() throws {
        let calendar = Self.berlin
        let evening = Self.at(2026, 10, 24, 22, 0)
        let morning = Self.at(2026, 10, 25, 7, 0)
        #expect(Self.night.nextChange(after: evening, calendar: calendar) == morning)
        #expect(morning.timeIntervalSince(evening) == 10 * 3600)
        // An end in the hour that comes twice: light at its first 2:30, dark again as the clock goes back to 2:00,
        // light at the second 2:30, as the clock reads each time.
        let late = DarkSchedule(start: 21 * 60, end: 2 * 60 + 30)
        var date = Self.at(2026, 10, 25, 0, 0)
        #expect(late.isDark(at: date, calendar: calendar))
        let expected: [(Date, Bool)] = [(Self.utc(2026, 10, 25, 0, 30), false), (Self.utc(2026, 10, 25, 1, 0), true),
                                        (Self.utc(2026, 10, 25, 1, 30), false), (Self.at(2026, 10, 25, 21, 0), true)]
        for (when, dark) in expected {
            let next = try #require(late.nextChange(after: date, calendar: calendar))
            #expect(next == when)
            #expect(late.isDark(at: next, calendar: calendar) == dark)
            date = next
        }
        #expect(Self.at(2026, 10, 25, 2, 30, summer: true) == Self.utc(2026, 10, 25, 0, 30))
        #expect(Self.at(2026, 10, 25, 2, 30, summer: false) == Self.utc(2026, 10, 25, 1, 30))
    }

    /// A start in the hour that comes twice: dark from its first 2:30, light again as the clock goes back to 2:00,
    /// and dark from the second 2:30 on, as the clock reads each time.
    @Test func aStartInTheHourThatComesTwice() {
        let calendar = Self.berlin
        let early = DarkSchedule(start: 2 * 60 + 30, end: 6 * 60)
        #expect(early.nextChange(after: Self.at(2026, 10, 25, 1, 0), calendar: calendar) == Self.utc(2026, 10, 25, 0, 30))
        // Back at 2:00 by the clock, before its start: light for the half hour till the second 2:30.
        let back = Self.utc(2026, 10, 25, 1, 0)
        #expect(early.nextChange(after: Self.utc(2026, 10, 25, 0, 30), calendar: calendar) == back)
        #expect(!early.isDark(at: back, calendar: calendar))
        #expect(early.nextChange(after: back, calendar: calendar) == Self.utc(2026, 10, 25, 1, 30))
        #expect(early.nextChange(after: Self.utc(2026, 10, 25, 1, 30), calendar: calendar) == Self.at(2026, 10, 25, 6, 0))
    }

    // MARK: Settings

    @Test func itsMenusOfferEveryHalfHour() {
        #expect(DarkSchedule.steps.count == 48)
        #expect(DarkSchedule.steps.first == 0 && DarkSchedule.steps.last == 23 * 60 + 30)
        #expect(DarkSchedule.choices(with: 21 * 60) == DarkSchedule.steps)
        // A time set between them is offered in its place.
        let odd = DarkSchedule.choices(with: 21 * 60 + 7)
        #expect(odd.count == 49)
        #expect(odd == odd.sorted())
        #expect(odd.firstIndex(of: 21 * 60 + 7) == odd.firstIndex(of: 21 * 60)! + 1)
        #expect(DarkSchedule.standard == Self.night)
    }

    /// Times are written as the Mac writes them in your language, 12- or 24-hour as it has it.
    @Test func timesAreWrittenTheWayTheMacWritesThem() {
        let calendar = Self.calendar("UTC")
        let english = DarkSchedule.title(21 * 60, calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(english.contains("9:00") && english.contains("PM"))
        let german = DarkSchedule.title(7 * 60 + 30, calendar: calendar, locale: Locale(identifier: "de_DE"))
        #expect(german.hasSuffix("7:30") && !german.contains("AM"))
        #expect(DarkSchedule.title(21 * 60, calendar: calendar, locale: Locale(identifier: "de_DE")) == "21:00")
        #expect(DarkSchedule.title(21 * 60, calendar: calendar, locale: Locale(identifier: "ru_RU")) == "21:00")
    }
}

/// On a Schedule as Settings and the shortcut use it: what's kept, what it does to pages now, and Settings' rows.
@MainActor
@Suite(.serialized)
struct DarkScheduleSettingTests {
    /// A minute of the day on this Mac's clock, `by` minutes from now.
    private static func minute(_ by: Int) -> Int {
        let now = DarkSchedule.minute(of: Date(), in: .autoupdatingCurrent)
        return ((now + by) % (24 * 60) + 24 * 60) % (24 * 60)
    }

    /// Dark for all but the minute before this one, so it's dark however long the test takes.
    private static var darkNow: DarkSchedule { DarkSchedule(start: minute(0), end: minute(-1)) }
    /// Light until an hour from now.
    private static var lightNow: DarkSchedule { DarkSchedule(start: minute(60), end: minute(120)) }

    private func withDefaults(_ body: () throws -> Void) rethrows {
        let name = "DarkScheduleTests-\(UUID().uuidString)"
        let saved = DarkPages.defaults
        DarkPages.defaults = UserDefaults(suiteName: name)!
        defer {
            DarkPages.defaults.removePersistentDomain(forName: name)
            DarkPages.defaults = saved
            // The app's own choices again, and no timer of the test's left behind.
            DarkPages.followSchedule()
            DarkPages.refreshAll()
        }
        try body()
    }

    @Test func itsHoursAreKeptAndStartAsNineToSeven() {
        withDefaults {
            #expect(DarkPages.schedule == DarkSchedule.standard)
            DarkPages.schedule = DarkSchedule(start: 22 * 60 + 30, end: 6 * 60)
            #expect(DarkPages.schedule == DarkSchedule(start: 22 * 60 + 30, end: 6 * 60))
            DarkPages.schedule.end = 8 * 60
            #expect(DarkPages.schedule == DarkSchedule(start: 22 * 60 + 30, end: 8 * 60))
        }
    }

    @Test func pagesAreDarkInItsHoursOnly() {
        withDefaults {
            let url = URL(string: "https://example.com/")
            DarkPages.schedule = Self.darkNow
            DarkPages.mode = .scheduled
            #expect(DarkPages.scheduleIsDark && DarkPages.isOn && DarkPages.wants(url))
            // A site turned off stays off.
            DarkPages.setChoice(false, for: url)
            #expect(!DarkPages.wants(url))
            DarkPages.setChoice(nil, for: url)
            // New hours that leave now out of them turn pages back at once.
            DarkPages.schedule = Self.lightNow
            #expect(!DarkPages.scheduleIsDark && !DarkPages.isOn && !DarkPages.wants(url))
        }
    }

    /// ⇧⌘D ends the schedule, as choosing another setting does, and brings it back inside its hours.
    @Test func theShortcutEndsItAndBringsItBack() {
        withDefaults {
            DarkPages.schedule = Self.darkNow
            DarkPages.mode = .scheduled
            DarkPages.toggle()
            #expect(DarkPages.mode == .off)
            DarkPages.toggle()
            #expect(DarkPages.mode == .scheduled)
            // Outside its hours it draws nothing dark: the shortcut makes pages dark now, and the schedule ends.
            DarkPages.schedule = Self.lightNow
            DarkPages.toggle()
            #expect(DarkPages.mode == .always)
        }
    }

    /// Pressed as the schedule's time comes, before its timer has changed the pages, ⇧⌘D undoes what the pages
    /// show, not what the clock has just started saying: dark pages go light, light ones go dark.
    @Test func theShortcutUndoesWhatPagesShowBeforeTheTimerComes() {
        /// New hours written where they're kept without telling dark pages, as the clock passing them would be
        /// before the timer goes off.
        func clockMovesOn(to schedule: DarkSchedule) {
            DarkPages.defaults.set(schedule.start, forKey: "DarkPagesScheduleStart")
            DarkPages.defaults.set(schedule.end, forKey: "DarkPagesScheduleEnd")
        }
        withDefaults {
            DarkPages.schedule = Self.darkNow
            DarkPages.mode = .scheduled
            #expect(DarkPages.isOn)
            clockMovesOn(to: Self.lightNow)
            DarkPages.toggle()
            #expect(DarkPages.mode == .off)
            #expect(!DarkPages.isOn)
        }
        withDefaults {
            DarkPages.schedule = Self.lightNow
            DarkPages.mode = .scheduled
            #expect(!DarkPages.isOn)
            clockMovesOn(to: Self.darkNow)
            DarkPages.toggle()
            #expect(DarkPages.mode == .always)
            #expect(DarkPages.isOn)
        }
    }

    /// Its hours show under Dark pages only while it's On a Schedule, and "schedule" finds the setting.
    @Test func settingsShowsItsHoursOnlyWhenChosen() {
        withDefaults {
            DarkPages.mode = .scheduled
            let settings = SettingsView(pane: .appearance)
            settings.debugFind("dark")
            #expect(settings.debugFound.contains("Dark from") && settings.debugFound.contains("Dark until"))
            settings.debugFind("schedule")
            #expect(settings.debugFound.contains("Dark pages"))
            DarkPages.mode = .always
            settings.debugFind("dark")
            #expect(settings.debugFound.contains("Dark pages") && settings.debugFound.contains("Pure black backgrounds"))
            #expect(!settings.debugFound.contains("Dark from") && !settings.debugFound.contains("Dark until"))
        }
    }
}

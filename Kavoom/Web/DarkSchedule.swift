import AppKit

/// Settings › Appearance › Dark pages › On a Schedule: websites drawn dark between two times of day, the way Night
/// Shift warms the screen, from 9:00 PM to 7:00 AM say.
///
/// The times are the Mac's clock, in its time zone. Pages are dark while the clock shows a time from the start up to
/// the end; an end before the start runs past midnight into the next morning. A start and an end the same make no
/// span, and pages aren't darkened. On a day the clocks change it keeps to what the clock shows: a time the clock
/// skips (2:30 when 2:00 becomes 3:00) comes as the clock goes past it, and an hour the clock goes through twice is
/// dark or not each time as its times are.
nonisolated struct DarkSchedule: Equatable {
    /// When pages go dark, and when they go back, in minutes after midnight (0 up to 24 × 60).
    var start: Int
    var end: Int

    /// What it starts as: 9:00 PM to 7:00 AM.
    static let standard = DarkSchedule(start: 21 * 60, end: 7 * 60)

    /// The minute of the day `date` falls on, as `calendar`'s clock shows it.
    static func minute(of date: Date, in calendar: Calendar) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    /// Whether a minute of the day is inside the span.
    func contains(minute: Int) -> Bool {
        if start == end { return false }
        return start < end ? minute >= start && minute < end : minute >= start || minute < end
    }

    /// Whether pages are dark at `date`.
    func isDark(at date: Date, calendar: Calendar) -> Bool { contains(minute: Self.minute(of: date, in: calendar)) }

    /// When pages next go dark or light after `date`; nil when they never do (no span). That's when the clock next
    /// reaches the start or the end, or one of the clocks' changes for summer time takes it into the span or out
    /// of it. A time the clock goes through twice is looked for both times.
    ///
    /// Those times are gone through in turn until one changes it. Most often the first does; a span the clock skips
    /// whole (2:00 to 2:30 the night 2:00 becomes 3:00) changes nothing that night, and the change is the next
    /// night's start.
    func nextChange(after date: Date, calendar: Calendar) -> Date? {
        guard start != end else { return nil }
        let now = isDark(at: date, calendar: calendar)
        var from = date
        // A night has at most five such times, and the clocks never change two nights running: twelve is plenty.
        for _ in 0..<12 {
            guard let time = nextTurn(after: from, calendar: calendar) else { return nil }
            if isDark(at: time, calendar: calendar) != now { return time }
            from = time
        }
        return nil
    }

    /// The first time after `date` the clock could take it into the span or out of it: the start or the end coming
    /// (either time, in an hour the clock goes through twice), or a change for summer time.
    private func nextTurn(after date: Date, calendar: Calendar) -> Date? {
        var times: [Date] = []
        for minute in [start, end] {
            let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
            for repeated in [Calendar.RepeatedTimePolicy.first, .last] {
                if let next = calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime, repeatedTimePolicy: repeated, direction: .forward) {
                    times.append(next)
                }
            }
        }
        if let shift = calendar.timeZone.nextDaylightSavingTimeTransition(after: date) { times.append(shift) }
        return times.filter { $0 > date }.min()
    }

    // MARK: Settings

    /// The times its menus in Settings offer: every half hour.
    static let steps = Array(stride(from: 0, to: 24 * 60, by: 30))

    /// The times a menu offers, with `chosen` among them in its place when it's set between the half hours.
    static func choices(with chosen: Int) -> [Int] { steps.contains(chosen) ? steps : (steps + [chosen]).sorted() }

    /// A minute of the day as the Mac writes a time, in the language and the 12- or 24-hour clock you have.
    static func title(_ minute: Int, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        // Any day will do, one the clocks don't change on.
        let day = DateComponents(year: 2001, month: 1, day: 1, hour: minute / 60, minute: minute % 60)
        guard let date = calendar.date(from: day) else { return "" }
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }
}

extension DarkPages {
    private static let scheduleStartKey = "DarkPagesScheduleStart"
    private static let scheduleEndKey = "DarkPagesScheduleEnd"

    /// On a Schedule's hours, kept whatever the setting is, for when it's chosen.
    static var schedule: DarkSchedule {
        get {
            func minute(_ key: String, or standard: Int) -> Int {
                (defaults.object(forKey: key) as? Int).map { min(max($0, 0), 24 * 60 - 1) } ?? standard
            }
            return DarkSchedule(start: minute(scheduleStartKey, or: DarkSchedule.standard.start), end: minute(scheduleEndKey, or: DarkSchedule.standard.end))
        }
        set {
            defaults.set(newValue.start, forKey: scheduleStartKey)
            defaults.set(newValue.end, forKey: scheduleEndKey)
            let was = scheduleIsDark
            followSchedule()
            // New hours that take now into the span or out of it change the pages, as the setting does.
            if mode == .scheduled, scheduleIsDark != was { refreshAll() } else { changed.send() }
        }
    }

    /// Whether the schedule has pages dark now. Read off the clock when it's first asked (at launch, by the first
    /// page), then again at each of its changes, as the Mac wakes, and as its clock or time zone changes
    /// (`followSchedule`). It's kept rather than read each time, so every page goes over at once, in one cross-fade.
    private(set) static var scheduleIsDark = schedule.isDark(at: Date(), calendar: .autoupdatingCurrent)
    /// Goes off at the schedule's next change while it's what dark pages follow.
    private static var scheduleTimer: DispatchSourceTimer?
    private static var scheduleWatch: [NSObjectProtocol] = []

    /// Reads the schedule off the clock again, and, while dark pages follow it, sets the timer for its next change.
    /// The setting or the hours changing call it before they draw the pages again.
    static func followSchedule() {
        let now = Date(), calendar = Calendar.autoupdatingCurrent
        let schedule = schedule
        scheduleIsDark = schedule.isDark(at: now, calendar: calendar)
        scheduleTimer?.cancel()
        scheduleTimer = nil
        guard mode == .scheduled, let next = schedule.nextChange(after: now, calendar: calendar) else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // By the clock on the wall: one set by how long the Mac has been awake would come late after it slept. A
        // second's leeway of its own: `asyncAfter` allows a tenth of the wait, a whole minute for one hours away.
        timer.schedule(wallDeadline: .now() + max(0, next.timeIntervalSince(now)), leeway: .seconds(1))
        timer.setEventHandler { MainActor.assumeIsolated { scheduleTick() } }
        timer.resume()
        scheduleTimer = timer
        debugLog("darkpages schedule \(scheduleIsDark ? "dark" : "light") until \(next)")
    }

    /// The schedule's time came, the Mac woke, or its clock or time zone changed: pages go dark or light where the
    /// schedule now says so, cross-fading as the setting changing does (`refreshAll`, `AppearanceCrossfade`).
    private static func scheduleTick() {
        let was = scheduleIsDark
        followSchedule()
        if mode == .scheduled, scheduleIsDark != was { refreshAll() }
    }

    /// From launch on: the schedule is followed while Kavoom is open, and found right again after the Mac sleeps or
    /// its clock or time zone is changed, which a timer alone wouldn't see.
    static func watchSchedule() {
        guard scheduleWatch.isEmpty else { return }
        let tick: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { scheduleTick() } }
        scheduleWatch = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: tick),
            NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: tick),
            NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    NSTimeZone.resetSystemTimeZone()
                    scheduleTick()
                }
            },
        ]
        // Pages restored before now read the schedule as they opened: any its time has come for since follow.
        scheduleTick()
    }
}

import Foundation
import WebKit
import Testing
@testable import Kavoom

/// A background tab sleeps only once it's been out of sight a long while, sooner only when lots are awake or the Mac is
/// short of memory, and never with something you typed in it. A page that stops says why.
struct TabSleepTests {
    private let minute: TimeInterval = 60

    private func tab(_ unseen: TimeInterval, mustStay: Bool = false, typed: Bool = false) -> TabSleep.Candidate {
        TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: mustStay, hasTypedText: typed)
    }

    @Test func aTabOutOfSightAFewSecondsWithNothingGoingOnIsHeldStill() {
        let idle = tab(20)
        #expect(TabSleep.freezers([idle, tab(5)]) == [idle.id])
        // Typed text stays as it was in a page held still.
        let typed = tab(20, typed: true)
        #expect(TabSleep.freezers([typed]) == [typed.id])
        // A page still sending or saving something waits until it's done.
        let fetching = TabSleep.Candidate(id: UUID(), unseen: 20, mustStay: false, hasTypedText: false, isBusy: true)
        #expect(TabSleep.freezers([fetching]).isEmpty)
    }

    @Test func tabsSleepAfterTheChosenTime() {
        let quarter = tab(16 * minute), hour = tab(61 * minute)
        #expect(TabSleep.sleepers([quarter, hour], awake: 3, memory: .normal, idle: 15 * minute) == [hour.id, quarter.id])
        #expect(TabSleep.sleepers([quarter, hour], awake: 3, memory: .normal, idle: 60 * minute) == [hour.id])
        // Only when memory is short: never for being unseen long or many awake, but still for memory.
        let many = (0..<25).map { _ in tab(5 * 60 * minute) }
        #expect(TabSleep.sleepers(many, awake: 25, memory: .normal, idle: nil).isEmpty)
        #expect(TabSleep.sleepers([hour], awake: 3, memory: .low, idle: nil) == [hour.id])
    }

    @Test func onlyAnOrdinaryTabWithNothingGoingOnIsHeldStill() {
        let unseen = 30 * minute
        let kept: [TabSleep.Candidate] = [
            tab(unseen, mustStay: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, isFavorite: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, isPinned: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, keptAwake: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, isLoading: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, isFrozen: true),
            TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: false, inWindow: true),
        ]
        #expect(TabSleep.freezers(kept).isEmpty)
    }

    @Test func aTabHeldStillStillSleepsAfterAnHour() {
        let held = TabSleep.Candidate(id: UUID(), unseen: 61 * minute, mustStay: false, hasTypedText: false, isFrozen: true)
        #expect(TabSleep.sleepers([held], awake: 2, memory: .normal) == [held.id])
    }

    @Test func aTabUnseenForLessThanAnHourStaysAwake() {
        // Fifteen minutes put it to sleep before: a forum you went back to was loading again every time.
        #expect(TabSleep.sleepers([tab(16 * minute), tab(59 * minute)], awake: 3, memory: .normal).isEmpty)
    }

    @Test func aTabUnseenForAnHourSleeps() {
        let old = tab(61 * minute)
        #expect(TabSleep.sleepers([old, tab(10 * minute)], awake: 3, memory: .normal) == [old.id])
    }

    @Test func manyAwakeSleepsTheLongestUnseenUntilBackToTheCrowd() {
        let tabs = (0..<24).map { tab(TimeInterval(16 + $0) * minute) }
        let slept = TabSleep.sleepers(tabs, awake: 24, memory: .normal)
        // Down to 20 awake, oldest first.
        #expect(slept == tabs.sorted { $0.unseen > $1.unseen }.prefix(4).map(\.id))
    }

    @Test func manyAwakeStillLeavesOnesYouJustLeft() {
        let tabs = (0..<30).map { _ in tab(10 * minute) }
        #expect(TabSleep.sleepers(tabs, awake: 30, memory: .normal).isEmpty)
    }

    @Test func lowOnMemorySleepsTabsUnseenForFiveMinutes() {
        let away = tab(6 * minute), recent = tab(2 * minute)
        #expect(TabSleep.sleepers([away, recent], awake: 3, memory: .low) == [away.id])
    }

    @Test func typedTextAndTabsInUseNeverSleep() {
        let tabs = [tab(5 * 60 * minute, typed: true), tab(5 * 60 * minute, mustStay: true)]
        #expect(TabSleep.sleepers(tabs, awake: 40, memory: .low).isEmpty)
    }

    @Test func aPageOnItsWayIsLetArriveFirst() {
        // Sleeping a tab mid-redirect after wake crashed WebKit committing the new page (#305).
        var loading = tab(5 * 60 * minute)
        loading.isLoading = true
        let other = tab(5 * 60 * minute)
        #expect(TabSleep.sleepers([loading, other], awake: 40, memory: .critical) == [other.id])
    }

    private func favorite(_ unseen: TimeInterval, typed: Bool = false, pinned: Bool = false) -> TabSleep.Candidate {
        TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: typed, isFavorite: !pinned, isPinned: pinned)
    }

    @Test func aFavoriteOrPinnedPageUnseenForAnHourSleepsAsAnyTab() {
        let fav = favorite(61 * minute), pinned = favorite(61 * minute, pinned: true)
        #expect(Set(TabSleep.sleepers([fav, pinned, favorite(30 * minute)], awake: 3, memory: .normal)) == [fav.id, pinned.id])
    }

    @Test func withManyAwakeFavoritesGoOnlyOnceOtherTabsHaveGone() {
        // 22 awake: two must go. The favorite is the longest unseen, yet the two others go first.
        let fav = favorite(50 * minute)
        let others = [tab(20 * minute), tab(25 * minute)]
        #expect(Set(TabSleep.sleepers([fav] + others, awake: 22, memory: .normal)) == Set(others.map(\.id)))
        // 23 awake: the favorite is the third to go.
        #expect(TabSleep.sleepers([fav] + others, awake: 23, memory: .normal).last == fav.id)
    }

    @Test func aFavoriteStaysAwakeOnMacOSFirstMemoryWarningWhileOtherTabsCanSleep() {
        // macOS warns often in everyday use: one warning put every favorite left five minutes ago to sleep at once.
        let fav = favorite(30 * minute)
        let other = tab(30 * minute)
        #expect(TabSleep.sleepers([fav, other], awake: 3, memory: .low) == [other.id])
    }

    @Test func onAMemoryWarningWithNothingElseLeftOneFavoriteSleepsAtATime() {
        let older = favorite(40 * minute), newer = favorite(30 * minute, pinned: true)
        #expect(TabSleep.sleepers([newer, older], awake: 3, memory: .low) == [older.id])
    }

    @Test func whenMemoryIsCriticalFavoritesSleepAfterTheOthers() {
        let away = favorite(30 * minute)
        let recent = favorite(2 * minute)
        let typed = favorite(30 * minute, typed: true)
        let other = tab(10 * minute)
        #expect(TabSleep.sleepers([away, recent, typed, other], awake: 4, memory: .critical) == [other.id, away.id])
    }

    // MARK: A site kept awake (#91)

    private func kept(_ unseen: TimeInterval, favorite: Bool = false, typed: Bool = false) -> TabSleep.Candidate {
        TabSleep.Candidate(id: UUID(), unseen: unseen, mustStay: false, hasTypedText: typed, isFavorite: favorite, keptAwake: true)
    }

    @Test func aSiteKeptAwakeNeverSleepsForBeingIdleOrOneOfMany() {
        let tabs = (0..<30).map { kept(TimeInterval(2 + $0) * 60 * minute) }
        #expect(TabSleep.sleepers(tabs, awake: 40, memory: .normal).isEmpty)
        #expect(TabSleep.sleepers([kept(5 * 60 * minute, favorite: true)], awake: 40, memory: .normal).isEmpty)
    }

    @Test func aSiteKeptAwakeStaysAwakeOnMacOSFirstMemoryWarning() {
        let awake = kept(30 * minute), other = tab(30 * minute)
        #expect(TabSleep.sleepers([awake, other], awake: 3, memory: .low) == [other.id])
    }

    @Test func atCriticalMemoryASiteKeptAwakeWaitsForEverythingElse() {
        let awake = kept(3 * 60 * minute), other = tab(30 * minute)
        let favorite = TabSleep.Candidate(id: UUID(), unseen: 30 * minute, mustStay: false, hasTypedText: false, isFavorite: true)
        // Others first, then favorites, however much longer the kept one has been unseen.
        #expect(TabSleep.sleepers([awake, other, favorite], awake: 3, memory: .critical) == [other.id, favorite.id])
    }

    @Test func atCriticalMemoryASiteKeptAwakeGoesOneAtATimeLongestUnseenFirst() {
        let older = kept(2 * 60 * minute), newer = kept(60 * minute, favorite: true)
        let recent = kept(2 * minute), typed = kept(3 * 60 * minute, typed: true)
        let onScreen = TabSleep.Candidate(id: UUID(), unseen: 4 * 60 * minute, mustStay: true, hasTypedText: false, keptAwake: true)
        let tabs = [newer, recent, typed, older, onScreen]
        #expect(TabSleep.sleepers(tabs, awake: 5, memory: .critical) == [older.id])
        #expect(TabSleep.sleepers(tabs.filter { $0.id != older.id }, awake: 4, memory: .critical) == [newer.id])
        // Left a moment ago, typed in or on screen: stays, as for any tab.
        #expect(TabSleep.sleepers([recent, typed, onScreen], awake: 3, memory: .critical).isEmpty)
    }

    @Test func aBusyTabKeptAwakeIsOnlyPointedOut() {
        #expect(!EnergyWatch.staysAwake(extensionPage: false, playing: false, inUse: false, notifies: false, favorite: false, keptAwake: false, typed: false))
        #expect(EnergyWatch.staysAwake(extensionPage: false, playing: false, inUse: false, notifies: false, favorite: false, keptAwake: true, typed: false))
        #expect(EnergyWatch.staysAwake(extensionPage: false, playing: false, inUse: false, notifies: false, favorite: true, keptAwake: false, typed: false))
    }

    @Test func webKitReasonsAreToldApart() {
        #expect(PageStop(webKitReason: 0, lowOnMemoryAgo: nil) == .pageMemory)
        #expect(PageStop(webKitReason: 1, lowOnMemoryAgo: nil) == .processor)
        #expect(PageStop(webKitReason: 3, lowOnMemoryAgo: nil) == .crash)
        // The public callback, with no reason.
        #expect(PageStop(webKitReason: nil, lowOnMemoryAgo: nil) == .crash)
        // A reason a later WebKit adds is a crash, as WebKit's own mapping does.
        #expect(PageStop(webKitReason: 9, lowOnMemoryAgo: nil) == .crash)
    }

    @Test func aCrashWhileTheMacIsShortOfMemoryIsPutDownToIt() {
        #expect(PageStop(webKitReason: 3, lowOnMemoryAgo: 30) == .macMemory)
        #expect(PageStop(webKitReason: nil, lowOnMemoryAgo: 30) == .macMemory)
        #expect(PageStop(webKitReason: 3, lowOnMemoryAgo: 10 * minute) == .crash)
        // WebKit's own memory limit stays its own, whatever the Mac says.
        #expect(PageStop(webKitReason: 0, lowOnMemoryAgo: 30) == .pageMemory)
    }

    @Test func onlyMemoryReloadsAreSaid() {
        #expect(PageStop.pageMemory.reloadedText != nil)
        #expect(PageStop.macMemory.reloadedText != nil)
        #expect(PageStop.crash.reloadedText == nil)
        #expect(PageStop.processor.reloadedText == nil)
        #expect(PageStop.macMemory.detail == "Mac low on memory")
    }

    @Test func pageStateReadsWhatThePageSays() throws {
        let url = try #require(URL(string: "https://linux.do/t/topic/123"))
        let result: [String: Any] = ["x": 0.0, "y": 4200.0, "fields": [["#reply", "half written"]], "typed": false, "manual": false]
        let state = try #require(PageState(result, url: url))
        #expect(state.scroll.y == 4200)
        #expect(state.fields == [PageState.Field(selector: "#reply", value: "half written")])
        // A field you typed in counts as typed text, so the tab stays awake.
        #expect(state.hasTypedText)
        #expect(PageState(nil, url: url) == nil)
        #expect(PageState(result, url: nil) == nil)
    }

    @Test func aPageThatPlacesItselfIsGivenTheChanceFirst() throws {
        // A Discourse topic list says it scrolls itself but comes back at the top after a reload: its place is still
        // passed, so it's put back once the page has had its moment and stayed at the top.
        let url = try #require(URL(string: "https://meta.discourse.org/latest"))
        let state = PageState(url: url, scroll: CGPoint(x: 0, y: 9000), placesItself: true)
        #expect(state.restoreArguments()["y"] as? Double == 9000)
        #expect(state.restoreArguments()["waits"] as? Bool == true)
        #expect(!state.hasTypedText)
        #expect(PageState(url: url, scroll: CGPoint(x: 0, y: 9000)).restoreArguments()["waits"] as? Bool == false)
    }

    @Test func pageStateBelongsToTheSamePageOnly() throws {
        let state = PageState(url: try #require(URL(string: "https://example.com/a?b=1#top")), scroll: .zero)
        #expect(state.belongs(to: URL(string: "https://example.com/a?b=1")))
        #expect(state.belongs(to: URL(string: "https://example.com/a?b=1#end")))
        #expect(!state.belongs(to: URL(string: "https://example.com/a?b=2")))
        #expect(!state.belongs(to: nil))
    }
}

/// The sites kept awake in their site controls: kept, covering subdomains, forgotten, and never chosen in a private
/// window (#91).
@MainActor
@Suite(.serialized)
struct KeepAwakeTests {
    private func withDefaults(_ body: () throws -> Void) rethrows {
        let name = "KeepAwakeTests-\(UUID().uuidString)"
        let saved = KeepAwake.defaults
        KeepAwake.defaults = UserDefaults(suiteName: name)!
        defer {
            KeepAwake.defaults.removePersistentDomain(forName: name)
            KeepAwake.defaults = saved
        }
        try body()
    }

    @Test func aSiteKeptAwakeIsKeptAndCoversItsSubdomains() {
        withDefaults {
            KeepAwake.set(true, for: URL(string: "https://www.example.com/inbox"))
            #expect(KeepAwake.sites == ["example.com"])
            #expect(KeepAwake.defaults.stringArray(forKey: "KeepAwakeSites") == ["example.com"])
            #expect(KeepAwake.isOn(for: URL(string: "https://example.com/")))
            #expect(KeepAwake.isOn(for: URL(string: "https://mail.example.com/")))
            #expect(!KeepAwake.isOn(for: URL(string: "https://example.org/")))
            #expect(!KeepAwake.isOn(for: URL(string: "https://notexample.com/")))
            #expect(!KeepAwake.isOn(for: nil))
        }
    }

    @Test func turningItOffOnASubdomainTakesAwayWhatCoveredIt() {
        withDefaults {
            KeepAwake.set(true, for: URL(string: "https://example.com/"))
            KeepAwake.set(true, for: URL(string: "https://other.org/"))
            KeepAwake.set(false, for: URL(string: "https://mail.example.com/"))
            #expect(KeepAwake.sites == ["other.org"])
            #expect(!KeepAwake.isOn(for: URL(string: "https://example.com/")))
        }
    }

    @Test func turningItOnTwiceKeepsOneEntry() {
        withDefaults {
            KeepAwake.set(true, for: URL(string: "https://example.com/a"))
            KeepAwake.set(true, for: URL(string: "https://www.example.com/b"))
            #expect(KeepAwake.sites == ["example.com"])
        }
    }

    @Test func aPrivateWindowIsNotOfferedTheChoice() {
        let page = URL(string: "https://example.com/")
        #expect(KeepAwake.isOffered(for: page, isPrivate: false))
        #expect(!KeepAwake.isOffered(for: page, isPrivate: true))
        #expect(KeepAwake.isOffered(for: URL(string: "http://localhost:3000/"), isPrivate: false))
        #expect(!KeepAwake.isOffered(for: URL(string: "webkit-extension://abc/popup.html"), isPrivate: false))
        #expect(!KeepAwake.isOffered(for: nil, isPrivate: false))
    }
}

/// A released web view outlives the callback and is freed on the next main loop turn (#305).
@MainActor
struct PageRetirementTests {
    @Test func aRetiredWebViewGoesOnlyAtTheNextTurn() async {
        weak var gone: WKWebView?
        do {
            let webView = WKWebView(frame: .zero)
            gone = webView
            PageRetirement.retire(webView)
        }
        // Still alive inside the callback.
        #expect(gone != nil)
        for _ in 0..<50 where gone != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(gone == nil)
    }

    @Test func severalRetiredTogetherAllGo() async {
        weak var first: WKWebView?
        weak var second: WKWebView?
        do {
            let a = WKWebView(frame: .zero), b = WKWebView(frame: .zero)
            first = a
            second = b
            PageRetirement.retire(a)
            PageRetirement.retire(b)
        }
        #expect(first != nil && second != nil)
        for _ in 0..<50 where first != nil || second != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(first == nil && second == nil)
    }
}

/// A sleeping tab you're about to go to starts loading before you're there, and stays awake a while for you to come.
@MainActor
struct WakeAheadTests {
    @Test func wakingAheadLoadsASleepingTabAndKeepsItAwakeAWhile() {
        let tab = Tab(url: URL(string: "http://localhost:1/"), spaceID: UUID())
        #expect(tab.isSuspended)
        #expect(!tab.wokeAheadRecently)
        tab.wakeAhead()
        #expect(tab.isLoaded)
        // The next sleep pass leaves it be, for you to come to it.
        #expect(tab.wokeAheadRecently)
        tab.close()
    }

    @Test func wakingAheadLeavesATabWithNoPageAlone() {
        let tab = Tab(url: nil, spaceID: UUID())
        tab.wakeAhead()
        #expect(tab.isSuspended)
        #expect(!tab.wokeAheadRecently)
    }
}

/// How often you come back to a site fades with time, and the dev build's sleep measure sorts by it.
struct TabReturnsTests {
    private let day: TimeInterval = 24 * 3600

    @Test func aReturnCountsOneAndHalvesEveryHalfLife() {
        let now = Date()
        let first = TabReturns.adding(to: nil, at: now)
        #expect(first.score == 1)
        #expect(abs(TabReturns.decayed(first, at: now.addingTimeInterval(TabReturns.halfLife)) - 0.5) < 0.0001)
    }

    @Test func returnsAddUpWithOlderOnesWeighingLess() {
        let start = Date()
        var entry = TabReturns.adding(to: nil, at: start)
        entry = TabReturns.adding(to: entry, at: start.addingTimeInterval(TabReturns.halfLife))
        // The first faded to a half by the time of the second.
        #expect(abs(entry.score - 1.5) < 0.0001)
        #expect(entry.at == start.addingTimeInterval(TabReturns.halfLife))
    }

    @Test func aSiteGoesFromOftenToRarelyAsItFades() {
        #expect(SleepStats.often(12) == .often)
        #expect(SleepStats.often(2) == .sometimes)
        #expect(SleepStats.often(0.4) == .rarely)
        let busy = TabReturns.Entry(score: 12, at: Date())
        #expect(SleepStats.often(TabReturns.decayed(busy, at: Date().addingTimeInterval(3 * TabReturns.halfLife))) == .sometimes)
        #expect(SleepStats.often(TabReturns.decayed(busy, at: Date().addingTimeInterval(4 * TabReturns.halfLife))) == .rarely)
    }

    @Test func howSoonATabIsComeBackTo() {
        #expect(SleepStats.soon(60) == .within5m)
        #expect(SleepStats.soon(20 * 60) == .within30m)
        #expect(SleepStats.soon(90 * 60) == .within2h)
        #expect(SleepStats.soon(3 * 3600) == .later)
    }

    @Test func whyATabSleptFromWhatItWasTold() {
        #expect(SleepStats.why("unseen too long") == "idle")
        #expect(SleepStats.why("more than \(TabSleep.crowd) tabs awake") == "crowd")
        #expect(SleepStats.why("Mac low on memory") == "memory")
        #expect(SleepStats.why(EnergyWatch.sleepReason) == "energy")
        #expect(SleepStats.why("debug") == "other")
    }
}

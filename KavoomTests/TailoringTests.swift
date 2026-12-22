import AppKit
import Testing
@testable import Kavoom

/// Setting Kavoom up your way in the welcome: its steps show only when asked for, each saves its own answer and no
/// other, and the little window shows what the answer does.
@MainActor
@Suite(.serialized)
struct TailoringTests {
    private static let branch: [OnboardingView.Step] = [.address, .side, .frame, .newTabs, .archive]
    private static let keys = ["addressAbovePage", "sidebarOnRight", "borderlessPage", "NewTabPlace", "NewTabPlaceOtherwise", "ArchiveTabsAfter"]

    /// Runs with the settings unset, as on a first launch, and puts back what was there.
    private func withFreshSettings(_ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let saved = Self.keys.map { ($0, defaults.object(forKey: $0)) }
        Self.keys.forEach { defaults.removeObject(forKey: $0) }
        defer { for (key, value) in saved { if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) } } }
        try body()
    }

    // MARK: Steps

    @Test func theQuestionsShowOnlyWhenAskedFor() {
        let short = OnboardingView.steps(broughtSites: false, merges: false, tailors: false)
        #expect(short == [.bring, .sites, .ads, .tailor, .ready])
        let long = OnboardingView.steps(broughtSites: false, merges: false, tailors: true)
        #expect(long == [.bring, .sites, .ads, .tailor] + Self.branch + [.ready])
    }

    @Test func theOtherStepsComeAndGoAsBefore() {
        #expect(OnboardingView.steps(broughtSites: true, merges: true, tailors: false) == [.bring, .merge, .ads, .tailor, .ready])
    }

    @Test func everyQuestionHasItsStep() {
        #expect(Self.branch.map(\.question) == Tailoring.allCases)
        #expect(OnboardingView.Step.allCases.filter { $0.question != nil } == Self.branch)
    }

    // MARK: Answers

    @Test func firstLaunchStartsFromKavoomAsItComes() {
        withFreshSettings {
            #expect(TailoredSettings.stored == TailoredSettings())
            #expect(Tailoring.allCases.map { TailoredSettings.stored.answer(to: $0) } == [0, 0, 0, 0, 0])
        }
    }

    @Test(arguments: Tailoring.allCases) func everyAnswerCanBeChosen(_ question: Tailoring) {
        var settings = TailoredSettings()
        for answer in question.answers.indices {
            settings.choose(answer, for: question)
            #expect(settings.answer(to: question) == answer)
        }
    }

    @Test func eachQuestionSavesItsOwnAnswerAlone() {
        withFreshSettings {
            var settings = TailoredSettings.stored
            for question in Tailoring.allCases { settings.choose(1, for: question) }
            settings.save(.side)
            #expect(BrowserRootView.sidebarOnRight)
            #expect(BrowserRootView.addressAbovePage && !BrowserRootView.isBorderless)
            #expect(TabManager.newTabPlace == .top && TabArchive.after == .never)
            Tailoring.allCases.forEach(settings.save)
            #expect(TailoredSettings.stored == settings)
        }
    }

    /// Going on with what's there writes nothing, but “Never” for the archive is an answer: it isn't offered later.
    @Test func neverIsAnAnswer() {
        withFreshSettings {
            Tailoring.allCases.forEach(TailoredSettings.stored.save)
            #expect(UserDefaults.standard.object(forKey: "addressAbovePage") == nil)
            #expect(UserDefaults.standard.object(forKey: "NewTabPlace") == nil)
            #expect(UserDefaults.standard.string(forKey: "ArchiveTabsAfter") == "never")
        }
    }

    /// An answer picked but skipped is let go: the next question starts from what's saved, and saves only itself.
    @Test func aSkippedAnswerIsLetGo() {
        withFreshSettings {
            let picker = TailorPicker()
            picker.ask(.address, animated: false)
            picker.debugPick(1)
            picker.ask(.side, animated: false)
            picker.debugPick(1)
            picker.commit {}
            #expect(BrowserRootView.addressAbovePage)
            #expect(BrowserRootView.sidebarOnRight)
        }
    }

    // MARK: The picture

    private let bounds = NSRect(x: 0, y: 0, width: 540, height: 340)

    @Test func theSidebarOnTheRightMirrorsTheLeft() {
        let left = TailorLayout(TailoredSettings(), in: bounds)
        let right = TailorLayout(TailoredSettings(sidebarOnRight: true), in: bounds)
        #expect(left.sidebar.minX == 0 && right.sidebar.maxX == bounds.maxX)
        #expect(right.card == BrowserRootView.mirrored(left.card, in: bounds, if: true))
        // With the address above the page the traffic lights stay at the window's left, first in the bar.
        #expect(right.lightsFrame.maxX < right.buttonsFrame.minX && right.lightsFrame.minX < 40)
        // Without it they're the sidebar's.
        let inSidebar = TailorLayout(TailoredSettings(addressAbovePage: false, sidebarOnRight: true), in: bounds)
        #expect(inSidebar.sidebar.contains(inSidebar.lightsFrame))
    }

    @Test(arguments: [false, true]) func theAddressIsWhereItsAnswerSays(_ onRight: Bool) {
        let above = TailorLayout(TailoredSettings(addressAbovePage: true, sidebarOnRight: onRight), in: bounds)
        #expect(above.card.contains(above.address) && above.card.contains(above.buttonsFrame))
        #expect(above.address.maxY <= above.card.minY + above.pageTop)
        let inSidebar = TailorLayout(TailoredSettings(addressAbovePage: false, sidebarOnRight: onRight), in: bounds)
        #expect(inSidebar.sidebar.contains(inSidebar.address) && inSidebar.sidebar.contains(inSidebar.buttonsFrame))
        #expect(inSidebar.pageTop == 0 && inSidebar.address.maxY < inSidebar.listTop)
    }

    @Test func edgeToEdgeMeetsTheWindow() {
        let framed = TailorLayout(TailoredSettings(), in: bounds).card
        #expect(framed.minY > 0 && framed.maxX < bounds.maxX && framed.maxY < bounds.maxY)
        let whole = TailorLayout(TailoredSettings(borderless: true), in: bounds).card
        #expect(whole.minY == 0 && whole.maxX == bounds.maxX && whole.maxY == bounds.maxY)
    }

    @Test func aNewTabLandsWhereItsAnswerSays() {
        #expect(TailorTabs.index(for: .top) == 0)
        #expect(TailorTabs.index(for: .bottom) == TailorTabs.open.count)
        #expect(TailorTabs.open[TailorTabs.index(for: .next) - 1].id == TailorTabs.current)
        #expect(TailorTabs.open[TailorTabs.index(for: .sameSite) - 1].title == TailorTabs.new(for: .sameSite).title)
    }

    /// Each wait puts away a different number of tabs, so the picture tells them apart; the one you're on stays.
    @Test func theArchiveTakesTheTabsUnusedForLonger() {
        let left = TabArchive.After.allCases.map { TailorTabs.kept(TailorTabs.open, after: $0) }
        #expect(left.map(\.count) == [2, 3, 4, 5])
        #expect(left.allSatisfy { $0.contains { $0.id == TailorTabs.current } })
    }

    /// Favorites, then + New Tab, then the tabs, downward, as the real sidebar lists them.
    @Test func theSidebarReadsDownward() {
        let picture = TailorPreview(frame: bounds)
        picture.layoutSubtreeIfNeeded()
        picture.show(TailoredSettings(newTabs: .top), for: .newTabs, animated: false)
        let tops = picture.debugTops
        #expect(tops.count == 8 && tops == tops.sorted() && Set(tops).count == tops.count)
        #expect(tops.allSatisfy { $0 >= 0 && $0 + 24 <= bounds.height })
    }

    @Test func thePictureRestsOnTheOutcome() {
        let picture = TailorPreview(frame: bounds)
        picture.show(TailoredSettings(newTabs: .bottom), for: .newTabs, animated: false)
        #expect(picture.debugListed.count == 6 && picture.debugListed.last == TailorTabs.new(for: .bottom).title)
        picture.show(TailoredSettings(archive: .week), for: .archive, animated: false)
        #expect(picture.debugListed.count == 4)
        picture.show(TailoredSettings(), for: .address, animated: false)
        #expect(picture.debugListed.count == 5)
    }
}

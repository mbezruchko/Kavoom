import AppKit
import Testing
@testable import Kavoom

/// Auto PiP on leaving Kavoom, undone on return only if Kavoom moved it (#238).
@MainActor struct AutoPictureInPictureTests {
    private typealias Model = AutoPictureInPictureModel

    private static func video(playing: Bool = true, muted: Bool = false, user: Bool = false, link: Bool = false, blocks: Bool = false) -> PageVideo {
        PageVideo(index: 0, rect: CGRect(x: 0, y: 0, width: 640, height: 360), natural: CGSize(width: 1280, height: 720), isPlaying: playing,
                  isMuted: muted, isStartedByUser: user, isInLink: link, blocksPictureInPicture: blocks)
    }

    private static func page(video: PageVideo? = video(), inView: Bool = true, tabMuted: Bool = false, presenting: Bool = false,
                             busy: Bool = false) -> Model.Page {
        Model.Page(video: video, isInView: inView, isTabMuted: tabMuted, isPresentingItself: presenting, isMiniPlayerBusy: busy)
    }

    @Test func movesAPlayingVideoYouWereWatching() {
        #expect(Model.moves(Self.page(), isOn: true))
        #expect(Model.moves(Self.page(video: Self.video(user: true)), isOn: true))
    }

    @Test func leavesTheRestAlone() {
        // Off by default.
        #expect(!Model.moves(Self.page(), isOn: false))
        // No playing video: none, paused, or a link preview.
        #expect(!Model.moves(Self.page(video: nil), isOn: true))
        #expect(!Model.moves(Self.page(video: Self.video(playing: false)), isOn: true))
        #expect(!Model.moves(Self.page(video: Self.video(link: true)), isOn: true))
        // Muted video or tab.
        #expect(!Model.moves(Self.page(video: Self.video(muted: true)), isOn: true))
        #expect(!Model.moves(Self.page(video: Self.video(muted: true, user: true)), isOn: true))
        #expect(!Model.moves(Self.page(tabMuted: true), isOn: true))
        #expect(!Model.moves(Self.page(inView: false), isOn: true))
        // Already in PiP or full screen.
        #expect(!Model.moves(Self.page(presenting: true), isOn: true))
        // A mini player already showing.
        #expect(!Model.moves(Self.page(busy: true), isOn: true))
        // The page disallows PiP.
        #expect(!Model.moves(Self.page(video: Self.video(blocks: true)), isOn: true))
    }

    @Test func onlyARealSwitchCounts() {
        func app(mn: Bool = false, webApp: Bool = false, regular: Bool = true) -> Model.FrontApp {
            Model.FrontApp(isKavoom: mn, isKavoomWebApp: webApp, isRegular: regular)
        }
        // A regular app.
        #expect(Model.isRealSwitch(to: app()))
        // Spotlight, Notification Center, menu extras, system prompts, the Dock.
        #expect(!Model.isRealSwitch(to: app(regular: false)))
        // Kavoom itself (Mini, popups) or its web apps.
        #expect(!Model.isRealSwitch(to: app(mn: true)))
        #expect(!Model.isRealSwitch(to: app(webApp: true)))
        #expect(!Model.isRealSwitch(to: nil))
    }

    @Test func waitsAMomentBeforeMoving() {
        // Long enough to ignore a quick click away, short enough to feel immediate.
        #expect(Model.delay >= 0.6)
        #expect(Model.delay <= 1)
    }

    @Test func putsBackOnlyWhatItMovedOnceYoureBackOnItsTab() {
        let id = UUID(), other = UUID()
        var model = Model()
        func leave(_ id: UUID, page: Model.Page) -> Bool { model.leaving(id, page: page, isOn: true) }
        func back(_ id: UUID, isHeld: Bool, isInFront: Bool) -> Bool { model.returning(id, isHeld: isHeld, isInFront: isInFront) }
        #expect(leave(id, page: Self.page()))
        #expect(model.owns(id))
        // Another tab or window in front: keeps playing in the mini player.
        #expect(!back(id, isHeld: true, isInFront: false))
        #expect(model.owns(id))
        // Never ends another tab's mini player.
        #expect(!back(other, isHeld: true, isInFront: true))
        // Back on its tab: restored once.
        #expect(back(id, isHeld: true, isInFront: true))
        #expect(!model.owns(id))
        #expect(!back(id, isHeld: true, isInFront: true))
    }

    @Test func forgetsOneClosedAnotherWay() {
        let id = UUID()
        var model = Model()
        func leave(_ id: UUID, page: Model.Page) -> Bool { model.leaving(id, page: page, isOn: true) }
        func back(_ id: UUID, isHeld: Bool, isInFront: Bool) -> Bool { model.returning(id, isHeld: isHeld, isInFront: isInFront) }
        #expect(leave(id, page: Self.page()))
        // Closed or minimized while away: nothing to restore, and a later mini player isn't ended.
        #expect(!back(id, isHeld: false, isInFront: false))
        #expect(!model.owns(id))
        #expect(!back(id, isHeld: true, isInFront: true))
        // The mini player didn't take it.
        #expect(leave(id, page: Self.page()))
        model.forget()
        #expect(!model.owns(id))
        // Not moved by Kavoom.
        #expect(!leave(id, page: Self.page(busy: true)))
        #expect(!back(id, isHeld: true, isInFront: true))
    }

    @Test func theMiniPlayerTakesTheTabOnScreen() {
        let tab = UUID(), other = UUID()
        var model = MiniPlayerModel()
        func left(_ id: UUID) -> [MiniPlayerModel.Step] { model.left(id) }
        func switched(to shown: Set<UUID>) -> [MiniPlayerModel.Step] { model.switched(shown: shown, playing: nil) }
        // Still the visible tab: it goes into the player anyway.
        #expect(left(tab) == [.show(tab)])
        #expect(model.tab == tab)
        // Switching tabs within Kavoom keeps it.
        #expect(switched(to: [other]) == [])
        #expect(switched(to: [tab]) == [.end(tab)])
        #expect(model.tab == nil)
        // Never replaces one already showing.
        _ = left(tab)
        #expect(left(other) == [])
        #expect(model.tab == tab)
    }

    @Test func settingIsOffByDefault() {
        let key = "PictureInPictureWhenLeaving"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        #expect(!AutoPictureInPicture.isOn)
        AutoPictureInPicture.isOn = true
        #expect(AutoPictureInPicture.isOn)
        AutoPictureInPicture.isOn = false
        #expect(!AutoPictureInPicture.isOn)
    }

    @Test func readsThePagesNoPictureInPicture() {
        let item: [String: Any] = ["i": 0, "w": 640, "h": 360, "vw": 1280, "vh": 720, "playing": true, "nopip": true]
        #expect(PageVideo(item)?.blocksPictureInPicture == true)
        #expect(PageVideo(["i": 0])?.blocksPictureInPicture == false)
    }
}

/// Space icons in the bottom bar keep their size with many spaces (#238).
struct SpaceIconSizeTests {
    /// A step larger than a favorite's icon, with the bottom bar's larger glyphs.
    @Test func isAStepLargerThanAFavoritesIcon() {
        #expect(Tokens.Sidebar.spaceIcon == 20)
        #expect(Tokens.Sidebar.spaceIcon > Tokens.Sidebar.favoriteIcon)
    }

    @Test func iconFitsItsKey() {
        #expect(Tokens.Sidebar.spaceIcon + Tokens.Sidebar.spaceIconRoom <= Tokens.Sidebar.spaceTarget)
        #expect(Tokens.Sidebar.spaceTarget <= Tokens.Sidebar.bottomBarHeight)
    }

    @Test func manySpacesScrollBeforeIconsShrink() {
        let smallest: CGFloat = 16
        // Room for all: full width.
        #expect(Tokens.Sidebar.spaceKeyWidth(available: 166, count: 4, hasIcons: true, smallest: smallest) == Tokens.Sidebar.spaceTarget)
        // Crowded: narrower, never below the icon plus padding.
        #expect(Tokens.Sidebar.spaceKeyWidth(available: 166, count: 6, hasIcons: true, smallest: smallest) == 27)
        #expect(Tokens.Sidebar.spaceKeyWidth(available: 166, count: 12, hasIcons: true, smallest: smallest) == Tokens.Sidebar.spaceIcon + Tokens.Sidebar.spaceIconRoom)
        // Dots alone shrink to the smallest target.
        #expect(Tokens.Sidebar.spaceKeyWidth(available: 166, count: 12, hasIcons: false, smallest: smallest) == 16)
    }
}

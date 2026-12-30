import AppKit
import WebKit

/// A page made ahead for the next tab, with an empty document in it: Kavoom's scripts, its blocking lists and the
/// profile's extensions are in it as in any page, and its process is up and has drawn. A tab that needs a page takes it
/// and loads its site there at once.
///
/// A page's process takes a tenth to a quarter of a second to start, and is slow over its first page: the blocking lists
/// come in from disk, the scripts are read, the drawing is set up. Every new tab, and every tab waking from sleep, used
/// to wait for all of that.
///
/// One at a time, for the profile of the space you're in, made once things are quiet: again after you go to a space on
/// another profile, where the one before is no use. None for private windows, extensions' own
/// pages or a window a page opens (WebKit makes those), none while the Mac is short of memory.
@MainActor
enum SparePage {
    /// What a page is made with and keeps: a spare made before any of it changed is thrown away.
    struct Setup: Equatable {
        let profile: UUID
        let extensions: Int
        let flags: [String: Bool]
        let loadsAhead: Bool
        let notifications: [String: Bool]

        @MainActor init(_ profile: Profile) {
            self.profile = profile.id
            extensions = ExtensionStore.generation
            flags = DeveloperTools.isOn ? FeatureFlags.overrides : [:]
            loadsAhead = LinkPrefetch.isOn
            notifications = SitePermissions.notificationDecisions
        }
    }

    /// The page kept, and whether its empty document is in, so its process is up.
    private final class Spare: NSObject, WKNavigationDelegate {
        let webView: BrowserWebView
        let setup: Setup
        private(set) var isReady = false

        init(for profile: Profile) {
            setup = Setup(profile)
            webView = Tab.makeOrdinaryWebView(for: profile)
            webView.isMadeAhead = true
            super.init()
            webView.navigationDelegate = self
            webView.loadHTMLString(SparePage.document, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isReady = true }

        /// macOS took its process back: it would start a new one, as a page made then does.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if SparePage.spare === self { SparePage.discard() } }
    }

    private static var spare: Spare?
    private static var due: DispatchWorkItem?

    /// How long after a tab took the last one, or opened a page, the next is made: past the page's own loading, which it
    /// would slow down.
    static let rest: TimeInterval = 1

    /// The empty document.
    nonisolated static let document = "<!DOCTYPE html><title></title><p>&nbsp;"

    /// Off in tests, but for its own: a page made whenever would be counted in theirs.
    static var isOn = !AppDelegate.isHostingTests

    /// Whether one is ready, for tests and the debug bridge.
    static var isReady: Bool { spare?.isReady == true }

    /// The spare page for a tab in `profile`, if one is ready and made as a page would be made now. The tab's from here.
    /// A tab on another profile (one waking in the space beside this one) leaves it for the space it was made for.
    static func take(for profile: Profile) -> BrowserWebView? {
        guard let ready = spare, ready.isReady else { return nil }
        guard ready.setup == Setup(profile) else {
            if ready.setup.profile == profile.id { discard() }
            return nil
        }
        spare = nil
        ready.webView.navigationDelegate = nil
        return ready.webView
    }

    /// A tab in `profile` just made a page or took the spare, or you went to a space on it: the next one is made once
    /// that page has had time to load.
    static func prepareSoon(for profile: Profile) {
        guard isOn else { return }
        due?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { makeOnceQuiet(for: profile) } }
        due = work
        DispatchQueue.main.asyncAfter(deadline: .now() + rest, execute: work)
    }

    /// Making one holds the main thread for a moment: never in a space's switch or a swipe.
    private static func makeOnceQuiet(for profile: Profile) {
        due = nil
        // The window you're in says which profile: the last page made may have been a tab's in another space.
        guard let controller = WindowManager.shared.controllers.first(where: { $0.window?.isMainWindow == true }) ?? WindowManager.shared.controllers.first else {
            make(for: profile)
            return
        }
        guard controller.spacesRest else {
            controller.whenSpacesRest { if due == nil { makeOnceQuiet(for: profile) } }
            return
        }
        make(for: controller.window?.isMainWindow == true && !controller.tabManager.isPrivate ? controller.tabManager.profile : profile)
    }

    static func make(for profile: Profile) {
        guard isOn, MemoryPressure.shared.level == .normal else { return }
        #if DEBUG
        // Those pages are made muted.
        if DebugBridge.mutesEverything { return }
        #endif
        guard spare?.setup != Setup(profile) else { return }
        spare = Spare(for: profile)
    }

    /// Lets it go: memory is short, or its profile is being removed (WebKit won't erase a store a page still uses).
    static func discard(of profile: UUID? = nil) {
        guard profile == nil || spare?.setup.profile == profile else { return }
        due?.cancel()
        due = nil
        spare = nil
    }
}

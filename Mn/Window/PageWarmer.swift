import AppKit

/// Pages drawn ahead of the click, as Firefox warms the tab you point at: the pointer resting on a tab's row, on the
/// close button of the tab you're in (for the tab that comes forward), a card stopped on in the ⌃Tab switcher.
/// The page goes into the window out of sight (`PageCardView.warm`), where WebKit draws it as it is now while it
/// stays hidden to itself; chosen, it's on screen in a frame or two rather than after its whole first paint.
///
/// At most `limit` at once, the oldest let go first; each let go `linger` after you've moved on from it.
@MainActor
final class PageWarmer {
    static let limit = 3
    static let linger: TimeInterval = 2

    private weak var card: PageCardView?
    private struct Entry {
        weak var tab: Tab?
        weak var holder: PageHolder?
        var release: DispatchWorkItem?
    }
    private var entries: [Entry] = []

    init(card: PageCardView) {
        self.card = card
    }

    /// Draws `tab`'s page ahead. False where it can't be (its page is still shown, or the card can't take it now).
    @discardableResult
    func warm(_ tab: Tab) -> Bool {
        guard let card, let holder = tab.pageHolder, tab.webView != nil else { return false }
        prune()
        if let i = entries.firstIndex(where: { $0.holder === holder }) {
            entries[i].release?.cancel()
            entries[i].release = nil
            card.warm(holder)
            return true
        }
        guard card.warm(holder) else { return false }
        entries.append(Entry(tab: tab, holder: holder))
        while entries.count > Self.limit + (kept == nil ? 0 : 1) {
            // One you've moved on from goes before one you're still on; the one kept never.
            let i = entries.firstIndex { $0.release != nil && $0.tab !== kept } ?? entries.firstIndex { $0.tab !== kept } ?? 0
            cool(entries.remove(at: i))
        }
        return true
    }

    /// The pages the spaces either side would show, at most this many (a split's panes one each).
    static let spacesLimit = 4
    /// Those pages, kept drawn ahead whatever the pointer does (`keepForSpaces`).
    private var forSpaces: [Entry] = []

    /// Keeps `pages` drawn ahead, each at the size it would show at in its own space, in place of those kept for the
    /// spaces before: the pages the spaces either side show (`BrowserWindowController.warmSpacesAhead`), so a switch
    /// to one, or a swipe, finds them drawn. Empty lets them all go.
    func keepForSpaces(_ pages: [(tab: Tab, size: NSSize)]) {
        guard let card else { return }
        let before = forSpaces
        forSpaces = pages.compactMap { page in
            guard let holder = page.tab.pageHolder, page.tab.webView != nil, card.warm(holder, size: page.size) else { return nil }
            return Entry(tab: page.tab, holder: holder)
        }
        before.filter { entry in !forSpaces.contains { $0.holder === entry.holder } }.forEach(cool)
    }

    /// The tab whose page stays drawn ahead whatever the pointer does (`keep`).
    private(set) weak var kept: Tab?
    private var keepWork: DispatchWorkItem?

    /// Keeps `tab`'s page drawn ahead until another is kept: the tab you were on before, where ⌃Tab goes first and
    /// a keyboard switch gives no moment to draw ahead. The page you've just left is under the one you came to until
    /// that has drawn (`PageCardView.cover`), so it's taken a moment later, after `settle`; nil lets the last one go.
    func keep(_ tab: Tab?, after settle: TimeInterval = 0) {
        keepWork?.cancel()
        let old = kept
        kept = tab
        if let old, old !== tab { letGo(old) }
        guard let tab else { return }
        keepSoon(tab, after: settle, tries: 3)
    }

    /// How long after a switch the page left is taken: past the longest it stays under the one that came (`cover`).
    static let settle: TimeInterval = 1.2

    /// A page back from sleep holds the one left under its picture longer (at most 2.5 s): tried again until then.
    private func keepSoon(_ tab: Tab, after delay: TimeInterval, tries: Int) {
        let work = DispatchWorkItem { [weak self, weak tab] in
            MainActor.assumeIsolated {
                guard let self, let tab, self.kept === tab, !self.warm(tab) else { return }
                if tries > 1, tab.pageHolder?.superview != nil { self.keepSoon(tab, after: 1, tries: tries - 1) } else { self.kept = nil }
            }
        }
        keepWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// `tab` is no longer about to be shown: its page goes out of the window after `linger`, unless it's wanted again
    /// or is the one kept.
    func letGo(_ tab: Tab?) {
        guard let tab, tab !== kept, let i = entries.firstIndex(where: { $0.tab === tab }) else { return }
        entries[i].release?.cancel()
        let work = DispatchWorkItem { [weak self, weak tab] in
            MainActor.assumeIsolated {
                guard let self, let i = self.entries.firstIndex(where: { $0.tab === tab }) else { return }
                self.cool(self.entries.remove(at: i))
            }
        }
        entries[i].release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.linger, execute: work)
    }

    func letGoAll() {
        keepWork?.cancel()
        kept = nil
        let all = entries + forSpaces
        entries = []
        forSpaces = []
        all.forEach(cool)
    }

    #if DEBUG
    var debugWarm: [Tab] { (entries + forSpaces).compactMap { $0.holder?.superview is PageCardView.WarmRoom ? $0.tab : nil } }
    #endif

    private func cool(_ entry: Entry) {
        entry.release?.cancel()
        guard let holder = entry.holder else { return }
        // Still wanted drawn ahead the other way: for a space beside this one, or by the pointer.
        if (entries + forSpaces).contains(where: { $0.holder === holder }) { return }
        card?.cool(holder)
    }

    /// Gone, shown or taken somewhere else since: nothing to let go.
    private func prune() {
        entries.removeAll { entry in
            guard entry.tab != nil, let holder = entry.holder, holder.superview is PageCardView.WarmRoom else {
                entry.release?.cancel()
                return true
            }
            return false
        }
    }
}

extension NSView {
    /// In a window to be seen there, not only drawn ahead out of sight (`PageWarmer`).
    var isInSight: Bool {
        guard window != nil else { return false }
        var view = superview
        while let ancestor = view {
            if ancestor is PageCardView.WarmRoom { return false }
            view = ancestor.superview
        }
        return true
    }
}

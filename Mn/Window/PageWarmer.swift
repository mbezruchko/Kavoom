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

    func warm(_ tab: Tab) {
        guard let card, let holder = tab.pageHolder, tab.webView != nil else { return }
        prune()
        if let i = entries.firstIndex(where: { $0.holder === holder }) {
            entries[i].release?.cancel()
            entries[i].release = nil
            card.warm(holder)
            return
        }
        guard card.warm(holder) else { return }
        entries.append(Entry(tab: tab, holder: holder))
        while entries.count > Self.limit {
            // One you've moved on from goes before one you're still on.
            let i = entries.firstIndex { $0.release != nil } ?? 0
            cool(entries.remove(at: i))
        }
    }

    /// `tab` is no longer about to be shown: its page goes out of the window after `linger`, unless it's wanted again.
    func letGo(_ tab: Tab?) {
        guard let tab, let i = entries.firstIndex(where: { $0.tab === tab }) else { return }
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
        entries.forEach(cool)
        entries = []
    }

    #if DEBUG
    var debugWarm: [Tab] { entries.compactMap { $0.holder?.superview is PageCardView.WarmRoom ? $0.tab : nil } }
    #endif

    private func cool(_ entry: Entry) {
        entry.release?.cancel()
        if let holder = entry.holder { card?.cool(holder) }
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

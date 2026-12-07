import AppKit

/// History in the window rather than in a tab, as Settings are (`SettingsMode`): its days take the sidebar's rows'
/// place, and the page covers the pages under the bar above them, which names it. Esc, the back arrow in Downloads'
/// place, a swipe back over the sidebar, ⌘W or ⌘[, ⌘Y again, a page chosen in it, or another page coming forward puts
/// the tabs back. One of the two at a time: either gives way to the other.
extension BrowserWindowController {
    var showsHistory: Bool { historyView != nil }
    /// Settings or History over the pages.
    var showsCover: Bool { showsSettings || showsHistory }

    /// Every way to History (`HistoryPage.open`): opens it from now, in the profile of the window's space; already open,
    /// it gets the keyboard.
    func showHistory() {
        if let view = historyView {
            window?.makeFirstResponder(view.webView)
            return
        }
        if commandBar.isVisible { commandBar.dismiss(restoringFocus: false) }
        peek.close()
        // What a page offered, and Find in it, are about a page History now covers.
        if Toast.owner(in: self) is Tab { Toast.hide(in: self) }
        if findBar.isVisible { findBar.hide() }
        // Settings give way: their card takes History, and their sections give way to its days.
        if showsSettings { endSettingsMode() }
        let profile = tabManager.profile
        let view: HistoryView
        if let kept = historyKept, kept.profile == profile.id {
            view = kept
        } else {
            view = HistoryView(profile: profile, controller: self)
            historyKept = view
        }
        view.controller = self
        historyView = view
        view.reset()
        sidebar.showSettings(view.column, named: String(localized: "History", comment: "Over History's days in the sidebar, where the space's name is."), animated: true)
        showBarAddress(of: selectedTab)
        paintTopBar()
        CATransaction.flush()
        // Its days are in the sidebar: hidden, it slides out over the page and stays out while History shows. Out before
        // History is put on its card, so its page is given one width, beside the sidebar: given the whole card's first
        // and then the narrower one, WebKit could draw it at the first and show it moving over to the second.
        if !root.sidebarVisible && !root.isSidebarFloatingVisible { root.reveal(true) }
        root.showSettings(view, animated: true)
        window?.makeFirstResponder(view.webView)
        // Esc closes it wherever the keyboard is, once what the page has open (its search, its menu) has let go.
        if let old = historyKeyMonitor { NSEvent.removeMonitor(old) }
        historyKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  event.window === self.window, let view = self.historyView, !self.hasFloatingPanel, MenuPanel.current == nil,
                  !self.keyboardIsInSheet, !(self.window?.firstResponder is NSTextView) else { return event }
            view.escape { [weak self, weak view] handled in
                guard let self, !handled, view != nil, self.historyView === view else { return }
                self.closeHistory()
            }
            return nil
        }
    }

    /// Back to the tabs and the page. `fromSidebar`: asked for in the sidebar (`bringBackSidebarRows`).
    /// `withSwitch`: a switch between spaces takes it away (`BrowserRootView.showSettings`).
    func closeHistory(animated: Bool = true, fromSidebar: Bool = false, withSwitch: Bool = false) {
        guard let view = historyView else { return }
        endHistoryMode()
        let hadKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: view) == true
        bringBackSidebarRows(animated: animated, tucking: !fromSidebar)
        root.showSettings(nil, animated: animated, withSwitch: withSwitch)
        showBarAddress(of: selectedTab)
        paintTopBar()
        if hadKeyboard { window?.makeFirstResponder(selectedWebView) }
    }

    /// History stops being shown, the card and the sidebar left to whatever comes in its place.
    func endHistoryMode() {
        historyView = nil
        if let monitor = historyKeyMonitor { NSEvent.removeMonitor(monitor) }
        historyKeyMonitor = nil
    }

    /// Settings or History, whichever shows, go; the tabs and the page come back.
    func closeCover(animated: Bool = true, fromSidebar: Bool = false, withSwitch: Bool = false) {
        closeSettings(animated: animated, fromSidebar: fromSidebar, withSwitch: withSwitch)
        closeHistory(animated: animated, fromSidebar: fromSidebar, withSwitch: withSwitch)
    }

    /// A page chosen in History: in a new tab in front, History going; `behind`, in a new tab behind it, History staying
    /// for the next.
    func openFromHistory(_ url: URL, behind: Bool) {
        if behind {
            open(url, disposition: .backgroundTab)
        } else {
            closeHistory()
            open(url, disposition: .foregroundTab, allowSwitch: false)
        }
    }

    /// The space's rows come back for what showed in their place (Settings' sections, History's days). Slid out over the
    /// page for them, and closed from elsewhere (Esc, ⌘[, ⌘W), the sidebar simply goes (`tucking`): it tucks away with
    /// them still in it, and the rows are back once it's out of sight. The rows sliding back in while it slid away too
    /// read as the sidebar jerking. Closed in the sidebar itself (its back arrow, a swipe back over it), it's in use:
    /// it stays, and the rows come back in it, from where the swipe had them.
    func bringBackSidebarRows(animated: Bool, tucking: Bool = true) {
        guard animated, tucking, !root.sidebarVisible, root.isSidebarFloatingVisible else {
            sidebar.showSettings(nil, animated: animated)
            return
        }
        root.reveal(false)
        // Held out (the pointer's button down on it, a panel of its own open): it stays, and the rows come back in it.
        guard !root.isSidebarFloatingVisible else {
            sidebar.showSettings(nil, animated: animated)
            return
        }
        let tuck = Tokens.Motion.reduceMotion ? Tokens.Motion.crossfade : Tokens.Motion.floatingTuck.duration
        DispatchQueue.main.asyncAfter(deadline: .now() + tuck * Tokens.Motion.debugSlowdown + 0.05) { [weak self] in
            // Opened again meanwhile: what's in it is theirs.
            guard let self, !self.showsCover else { return }
            self.sidebar.showSettings(nil, animated: false)
        }
    }
}

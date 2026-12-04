import AppKit

/// Settings in the window rather than in a tab: their sections take the sidebar's rows' place, the sidebar staying as
/// it is (docked, hidden or sliding out), and the chosen one covers the pages under the bar above them, which names
/// them; until Esc, the back arrow in Downloads' place, a swipe back over the sidebar, ⌘W or ⌘[, or another page
/// coming forward puts the tabs back.
extension BrowserWindowController {
    var showsSettings: Bool { settingsView != nil }

    /// Every way to Settings (`SettingsPage.open`): opens them at `pane`, or the section they showed last; already
    /// open, goes to `pane`. `profile`: the profile of the space they were asked for in, for the sections about one.
    func showSettings(_ pane: SettingsPane?, profile: UUID?) {
        if let view = settingsView {
            if let pane { view.show(pane); settingsPane = view.pane }
            window?.makeFirstResponder(view)
            return
        }
        if commandBar.isVisible { commandBar.dismiss(restoringFocus: false) }
        peek.close()
        // What a page offered (to translate it, say), and Find in it, are about a page Settings now cover.
        if Toast.owner(in: self) is Tab { Toast.hide(in: self) }
        if findBar.isVisible { findBar.hide() }
        // History gives way: its card takes Settings, and its days give way to their sections.
        if showsHistory { endHistoryMode() }
        // The window's own Settings, made once and kept: making them takes about a tenth of a second, and shown again
        // they read afresh whatever changed meanwhile (`SettingsView.viewDidMoveToWindow`).
        let view: SettingsView
        if let kept = settingsKept {
            view = kept
            _ = view.endSearch()
            view.show(pane ?? settingsPane)
        } else {
            view = SettingsView(pane: pane ?? settingsPane)
            settingsKept = view
        }
        if let profile { view.choose(profile: profile) }
        view.onPaneChange = { [weak self] pane in self?.settingsPane = pane }
        settingsView = view
        settingsPane = view.pane
        // The sections first, and to Core Animation at once: putting Settings in the window has them read afresh
        // whatever changed meanwhile (tens of milliseconds), which the sidebar's slide needn't wait for.
        sidebar.showSettings(view.columnForSidebar(), animated: true)
        showBarAddress(of: selectedTab)
        paintTopBar()
        CATransaction.flush()
        // Their sections are in the sidebar, which keeps its own ways: hidden, it slides out over the page, as it does
        // for the space panel, and stays out while they show (`keepsRevealed`), tucking away once they close. Out before
        // they're put on their card, so they're laid out once, beside it, rather than under it and then beside it.
        if !root.sidebarVisible && !root.isSidebarFloatingVisible { root.reveal(true) }
        root.showSettings(view, animated: true)
        window?.makeFirstResponder(view)
        // Esc closes them wherever the keyboard is, not only from Settings themselves: a change of layout made in
        // them (the address moved above the page) can leave it with the window. What has a use for Esc of its own
        // keeps it: a field being typed in, a shortcut being recorded, a word mid-way in an input method, a panel;
        // and a search shown is emptied before Settings go.
        if let old = settingsKeyMonitor { NSEvent.removeMonitor(old) }
        settingsKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  event.window === self.window, self.showsSettings, !self.hasFloatingPanel, MenuPanel.current == nil,
                  !ShortcutRow.isRecordingAny, !self.keyboardIsInSheet, !(self.window?.firstResponder is NSTextView),
                  (self.window?.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return event }
            if self.settingsView?.endSearch() != true { self.closeSettings() }
            return nil
        }
    }

    /// A question is up over Settings or History (`ConfirmSheet`): it has the keyboard, and Esc answers it.
    var keyboardIsInSheet: Bool {
        var view = window?.firstResponder as? NSView
        while let shown = view {
            if shown is ConfirmSheet { return true }
            view = shown.superview
        }
        return false
    }

    /// What ⌘, or ⌘Y does in the window in front (`AppDelegate.showSettings`, `showHistory`).
    nonisolated enum CoverKey: Equatable {
        /// Settings (or History) come, in the other's place too.
        case open
        /// They go; slid out over the page, the sidebar tucks away with them.
        case close
        /// Settings or History go, and the sidebar under the pointer stays, back on the space's tabs, as its back arrow
        /// has them go.
        case backToTabs
    }

    /// ⌘, closes the Settings it finds and opens them otherwise, in History's place too. With the pointer on the
    /// sidebar, where their sections or History's days are, it closes either, back to the space's tabs. `fromKey`:
    /// pressed with this window key; Settings… chosen from the menu only ever opens them.
    nonisolated static func settingsKey(fromKey: Bool, showsSettings: Bool, showsHistory: Bool, pointerOnSidebar: Bool) -> CoverKey {
        guard fromKey else { return .open }
        if pointerOnSidebar, showsSettings || showsHistory { return .backToTabs }
        return showsSettings ? .close : .open
    }

    /// ⌘Y closes the History it finds and opens it otherwise, in Settings' place too. With the pointer on the sidebar,
    /// where History's days are, it goes back to the space's tabs there, the sidebar staying. `fromKey`: pressed with
    /// this window key; Show History chosen from the menu only ever opens it.
    nonisolated static func historyKey(fromKey: Bool, showsHistory: Bool, pointerOnSidebar: Bool) -> CoverKey {
        guard fromKey, showsHistory else { return .open }
        return pointerOnSidebar ? .backToTabs : .close
    }

    /// The pointer is on the sidebar, docked or slid out over the page (or in the strip beside it at the window's
    /// edge), and not on a panel over it (`sidebarTakesScroll`).
    var pointerIsOnSidebar: Bool {
        guard let point = root.pointer else { return false }
        return sidebarTakesScroll(at: root.convert(point, to: nil))
    }

    /// Back to the tabs and the page. `fromSidebar`: asked for in the sidebar (`bringBackSidebarRows`).
    /// `withSwitch`: a switch between spaces takes them away (`BrowserRootView.showSettings`).
    func closeSettings(animated: Bool = true, fromSidebar: Bool = false, withSwitch: Bool = false) {
        guard let view = settingsView else { return }
        endSettingsMode()
        let hadKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: view) == true
        bringBackSidebarRows(animated: animated, tucking: !fromSidebar)
        root.showSettings(nil, animated: animated, withSwitch: withSwitch)
        showBarAddress(of: selectedTab)
        paintTopBar()
        if hadKeyboard { window?.makeFirstResponder(selectedWebView) }
    }

    /// Settings stop being shown, the card and the sidebar left to whatever comes in their place.
    func endSettingsMode() {
        settingsView = nil
        if let monitor = settingsKeyMonitor { NSEvent.removeMonitor(monitor) }
        settingsKeyMonitor = nil
    }
}

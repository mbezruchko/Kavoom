import AppKit

/// Kavoom's own menu, under ⋯ at the end of the bar above the page (`TopBarView.menuButton`) or of the sidebar's top
/// row (`SidebarView.menuButton`), as Chrome's is: new tabs and windows; History, Downloads, Passwords and Extensions;
/// Print, Save Page As and Find; Settings, Developer (with Developer tools on) and Help. Zoom and Translate are the
/// page's, in Site Controls and beside the address, and aren't here; the zoom every site opens at is in Settings ›
/// Appearance.
///
/// Its items are the menu bar's own: their names and their shortcuts as Settings › Shortcuts has them, and whether they
/// can be used now, asked of this window whichever is in front. History, Developer and Help (and History's days) open a
/// page of their own in its place, its first row taking it back.
@MainActor
enum BrowserMenu {
    indirect enum Page {
        case main, history, developer, help
        /// One of the menu bar's submenus (a day in History), under the page it's on.
        case submenu(NSMenu, parent: Page)
    }

    /// Opens the menu from `button`, or closes it when it's open from there already.
    static func toggle(from button: IconButton, in controller: BrowserWindowController) {
        if let open = MenuPanel.current, open.anchor === button {
            open.close()
            return
        }
        open(.main, from: button, in: controller)
    }

    /// `instantly`: a page taking the place of the one before, in the same spot, without coming again.
    static func open(_ page: Page, from button: IconButton, in controller: BrowserWindowController, instantly: Bool = false) {
        let entries = entries(of: page, from: button, in: controller)
        guard !entries.isEmpty else { return }
        _ = MenuPanel.show(entries, from: button, placement: .below, minWidth: minWidth, maxWidth: maxWidth, instantly: instantly) { [weak button] in
            // Another page coming in its place keeps the button pressed.
            if MenuPanel.current?.anchor !== button { button?.isSelected = false }
        }
        // After: the page it took the place of, closing, let go of the button.
        button.isSelected = true
    }

    /// As wide as Chrome's, so the names and their shortcuts sit apart; a long page title in History ends in "…".
    static let minWidth: CGFloat = 250
    static let maxWidth: CGFloat = 380

    static func entries(of page: Page, from button: IconButton, in controller: BrowserWindowController) -> [MenuPanel.Entry] {
        switch page {
        case .main:
            return mainEntries(from: button, in: controller)
        case .history:
            return pageEntries(page, back: .main, from: button, in: controller,
                               items: mirrored(submenu(titled: title(of: Name.history)), page: page, from: button, in: controller))
        case .help:
            return pageEntries(page, back: .main, from: button, in: controller, items: mirrored(NSApp.helpMenu, page: page, from: button, in: controller))
        case .developer:
            let tab = controller.tabManager.selectedTab
            return pageEntries(page, back: .main, from: button, in: controller,
                               items: DeveloperBarTools.moreEntries(overflow: DeveloperBarTools.parts, tab: tab, controller: controller))
        case .submenu(let menu, let parent):
            return pageEntries(page, back: parent, from: button, in: controller, items: mirrored(menu, page: page, from: button, in: controller))
        }
    }

    // MARK: The pages

    private static func mainEntries(from button: IconButton, in controller: BrowserWindowController) -> [MenuPanel.Entry] {
        typealias C = BrowserWindowController
        func item(_ action: Selector, symbol: String) -> MenuPanel.Entry? {
            menuItem(action).map { .item(entryItem(for: $0, symbol: symbol, in: controller)) }
        }
        var groups: [[MenuPanel.Entry]] = []
        groups.append([
            item(#selector(C.newTab(_:)), symbol: "plus.square.on.square"),
            item(#selector(AppDelegate.newWindow(_:)), symbol: "macwindow"),
            item(#selector(AppDelegate.newPrivateWindow(_:)), symbol: "eyeglasses"),
            item(#selector(AppDelegate.newMiniWindow(_:)), symbol: "pip"),
        ].compactMap { $0 })
        groups.append([
            pageItem(.history, from: button, in: controller),
            item(#selector(C.showDownloads(_:)), symbol: "arrow.down.circle"),
            item(#selector(AppDelegate.showPasswords(_:)), symbol: "key"),
            .item(.init(title: title(of: .extensions), symbol: "puzzlepiece.extension") { [weak controller] in
                if let controller { SettingsPage.open(.extensions, in: controller) }
            }),
        ].compactMap { $0 })
        groups.append([
            item(#selector(C.printPage(_:)), symbol: "printer"),
            item(#selector(C.savePageAs(_:)), symbol: "square.and.arrow.down"),
            item(#selector(C.showFindBar(_:)), symbol: "magnifyingglass"),
        ].compactMap { $0 })
        var last: [MenuPanel.Entry] = [item(#selector(AppDelegate.showSettings(_:)), symbol: "gear")].compactMap { $0 }
        if DeveloperTools.isOn { last.append(pageItem(.developer, from: button, in: controller)) }
        last.append(pageItem(.help, from: button, in: controller))
        groups.append(last)
        return groups.filter { !$0.isEmpty }.joined(separator: [.separator]).map { $0 }
    }

    /// A page: its name first, which takes it back to `back`, then what's on it.
    private static func pageEntries(_ page: Page, back: Page, from button: IconButton, in controller: BrowserWindowController,
                                    items: [MenuPanel.Entry]) -> [MenuPanel.Entry] {
        let row = MenuPanel.Entry.item(.init(title: title(of: page), symbol: "chevron.left") { [weak button, weak controller] in
            guard let button, let controller else { return }
            open(back, from: button, in: controller, instantly: true)
        })
        return [row, .separator] + items
    }

    /// A row that opens `page` in the menu's place, a chevron at its end.
    private static func pageItem(_ page: Page, title: String? = nil, image: NSImage? = nil, from button: IconButton,
                                 in controller: BrowserWindowController) -> MenuPanel.Entry {
        .item(.init(title: title ?? self.title(of: page), image: image, symbol: image == nil ? symbol(of: page) : nil, shortcut: "›") {
            [weak button, weak controller] in
            guard let button, let controller else { return }
            open(page, from: button, in: controller, instantly: true)
        })
    }

    private enum Name { case history, developer, help, extensions }

    private static func title(of name: Name) -> String {
        switch name {
        case .history: String(localized: "History", comment: "A menu in the menu bar.")
        case .developer: String(localized: "Developer", comment: "A section of Settings: tools for people who build websites, and the sites they build.")
        case .help: String(localized: "Help", comment: "A menu in the menu bar.")
        case .extensions: String(localized: "Extensions", comment: "A section of Settings.")
        }
    }

    private static func title(of page: Page) -> String {
        switch page {
        case .main: ""
        case .history: title(of: Name.history)
        case .developer: title(of: Name.developer)
        case .help: title(of: Name.help)
        case .submenu(let menu, _): menu.title
        }
    }

    private static func symbol(of page: Page) -> String? {
        switch page {
        case .main, .submenu: nil
        case .history: "clock.arrow.circlepath"
        case .developer: "hammer"
        case .help: "questionmark.circle"
        }
    }

    // MARK: The menu bar's items

    /// The menu bar's item for `action`, the first not hidden: its name, shortcut and whether it can be used now.
    static func menuItem(_ action: Selector, in menu: NSMenu? = NSApp.mainMenu) -> NSMenuItem? {
        for item in menu?.items ?? [] {
            if item.action == action, !item.isHidden, !item.isAlternate { return item }
            if let found = menuItem(action, in: item.submenu) { return found }
        }
        return nil
    }

    /// Who takes `source`'s action for this window: its own target, this window's controller when it has the action
    /// (whichever window is in front), or whoever the menu bar would ask (the app, for new windows).
    private static func target(of source: NSMenuItem, in controller: BrowserWindowController) -> AnyObject? {
        guard let action = source.action else { return nil }
        if let own = source.target { return own }
        if controller.responds(to: action) { return controller }
        return NSApp.target(forAction: action, to: nil, from: source) as AnyObject?
    }

    private static func entryItem(for source: NSMenuItem, symbol: String? = nil, in controller: BrowserWindowController) -> MenuPanel.Item {
        let target = target(of: source, in: controller)
        let enabled: Bool = {
            guard target != nil else { return false }
            if let validator = target as? NSMenuItemValidation { return validator.validateMenuItem(source) }
            return source.isEnabled
        }()
        let shortcut = source.action.map { Shortcuts.keys(for: $0) } ?? ""
        return MenuPanel.Item(title: source.title, image: symbol == nil ? source.image : nil, symbol: symbol,
                              isChecked: source.state == .on, isEnabled: enabled, shortcut: shortcut) { [weak source, weak target] in
            guard let source, let action = source.action else { return }
            NSApp.sendAction(action, to: target, from: source)
        }
    }

    /// The menu bar's menu named `title` (History).
    private static func submenu(titled title: String) -> NSMenu? {
        NSApp.mainMenu?.items.first { $0.submenu?.title == title || $0.title == title }?.submenu
    }

    /// A menu of the menu bar, as entries, brought up to date as it would be on opening: its items, lines and
    /// headings, a submenu (a day in History) as a page of its own. What's hidden, alternates and the system's own
    /// additions (Help's search) stay out.
    static func mirrored(_ menu: NSMenu?, page: Page, from button: IconButton, in controller: BrowserWindowController) -> [MenuPanel.Entry] {
        guard let menu else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        var entries: [MenuPanel.Entry] = []
        for item in menu.items where !item.isHidden && !item.isAlternate {
            if item.isSeparatorItem {
                if let last = entries.last, case .separator = last { continue }
                if !entries.isEmpty { entries.append(.separator) }
            } else if item.isSectionHeader {
                entries.append(.header(item.title))
            } else if let submenu = item.submenu {
                if submenu.title.isEmpty { submenu.title = item.title }
                entries.append(pageItem(.submenu(submenu, parent: page), title: item.title, image: item.image, from: button, in: controller))
            } else if item.action != nil {
                entries.append(.item(entryItem(for: item, in: controller)))
            }
        }
        if let last = entries.last, case .separator = last { entries.removeLast() }
        return entries
    }
}

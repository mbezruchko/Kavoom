import AppKit

/// Settings' addresses, kavoom://settings or kavoom://settings/privacy for one section: they open Settings in the window
/// (`BrowserWindowController.showSettings`), their sections in the sidebar, never a tab.
@MainActor
enum SettingsPage {
    static let host = "settings"
    static let url = URL(string: "\(HistoryPage.scheme)://\(host)")!

    static func url(for pane: SettingsPane) -> URL {
        pane == .general ? url : url.appendingPathComponent(pane.path)
    }

    static func isSettings(_ url: URL?) -> Bool { url?.scheme == HistoryPage.scheme && url?.host() == host }

    static func pane(for url: URL?) -> SettingsPane {
        guard let name = url?.pathComponents.first(where: { $0 != "/" }) else { return .general }
        return SettingsPane(rawValue: name) ?? .general
    }

    /// ⌘,: Settings in this window, at `pane` when one is asked for. What they show of one profile is the profile of
    /// the space they were asked for in.
    static func open(_ pane: SettingsPane? = nil, in controller: BrowserWindowController) {
        // Settings belong to your everyday windows, never a private one: the frontmost normal window, or a new one.
        if controller.tabManager.isPrivate {
            let normal = NSApp.orderedWindows.lazy.compactMap { window in
                WindowManager.shared.controllers.first { $0.window === window && !$0.tabManager.isPrivate }
            }.first
            // With none open, your saved windows come back first, so a new empty one never stands in for (and saves over)
            // the session you left.
            open(pane, in: normal ?? WindowManager.shared.restoreIfNoWindows() ?? WindowManager.shared.newWindow(showCommandBar: false))
            return
        }
        controller.showSettings(pane, profile: controller.tabManager.profile.id)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// What a web view shows for their address in the moment before Settings open in its stead: just their name,
    /// and the page's surface so nothing flashes.
    static var html: String {
        let title = String(localized: "Settings", comment: "Title of the Settings page, also its tab's name.")
        return #"<!doctype html><meta charset="utf-8"><title>"# + title + "</title><style>" + PageStyle.css(theme: .brand) + "</style>"
    }
}

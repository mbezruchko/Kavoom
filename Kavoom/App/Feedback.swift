import AppKit

/// Help › Send Feedback: an email or a GitHub issue. The only thing filled in for the person is which Kavoom and
/// which macOS they're on. Never a page, a tab or anything else from their browsing.
enum Feedback {
    /// Where feedback email goes; nil until Kavoom has an address, and then feedback goes to GitHub Issues alone.
    static let address: String? = nil
    static let issuesURL = URL(string: "https://github.com/mbezruchko/mn-browser/issues/new?template=bug_report.yml")!

    static func show(in controller: BrowserWindowController) {
        guard address != nil else { WindowManager.shared.openFromKavoom(issuesURL); return }
        ConfirmSheet.choose(in: controller.root.overlay, title: String(localized: "Send Feedback", comment: "Title of the Send Feedback sheet."),
                            message: String(localized: "Tell us what works, what doesn’t, and what you’d like. Email reaches the developer directly. GitHub Issues are public, so leave out anything personal.",
                                            comment: "Message of the Send Feedback sheet. GitHub Issues is a product name."),
                            confirmTitle: String(localized: "Email", comment: "Button of the Send Feedback sheet: write an email."),
                            alternateTitle: String(localized: "GitHub Issues", comment: "Button of the Send Feedback sheet: open GitHub's issue page. A product name.")) { choice in
            switch choice {
            case .confirm: if let url = emailURL { NSWorkspace.shared.open(url) }
            case .alternate: WindowManager.shared.openFromKavoom(issuesURL)
            case .cancel: break
            }
        }
    }

    static var emailURL: URL? {
        guard let address else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: "\(Brand.name) feedback"), URLQueryItem(name: "body", value: versions)]
        return components.url
    }

    /// "Kavoom 0.1.2 (3) beta" and "macOS 26.0.1", then room to write.
    static var versions: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let macOS = os.patchVersion == 0 ? "\(os.majorVersion).\(os.minorVersion)" : "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return "\(Brand.name) \(short) (\(build)) beta\nmacOS \(macOS)\n\n"
    }
}

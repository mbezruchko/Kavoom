import AppKit

/// Makes spelling, grammar and substitution choices app-wide, as in Safari (#296). WebKit saves the choice in its
/// `Web…Enabled` user defaults but only applies it to the page it was made in; other pages and the prewarmed process
/// keep the old value until quit. Any of the Mac's substitution notifications makes WebKit resend all its state to
/// every page, so each change to those defaults posts one. Correct Spelling Automatically is off until you turn it on
/// (Settings › General, or Edit › Spelling and Grammar), whatever System Settings › Keyboard › Text Input says: words
/// changed as you type them surprised more than they helped. The choice reaches Kavoom's own fields too, through
/// AppKit's own default for this app (`mirror`).
@MainActor
final class PageTextChecking {
    static let shared = PageTextChecking()

    /// WebKit's user defaults keys.
    static let keys = ["WebContinuousSpellCheckingEnabled", "WebGrammarCheckingEnabled", "WebAutomaticSpellingCorrectionEnabled",
                       "WebAutomaticQuoteSubstitutionEnabled", "WebAutomaticDashSubstitutionEnabled", "WebAutomaticLinkDetectionEnabled",
                       "WebAutomaticTextReplacementEnabled", "WebSmartListsEnabled"]
    static let spellingCorrectionKey = "WebAutomaticSpellingCorrectionEnabled"
    /// AppKit's, which every text view in the app starts from: written in this app's own defaults, over the Mac's.
    static let appKitCorrectionKey = "NSAutomaticSpellingCorrectionEnabled"

    /// Correct Spelling Automatically, in pages and in Kavoom's own fields. Off until you turn it on.
    static var correctsSpelling: Bool {
        get { UserDefaults.standard.bool(forKey: spellingCorrectionKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: spellingCorrectionKey)
            shared.mirror()
        }
    }

    private let defaults: UserDefaults
    private let center: NotificationCenter
    private let systemCorrects: () -> Bool
    private var last: [String: Bool] = [:]
    private var observers: [NSObjectProtocol] = []
    private var sending = false

    init(defaults: UserDefaults = .standard, center: NotificationCenter = .default,
         systemCorrects: @escaping () -> Bool = { NSSpellChecker.isAutomaticSpellingCorrectionEnabled }) {
        self.defaults = defaults
        self.center = center
        self.systemCorrects = systemCorrects
    }

    /// Before any page exists: WebKit reads its choices once, when the first is made.
    func start() {
        guard observers.isEmpty else { return }
        followSystem()
        mirror()
        last = current()
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            Self.onMain { self?.defaultsChanged() }
        })
    }

    /// Runs inline on main, where WebKit changes its defaults; otherwise hops there.
    private nonisolated static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated(work) } else { DispatchQueue.main.async { MainActor.assumeIsolated(work) } }
    }

    /// Registers off as the default, below any choice you made. (`systemCorrects` is kept for tests that read the
    /// Mac's own setting; it no longer decides.)
    func followSystem() {
        defaults.register(defaults: [Self.spellingCorrectionKey: false])
    }

    /// AppKit's own default for this app follows the choice, so Kavoom's fields (the command bar, the chat) correct
    /// words exactly when pages do, whatever the Mac's setting is.
    func mirror() {
        let on = defaults.bool(forKey: Self.spellingCorrectionKey)
        if defaults.object(forKey: Self.appKitCorrectionKey) as? Bool != on { defaults.set(on, forKey: Self.appKitCorrectionKey) }
    }

    func current() -> [String: Bool] {
        Self.keys.reduce(into: [:]) { values, key in values[key] = (defaults.object(forKey: key) as? NSNumber)?.boolValue }
    }

    /// How many times state was sent to pages.
    private(set) var sent = 0

    private func defaultsChanged() {
        guard !sending else { return }
        // A change made from the Edit menu in a page reaches Kavoom's own fields too.
        mirror()
        let now = current()
        guard now != last else { return }
        last = now
        sending = true
        defer { sending = false }
        sent += 1
        center.post(name: NSSpellChecker.didChangeAutomaticSpellingCorrectionNotification, object: nil)
    }
}

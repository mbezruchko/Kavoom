import AppKit

/// Kavoom as on the day it was installed: tabs, spaces, favorites, history and settings, and what sites keep (sign-ins,
/// cookies, their storage, extensions' data), go to the Trash, and Kavoom opens on its welcome, to bring things over
/// from another browser and be set up afresh. Asked for in Settings › General.
///
/// Passwords stay: they're in the keychain, shared with Kavoom Dev and kept in step with your other devices through
/// iCloud, so erasing them here would erase them everywhere. Web apps installed in Applications stay too.
///
/// Done as Kavoom next starts, before anything reads its data (`startOverIfAsked`): a running Kavoom writes its tabs, library
/// and history back as it quits. Into the Trash rather than gone, so it can still be put back until it's emptied.
nonisolated enum StartOver {
    /// Left in the data folder to ask for it at the next start.
    static let marker = "Start Over"
    /// The settings as they were, kept in the data folder that goes to the Trash.
    static let settingsCopy = "Settings Before Starting Over.plist"

    /// What goes: the data folder, the places WebKit keeps the sites' data, and the settings.
    struct Places {
        var data: URL
        var websiteData: [URL]
        var defaults: UserDefaults
        /// The settings' domain; none leaves them as they are.
        var domain: String?

        static var live: Places {
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
            let id = Bundle.main.bundleIdentifier ?? ""
            var places = Places(data: Paths.support,
                                websiteData: [library.appendingPathComponent("WebKit/\(id)", isDirectory: true),
                                              library.appendingPathComponent("HTTPStorages/\(id)", isDirectory: true),
                                              library.appendingPathComponent("HTTPStorages/\(id).binarycookies"),
                                              library.appendingPathComponent("Caches/\(id)", isDirectory: true)],
                                defaults: .standard, domain: id.isEmpty ? nil : id)
            #if DEBUG
            // A debug copy with a data folder of its own shares the dev build's settings and site data: only its folder goes.
            if let custom = ProcessInfo.processInfo.environment["KAVOOM_DATA_DIR"], !custom.isEmpty {
                places.websiteData = []
                places.domain = nil
            }
            #endif
            return places
        }
    }

    /// Asks for it, and restarts Kavoom so that's now.
    @MainActor static func eraseAndRelaunch() {
        try? Data().write(to: Paths.support.appendingPathComponent(marker))
        UpdateBackup.relaunch()
    }

    /// At launch, before anything reads Kavoom's data: if starting over was asked for, it all goes to the Trash and an
    /// empty data folder takes its place. True when it did.
    @discardableResult
    static func startOverIfAsked(_ places: Places = .live,
                                 trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> Bool {
        let manager = FileManager.default
        let marker = places.data.appendingPathComponent(marker)
        guard manager.fileExists(atPath: marker.path) else { return false }
        try? manager.removeItem(at: marker)
        if let domain = places.domain, let settings = places.defaults.persistentDomain(forName: domain) {
            (settings as NSDictionary).write(to: places.data.appendingPathComponent(settingsCopy), atomically: true)
            places.defaults.removePersistentDomain(forName: domain)
        }
        for place in [places.data] + places.websiteData where manager.fileExists(atPath: place.path) {
            try? trash(place)
        }
        try? manager.createDirectory(at: places.data, withIntermediateDirectories: true)
        return true
    }
}

import AppKit
import CryptoKit
import os
import WebKit

/// Chrome's DevTools for a tab (docs/devtools-adapter-plan.md): Chrome's frontend, built from a
/// pinned devtools-frontend and shipped inside Mn, talking to the tab's WebKit backend through Mn's translator
/// (DevToolsAdapter/translator.js). WebKit's own Web Inspector stays Mn's ⌥⌘I; this is ⌥⇧⌘I, while it's being built
/// behind a switch: `defaults write <bundle id> ChromeDevTools -bool true`.
enum ChromeDevTools {
    static var defaults: UserDefaults = .standard

    /// Off until the adapter does enough to be useful.
    static var isEnabled: Bool { defaults.bool(forKey: "ChromeDevTools") }

    /// The translator's domains switched on or off by hand (`ChromeDevToolsDomains`, a dictionary of booleans keyed
    /// `target`, `page`, `runtime`, `console`, `dom`, `network`, `css`); the rest keep the translator's defaults.
    static var domainFlags: [String: Bool] { defaults.dictionary(forKey: "ChromeDevToolsDomains") as? [String: Bool] ?? [:] }

    /// The frontend Mn ships, as DevToolsAdapter/frontend-pin.json records it. Change all three together, with
    /// scripts/build-devtools-frontend.sh.
    static let frontendCommit = "3d48567555b6795967c376050698efe2bf4f0f98"
    static let archiveSHA256 = "1d14064ad7595d7ba56df86f070d07c87c3d7aafe7862f1e9a4332af412e6be5"
    static let archiveName = "devtools-frontend"

    /// Where a page's Chrome DevTools is shown.
    enum Mode: String, CaseIterable {
        case window
    }

    /// One session per inspected page, while its DevTools is open, whichever host shows it: the only tabs with a
    /// hidden inspector connection.
    private static var sessions: [ObjectIdentifier: ChromeDevToolsSession] = [:]

    static func session(for page: WKWebView?) -> ChromeDevToolsSession? { page.flatMap { sessions[ObjectIdentifier($0)] } }

    /// ⌥⇧⌘I: opens the page's Chrome DevTools, or brings it forward. Falls back to WebKit's Web Inspector, with a word
    /// why, when the frontend can't be set up.
    static func open(for page: WKWebView?, in controller: BrowserWindowController) {
        guard let page else { return }
        if let session = sessions[ObjectIdentifier(page)] {
            reveal(session)
            return
        }
        let folder: URL
        do {
            folder = try Frontend.installed()
        } catch {
            debugLog("chrome devtools: \(error)")
            Toast.show(String(localized: "Chrome DevTools couldn’t be set up, so the Web Inspector opened instead",
                              comment: "Toast when Chrome DevTools can't start (its files in Mn are damaged); Mn's own Web Inspector opens."),
                       symbol: "exclamationmark.triangle", duration: 4, in: controller)
            WebInspector.show(page)
            return
        }
        // One connection per page: WebKit's inspector, if it's open, makes way.
        if WebInspector.isVisible(page) { WebInspector.close(page) }
        let session = ChromeDevToolsSession(page: page, frontend: folder, mode: .window)
        sessions[ObjectIdentifier(page)] = session
        show(session)
        reveal(session)
    }

    /// Puts the session where its mode says.
    static func show(_ session: ChromeDevToolsSession) {
        if session.windowHost == nil { session.windowHost = ChromeDevToolsWindow(session: session) }
    }

    /// Brings the session's DevTools forward.
    static func reveal(_ session: ChromeDevToolsSession) {
        session.windowHost?.showWindow(nil)
    }

    /// Brings the page's Chrome DevTools forward if it has one open; ⌥⌘I does this rather than open a second inspector.
    @discardableResult
    static func bringForward(for page: WKWebView?) -> Bool {
        guard let session = session(for: page) else { return false }
        reveal(session)
        return true
    }

    static func isOpen(for page: WKWebView?) -> Bool { session(for: page) != nil }

    /// The page's web content process ended: its session reconnects once the page is back.
    static func pageProcessTerminated(_ page: WKWebView) {
        sessions[ObjectIdentifier(page)]?.pageCrashed()
    }

    /// The page's tab is closing: so does its Chrome DevTools, and the hidden connection with it.
    static func pageClosing(_ page: WKWebView?) {
        if let session = session(for: page) { close(session) }
    }

    /// Ends a session: its host goes, then the session itself.
    static func close(_ session: ChromeDevToolsSession) {
        guard sessions[session.pageID] === session else { return }
        sessions[session.pageID] = nil
        session.windowHost?.release()
        session.windowHost = nil
        session.tearDown()
    }

    #if DEBUG
    static var allSessions: [ChromeDevToolsSession] { Array(sessions.values) }
    #endif

    // MARK: The frontend's files

    enum Frontend {
        enum Failure: Error { case missing, hashMismatch(String), unpack(String) }

        /// The unpacked frontend, unpacking the archive in Mn the first time (after checking it's the pinned one).
        static func installed() throws -> URL {
            // Named for the archive, not the commit: a rebuilt archive of the same commit unpacks afresh.
            let folder = Paths.support.appendingPathComponent("DevTools/\(archiveSHA256.prefix(16))", isDirectory: true)
            let files = folder.appendingPathComponent(archiveName, isDirectory: true)
            let marker = folder.appendingPathComponent(".complete")
            if FileManager.default.fileExists(atPath: marker.path) { return files }

            guard let archive = Bundle.main.url(forResource: archiveName, withExtension: "tar.xz") else { throw Failure.missing }
            let data = try Data(contentsOf: archive, options: .mappedIfSafe)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == archiveSHA256 else { throw Failure.hashMismatch(digest) }

            let staging = folder.deletingLastPathComponent().appendingPathComponent(".unpacking-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-xJf", archive.path, "-C", staging.path]
            tar.standardError = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else { throw Failure.unpack("tar exited \(tar.terminationStatus)") }

            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staging.appendingPathComponent(archiveName), to: files)
            try Data().write(to: marker)
            return files
        }
    }
}

extension Logger {
    /// Chrome DevTools' notable events, in the unified log in every build (`log stream --predicate 'category == "devtools"'`).
    static let devTools = Logger(subsystem: "com.mbezruchko.mn", category: "devtools")
}

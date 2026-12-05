import Foundation
import Testing
@testable import Kavoom

/// Starting over moves Kavoom's data, the sites' data and its settings out of the way, and only when it was asked for.
struct StartOverTests {
    private struct Room {
        let root: URL
        let data: URL
        let webKit: URL
        let cookies: URL
        let trash: URL
        let domain: String
        let defaults: UserDefaults

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("StartOver-\(UUID().uuidString)", isDirectory: true)
            data = root.appendingPathComponent("Kavoom", isDirectory: true)
            webKit = root.appendingPathComponent("WebKit/app", isDirectory: true)
            cookies = root.appendingPathComponent("HTTPStorages/app.binarycookies")
            trash = root.appendingPathComponent("Trash", isDirectory: true)
            for folder in [data, webKit, trash, cookies.deletingLastPathComponent()] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data("{}".utf8).write(to: data.appendingPathComponent("Library.json"))
            try Data("site".utf8).write(to: webKit.appendingPathComponent("Default"))
            try Data("cookie".utf8).write(to: cookies)
            domain = "StartOverTests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: domain)!
            defaults.set(true, forKey: "ImportOfferDismissed")
        }

        var places: StartOver.Places { StartOver.Places(data: data, websiteData: [webKit, cookies], defaults: defaults, domain: domain) }

        func run() -> Bool {
            StartOver.startOverIfAsked(places) { url in
                try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            }
        }

        func clean() {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func everythingGoesToTheTrashWhenAsked() throws {
        let room = try Room()
        defer { room.clean() }
        try Data().write(to: room.data.appendingPathComponent(StartOver.marker))
        #expect(room.run())
        let left = try FileManager.default.contentsOfDirectory(atPath: room.data.path)
        #expect(left.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: room.webKit.path))
        #expect(!FileManager.default.fileExists(atPath: room.cookies.path))
        let trashed = room.trash.appendingPathComponent("Kavoom", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: trashed.appendingPathComponent("Library.json").path))
        #expect(!FileManager.default.fileExists(atPath: trashed.appendingPathComponent(StartOver.marker).path))
        #expect(FileManager.default.fileExists(atPath: room.trash.appendingPathComponent("app.binarycookies").path))
        let settings = NSDictionary(contentsOf: trashed.appendingPathComponent(StartOver.settingsCopy))
        #expect(settings?["ImportOfferDismissed"] as? Bool == true)
        #expect(room.defaults.persistentDomain(forName: room.domain)?["ImportOfferDismissed"] == nil)
    }

    @Test func nothingMovesUnlessAsked() throws {
        let room = try Room()
        defer { room.clean() }
        #expect(!room.run())
        #expect(FileManager.default.fileExists(atPath: room.data.appendingPathComponent("Library.json").path))
        #expect(FileManager.default.fileExists(atPath: room.webKit.path))
        #expect(room.defaults.bool(forKey: "ImportOfferDismissed"))
    }
}

import AppKit
import Foundation
import Testing
import SQLite3
import UniformTypeIdentifiers
@testable import Kavoom

/// Known answers made outside Kavoom (Python's PBKDF2 and openssl), so these check Chromium's real scheme,
/// not just that our code agrees with itself.
struct ChromiumDecryptionTests {
    static let secret = Data("test-safe-storage".utf8)
    static let expectedKey = "a2b53d31770eef94e94ed19844dc81a6"
    static let ciphertext = "751fea0f50ed76f1cfb47f4dd563c320426418d5db20e6d550bbc91fa4e302d9"

    @Test func derivesChromiumsKey() {
        #expect(ChromiumImporter.deriveKey(Self.secret).hex == Self.expectedKey)
    }

    @Test func decryptsAV10Value() throws {
        let value = Data("v10".utf8) + Data(hex: Self.ciphertext)
        let password = try #require(ChromiumImporter.decrypt(value, key: ChromiumImporter.deriveKey(Self.secret)))
        #expect(password.matches(SecretString("mn-test-password")))
    }

    @Test func refusesTheWrongKeyAndOtherFormats() {
        let value = Data("v10".utf8) + Data(hex: Self.ciphertext)
        #expect(ChromiumImporter.decrypt(value, key: ChromiumImporter.deriveKey(Data("wrong".utf8)))?.matches(SecretString("mn-test-password")) != true)
        #expect(ChromiumImporter.decrypt(Data("v11".utf8) + Data(hex: Self.ciphertext), key: ChromiumImporter.deriveKey(Self.secret)) == nil)
    }

    /// A password file with one login that opens, one that won't, and a sign-in with no password: the one that
    /// won't is counted, so the import can say so instead of quietly bringing fewer.
    @Test func countsPasswordsThatWontOpen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mn-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Login Data")
        let good = "76313" + "0" + Self.ciphertext  // "v10" + the known ciphertext
        let bad = "763130" + String(repeating: "ab", count: 32)
        let sql = """
        CREATE TABLE logins (origin_url TEXT, username_value TEXT, password_value BLOB, date_created INTEGER, date_password_modified INTEGER, blacklisted_by_user INTEGER);
        INSERT INTO logins VALUES ('https://example.com/login', 'a', X'\(good)', 0, 0, 0);
        INSERT INTO logins VALUES ('https://example.com/login', 'b', X'\(bad)', 0, 0, 0);
        INSERT INTO logins VALUES ('https://example.com/login', 'c', X'', 0, 0, 0);
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [file.path, sql]
        try process.run()
        process.waitUntilExit()
        let read = ChromiumImporter.logins(at: file, key: ChromiumImporter.deriveKey(Self.secret))
        #expect(read.logins.map(\.username) == ["a"])
        #expect(read.unreadable == 1)
    }

    @Test func convertsChromiumTime() {
        // 2026-01-01 00:00:00 UTC in microseconds since 1601.
        let date = ChromiumImporter.date(13_411_699_200_000_000)
        #expect(date == ISO8601DateFormatter().date(from: "2026-01-01T00:00:00Z"))
        #expect(ChromiumImporter.date(0) == nil)
    }
}

private extension Data {
    init(hex: String) {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self = data
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

struct CSVImportTests {
    func logins(_ text: String) throws -> (CSVImporter.Format, [ImportBatch.Login]) {
        guard case .success(let (format, batch)) = CSVImporter.parse(text) else { throw CSVImporter.Failure.unknownFormat }
        return (format, batch.logins)
    }

    @Test func readsApplePasswords() throws {
        let (format, logins) = try logins("Title,URL,Username,Password,Notes,OTPAuth\ngithub.com,https://github.com/,octo,p@ss,\"line one\nline two\",otpauth://totp/x\n")
        #expect(format == .applePasswords)
        #expect(logins.count == 1)
        #expect(logins[0].username == "octo")
        #expect(logins[0].password.matches(SecretString("p@ss")))
        #expect(logins[0].notes == "line one\nline two")
        #expect(logins[0].otpAuth == "otpauth://totp/x")
    }

    @Test func readsChromeWithQuotesAndCommas() throws {
        let (format, logins) = try logins("name,url,username,password,note\r\nExample,https://example.com,\"a, b\",\"he said \"\"hi\"\"\",\r\n")
        #expect(format == .chrome)
        #expect(logins[0].username == "a, b")
        #expect(logins[0].password.matches(SecretString("he said \"hi\"")))
    }

    /// Imported bookmarks keep their folders, nested as they were, and pages in the same folder share it.
    @Test func bookmarkFoldersComeOver() {
        let ids = (0..<4).map { _ in UUID() }
        let folders = Library.filed(ids, paths: [["Work"], ["Work", "Docs"], [], ["Work"]], into: [])
        #expect(folders.count == 2)
        let work = folders.first { $0.name == "Work" }, docs = folders.first { $0.name == "Docs" }
        #expect(work?.parentID == nil)
        #expect(docs?.parentID == work?.id)
        #expect(work?.bookmarkIDs == [ids[0], ids[3]])
        #expect(docs?.bookmarkIDs == [ids[1]])
        #expect(Library.filed([UUID()], paths: [["A", "B", "C", "D", "E", "F"]], into: []).count == 6)
    }

    /// Firefox's bookmarks come with their folders, its own roots left out.
    @Test func firefoxBookmarksKeepTheirFolders() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        sqlite3_exec(db, """
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT);
        CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, guid TEXT);
        INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 'root________');
        INSERT INTO moz_bookmarks VALUES (3, 2, NULL, 1, 0, 'toolbar', 'toolbar_____');
        INSERT INTO moz_bookmarks VALUES (10, 2, NULL, 3, 0, 'Work', 'aaaaaaaaaaaa');
        INSERT INTO moz_bookmarks VALUES (11, 2, NULL, 10, 0, 'Docs', 'bbbbbbbbbbbb');
        INSERT INTO moz_places VALUES (1, 'https://a.test/'), (2, 'https://b.test/'), (3, 'https://c.test/');
        INSERT INTO moz_bookmarks VALUES (20, 1, 1, 3, 1, 'Top', 'cccccccccccc');
        INSERT INTO moz_bookmarks VALUES (21, 1, 2, 10, 1, 'In Work', 'dddddddddddd');
        INSERT INTO moz_bookmarks VALUES (22, 1, 3, 11, 0, 'In Docs', 'eeeeeeeeeeee');
        """, nil, nil, nil)
        sqlite3_close(db)
        let found = Dictionary(uniqueKeysWithValues: FirefoxImporter.bookmarks(at: file).map { ($0.title, $0.folders) })
        #expect(found["Top"] == [])
        #expect(found["In Work"] == ["Work"])
        #expect(found["In Docs"] == ["Work", "Docs"])
    }

    /// What Passwords › Export writes comes back whole, one-time codes included.
    @Test func readsKavoomsOwnExport() throws {
        let (format, logins) = try logins("name,url,username,password,note,otpauth\nGitHub,https://github.com,octo,p,,otpauth://totp/x\n")
        #expect(format == .chrome)
        #expect(logins[0].otpAuth == "otpauth://totp/x")
    }

    @Test func readsFirefoxBitwardenAndLastPass() throws {
        #expect(try logins("\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\",\"timeCreated\",\"timeLastUsed\",\"timePasswordChanged\"\n\"https://a.test\",\"u\",\"p\",,\"https://a.test\",\"{1}\",\"1\",\"1\",\"1\"").0 == .firefox)
        #expect(try logins("folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n,,login,A,,,0,https://a.test,u,p,").0 == .bitwarden)
        #expect(try logins("url,username,password,totp,extra,name,grouping,fav\nhttps://a.test,u,p,,,A,,0").0 == .lastPass)
    }

    @Test func leavesOutRowsWithoutAWebsiteOrPassword() {
        guard case .success(let (_, batch)) = CSVImporter.parse("name,url,username,password\nA,https://a.test,u,p\nB,,u,p\nC,https://c.test,u,\n") else {
            Issue.record("didn't parse"); return
        }
        #expect(batch.logins.count == 1)
        #expect(batch.problems.count == 1)
    }

    /// Kavoom's export prefixes formula-like text with ' (PasswordExport.field); importing removes it.
    @Test func mnsOwnExportComesBackAsItWas() throws {
        let row = ["Site", "https://a.test", "=sam", "-pw", "@note", "'quoted"].map { PasswordExport.field($0, neutralized: $0 != "-pw") }
        let (format, own) = try logins("name,url,username,password,note,otpauth\n" + row.joined(separator: ",") + "\n")
        #expect(format == .chrome)
        #expect(own[0].username == "=sam")
        #expect(own[0].password.matches(SecretString("-pw")))
        #expect(own[0].notes == "@note")
        #expect(own[0].otpAuth == "'quoted")
        // Other apps' files are taken as written.
        let (_, other) = try logins("name,url,username,password,note\nSite,https://a.test,'=sam,p,\n")
        #expect(other[0].username == "'=sam")
    }

    @Test func refusesAnUnknownFile() {
        if case .success = CSVImporter.parse("a,b,c\n1,2,3") { Issue.record("should not parse") }
    }
}

/// Against a profile built outside Kavoom by scripts/make_firefox_fixture.py from NSS's formats.
struct FirefoxDecryptionTests {
    var profile: URL {
        get throws {
            let key4 = try #require(Bundle(for: FixtureMarker.self).url(forResource: "key4", withExtension: "db"))
            return key4.deletingLastPathComponent()
        }
    }

    @Test func unwrapsTheLoginKeyWithNoPrimaryPassword() throws {
        guard case .success(let key) = FirefoxImporter.key(in: try profile, primaryPassword: "") else { Issue.record("no key"); return }
        #expect(key == Data(100..<124))
    }

    @Test func decryptsALogin() throws {
        guard case .success(let key) = FirefoxImporter.key(in: try profile, primaryPassword: "") else { Issue.record("no key"); return }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: try profile.appendingPathComponent("logins.json"))) as? [String: Any]
        let login = try #require((json?["logins"] as? [[String: Any]])?.first)
        let user = try #require(FirefoxImporter.decryptField(login["encryptedUsername"] as! String, key: key))
        let password = try #require(FirefoxImporter.decryptField(login["encryptedPassword"] as! String, key: key))
        #expect(user.matches(SecretString("octocat")))
        #expect(password.matches(SecretString("mn-firefox-test")))
    }

    /// One primary password is typed for every profile; a profile without one still opens, whatever was typed.
    @Test func aProfileWithoutAPrimaryPasswordOpensWhateverWasTyped() throws {
        guard case .success(let key) = FirefoxImporter.key(in: try profile, primaryPassword: "another profile's") else {
            Issue.record("a profile with no primary password must open"); return
        }
        #expect(key == Data(100..<124))
    }
}

private final class FixtureMarker {}

struct SafariExportTests {
    @Test func decodesEntitiesInBookmarks() {
        #expect(BookmarksHTML.decodeEntities("Tom &amp; Jerry&#39;s &#x263A; &lt;b&gt;") == "Tom & Jerry's ☺ <b>")
        #expect(BookmarksHTML.decodeEntities("a?x=1&amp;y=2") == "a?x=1&y=2")
        #expect(BookmarksHTML.decodeEntities("R&D & more &bogus;") == "R&D & more &bogus;")
    }
}

/// bookmarks.html import (#330): pages with folders, as Firefox and Safari export them.
struct BookmarksHTMLTests {
    static func fixture(_ name: String) throws -> URL {
        try #require(Bundle(for: FixtureMarker.self).url(forResource: name, withExtension: "html"))
    }

    static func summary(_ bookmarks: [ImportBatch.Bookmark]) -> [String] {
        bookmarks.map { ($0.folders + [$0.title]).joined(separator: " / ") }
    }

    /// Firefox/LibreWolf: roots flattened, nesting and entities kept, feeds and non-web links skipped.
    @Test func readsAFirefoxExport() throws {
        let batch = BookmarksHTML.read(try Self.fixture("firefox-bookmarks"))
        #expect(batch.problems.isEmpty)
        #expect(Self.summary(batch.bookmarks) == ["Get Help", "LibreWolf / LibreWolf", "GitHub", "Work / Docs & Notes / Tom & Jerry's — docs",
                                                  "Work / Plan", "untitled.example.net", "中文页面"])
        #expect(batch.bookmarks[3].url.absoluteString == "https://example.com/a?x=1&y=2")
        #expect(batch.bookmarks[6].url.host() == "example.com")
    }

    /// Safari: no outer list, roots flattened, Reading List skipped.
    @Test func readsASafariExport() throws {
        let batch = BookmarksHTML.read(try Self.fixture("safari-bookmarks"))
        #expect(Self.summary(batch.bookmarks) == ["Apple", "Reading / Example Net", "In the menu", "Travel / Maps",
                                                  "Travel / \(String(localized: "Folder", comment: "Name of an imported folder that had none.")) / Trains"])
    }

    /// Chrome/Edge style, with lowercase tags and missing closing tags.
    @Test func readsAChromeExport() {
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <TITLE>Bookmarks</TITLE><H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1" LAST_MODIFIED="2" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
            <DL><p>
                <dt><a href='https://a.example/' add_date=1>A
                <DT><H3>Empty</H3>
                <DT><H3>Full</H3>
                <DL><p><DT><A HREF="https://b.example/">B</A></DL><p>
            </DL><p>
            <DT><A HREF="https://c.example/">C</A>
        </DL><p>
        """
        #expect(Self.summary(BookmarksHTML.bookmarks(in: html)) == ["A", "Full / B", "C"])
    }

    @Test func aFileWithoutBookmarksIsAProblem() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString).html")
        try Data("<html><body><p>Hello</p></body></html>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let batch = BookmarksHTML.read(file)
        #expect(batch.bookmarks.isEmpty)
        #expect(batch.problems.count == 1)
    }

    /// Goes into one new space, like a browser import.
    @Test func goesIntoASpaceOfItsOwn() throws {
        let bookmarks = BookmarksHTML.read(try Self.fixture("firefox-bookmarks")).bookmarks
        let plan = ImportCoordinator.plan(bookmarks, source: "bookmarks.html", in: [SpaceInfo(name: "Personal", color: .sky)],
                                          on: Profile.defaultID, profileOf: { _ in Profile.defaultID })
        #expect(plan.count == 1)
        #expect(plan.first?.space == nil)
        #expect(plan.first?.name.contains("bookmarks.html") == true)
        #expect(plan.first?.new.count == bookmarks.count)
    }
}

/// Importing the same profile again: what its space already has stays once, and a space deleted since comes back.
struct ImportAgainTests {
    /// "From Chrome (A)", in whichever language the Mac reads.
    static var name: String { ImportCoordinator.placement(for: nil, source: "Chrome (A)", in: [], on: Profile.defaultID, profileOf: { _ in Profile.defaultID }).name }
    static let bookmarks = [ImportBatch.Bookmark(url: URL(string: "https://example.com/")!, title: "Example"),
                            ImportBatch.Bookmark(url: URL(string: "https://example.org/")!, title: "Example Org", folders: ["Work"])]
    static let personal = SpaceInfo(name: "Personal", color: .sky)

    /// The space as an import of `bookmarks` leaves it.
    static func imported(_ new: [ImportBatch.Bookmark]) -> SpaceInfo {
        var space = SpaceInfo(name: name, color: .mint)
        space.bookmarks = new.map { Bookmark(url: $0.url, title: $0.title) }
        return space
    }

    /// Where "Chrome (A)"'s bookmarks go among `spaces`, all on the first profile.
    static func place(_ spaces: [SpaceInfo]) -> SpaceInfo? {
        let place = ImportCoordinator.placement(for: nil, source: "Chrome (A)", in: spaces, on: Profile.defaultID, profileOf: { _ in Profile.defaultID })
        #expect(place.name.contains("Chrome (A)"))
        return place.space
    }

    @Test func aDeletedSpaceComesBackWithItsPages() {
        #expect(Self.place([Self.personal]) == nil)
        let first = ImportCoordinator.merged(Self.bookmarks, into: nil)
        #expect(first.count == 2)
        // Deleted: only Personal is left, so all of it is new again, its folder too.
        let space = Self.imported(first)
        let left = [Self.personal, space].filter { $0.id != space.id }
        #expect(Self.place(left) == nil)
        let again = ImportCoordinator.merged(Self.bookmarks, into: Self.place(left))
        #expect(again.map(\.title) == ["Example", "Example Org"])
        #expect(again.last?.folders == ["Work"])
    }

    @Test func importingTwiceAddsNothingTwice() {
        let space = Self.imported(ImportCoordinator.merged(Self.bookmarks, into: nil))
        let same = ImportBatch.Bookmark(url: URL(string: "http://www.example.com")!, title: "Same page")
        let found = Self.place([Self.personal, space])
        #expect(found?.id == space.id)
        #expect(ImportCoordinator.merged(Self.bookmarks + [same], into: found).isEmpty)
    }

    /// History brought over again says nothing new came, not every page once more.
    @Test func historyAgainCountsOnlyNewPages() {
        let store = HistoryStore(path: ":memory:")
        let visits = [(URL(string: "https://example.com/")!, "Example", 2, Date()), (URL(string: "https://example.org/")!, "Org", 1, Date())]
        #expect(store.importVisits(visits) == 2)
        #expect(store.importVisits(visits) == 0)
        #expect(store.importVisits(visits + [(URL(string: "https://example.net/")!, "Net", 1, Date())]) == 1)
    }

    /// A finished Import window asked for again starts over, so importing again really imports.
    @Test func aFinishedImportWindowStartsOver() {
        #expect(ImportWindowController.startsOver(.done))
        #expect(!ImportWindowController.startsOver(.choose))
        #expect(!ImportWindowController.startsOver(.importing))
        #expect(!ImportWindowController.startsOver(nil))
    }
}

/// The Import window laid out with no browser, with some, and going from one to the other: everything it shows has
/// a place of its own. With none found, its choices once drew piled in the top-left corner (#212).
@MainActor
struct ImportLayoutTests {
    /// Made-up files, so no run reads a real browser's folders.
    static func files(_ count: Int) -> [ImportCoordinator.Source] {
        (0..<count).map { ImportCoordinator.fileSource(FileManager.default.temporaryDirectory.appendingPathComponent("mn-layout-\($0).csv")) }
    }

    /// The view's own subviews plus those in the scrolling body between heading and buttons.
    static func laidOut(_ view: ImportView, height: CGFloat = 2000) -> [NSView] {
        view.frame = NSRect(x: 0, y: 0, width: 560, height: height)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        let own = view.subviews.filter { !$0.isHidden }
        let body = own.compactMap { ($0 as? NSScrollView)?.documentView }.flatMap { $0.subviews.filter { !$0.isHidden } }
        return own.filter { !($0 is NSScrollView) } + body
    }

    /// A view's frame in window coordinates.
    static func place(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

    static func expectNothingPiled(_ shown: [NSView], sourceLocation: SourceLocation = #_sourceLocation) {
        for view in shown {
            #expect(view.frame.width > 0 && view.frame.height > 0, "\(type(of: view)) has no size", sourceLocation: sourceLocation)
        }
        for (i, a) in shown.enumerated() {
            for b in shown[(i + 1)...] {
                #expect(!place(a).intersects(place(b)), "\(type(of: a)) \(place(a)) overlaps \(type(of: b)) \(place(b))", sourceLocation: sourceLocation)
            }
        }
    }

    /// Tall content scrolls and Import stays visible at the bottom (#293).
    @Test func importStaysInViewWhenTheContentIsTall() throws {
        let view = ImportView(presentation: .window, detect: { Self.files(12) })
        for height: CGFloat in [2000, 520, 360] {
            // Scrolled rows run under the buttons clipped, so they're checked laid out whole.
            let shown = Self.laidOut(view, height: height)
            if height == 2000 { Self.expectNothingPiled(shown) }
            let primary = try #require(view.subviews.first { $0 is PrimaryButton })
            let scroll = try #require(view.subviews.first { $0 is NSScrollView } as? NSScrollView)
            let content = try #require(scroll.documentView)
            #expect(!primary.isHidden)
            #expect(primary.frame.maxY <= view.bounds.height, "Import ends at \(primary.frame.maxY) in a view \(view.bounds.height) tall")
            #expect(primary.frame.minY >= scroll.frame.maxY, "Import overlaps the body")
            let list = try #require(content.subviews.first { $0 is NSScrollView } as? NSScrollView)
            let rows = try #require(list.documentView)
            if view.naturalHeight <= height {
                // Everything fits: no scrolling.
                #expect(content.frame.height == scroll.frame.height)
                #expect(rows.frame.height == list.frame.height)
            } else {
                // The browser list scrolls first so the choices stay visible.
                #expect(rows.frame.height > list.frame.height)
            }
            if height == 520 {
                let pill = try #require(content.subviews.first { $0 is ChoicePill && !$0.isHidden })
                #expect(pill.frame.maxY <= scroll.frame.height, "The choices are scrolled out of view")
            }
            if height == 360 {
                // Too short even for that: everything scrolls.
                #expect(content.frame.height > scroll.frame.height)
            }
        }
        #expect(view.naturalHeight > 520)
    }

    /// A row's keyboard focus ring reaches outside it: the list leaves it that room on every side, so the ring isn't
    /// cut at the list's edges (the first row's top, the sides), and the rows stay as wide as the rest of the column.
    @Test func theListLeavesARowsFocusRingRoom() throws {
        let view = ImportView(presentation: .window, detect: { Self.files(3) })
        _ = Self.laidOut(view)
        let scroll = try #require(view.subviews.first { $0 is NSScrollView } as? NSScrollView)
        let body = try #require(scroll.documentView)
        let list = try #require(body.subviews.first { $0 is NSScrollView } as? NSScrollView)
        let rows = try #require(list.documentView).subviews.filter { !$0.isHidden }
        #expect(rows.count >= 3)
        let ring = ImportView.focusRingReach
        for row in rows {
            // Neither the list nor the body around it, which the list can start, cuts it.
            #expect(list.bounds.contains(list.convert(row.bounds.insetBy(dx: -ring, dy: -ring), from: row)))
            #expect(scroll.bounds.contains(scroll.convert(row.bounds.insetBy(dx: -ring, dy: -ring), from: row)))
            #expect(row.frame.width == list.frame.width - ring * 2)
        }
    }

    @Test func noBrowsersShowsTheEmptyStateAndNoChoices() {
        let view = ImportView(presentation: .window, detect: { [] })
        let shown = Self.laidOut(view)
        Self.expectNothingPiled(shown)
        #expect(shown.contains { $0 is ImportEmptyState })
        #expect(!shown.contains { $0 is ChoicePill })
        #expect(view.foundNone)
    }

    @Test func oneAndManyBrowsersShowTheirChoices() {
        for count in [1, 6] {
            let view = ImportView(presentation: .window, detect: { Self.files(count) })
            let shown = Self.laidOut(view)
            Self.expectNothingPiled(shown)
            #expect(!shown.contains { $0 is ImportEmptyState })
            #expect(shown.contains { $0 is ChoicePill })
        }
    }

    @Test func goingFromNoneToSomeAndBackLaysOutAgain() {
        var found: [ImportCoordinator.Source] = []
        let view = ImportView(presentation: .window, detect: { found })
        Self.expectNothingPiled(Self.laidOut(view))
        found = Self.files(2)
        view.reloadSources()
        let some = Self.laidOut(view)
        Self.expectNothingPiled(some)
        #expect(!some.contains { $0 is ImportEmptyState })
        #expect(some.contains { $0 is ChoicePill })
        found = []
        view.reloadSources()
        let none = Self.laidOut(view)
        Self.expectNothingPiled(none)
        #expect(none.contains { $0 is ImportEmptyState })
        #expect(!none.contains { $0 is ChoicePill })
    }
}

/// The table of browsers Kavoom reads: each one once, and passwords only where the Keychain item is known (#41).
struct BrowserTableTests {
    static var chromium: [ChromiumImporter.Browser] { ChromiumImporter.browsers }
    static var firefox: [FirefoxImporter.Browser] { FirefoxImporter.browsers }

    /// Two entries for one app or one folder would list a browser twice and import it twice.
    @Test func everyBrowserOnce() {
        let bundleIDs = Self.chromium.flatMap(\.bundleIDs) + Self.firefox.flatMap(\.bundleIDs)
        #expect(Set(bundleIDs).count == bundleIDs.count)
        let roots = Self.chromium.map(\.root) + Self.firefox.map(\.root)
        #expect(Set(roots).count == roots.count)
        // A source is known by its name.
        let names = Self.chromium.map(\.name) + Self.firefox.map(\.name)
        #expect(Set(names).count == names.count)
    }

    /// A folder under Application Support, never a path out of it, and a bundle id shaped like one.
    @Test func plausibleFoldersAndBundleIDs() {
        let entries = Self.chromium.map { ($0.root, $0.bundleIDs) } + Self.firefox.map { ($0.root, $0.bundleIDs) }
        for (root, bundleIDs) in entries {
            #expect(!root.isEmpty && !root.hasPrefix("/") && !root.hasSuffix("/") && !root.split(separator: "/").contains(".."), "\(root)")
            #expect(!bundleIDs.isEmpty)
            for id in bundleIDs { #expect(id.split(separator: ".").count >= 3 && !id.contains(" "), "\(id)") }
        }
    }

    @Test func newBrowsersReadFromTheirOwnFolders() throws {
        func entry(_ name: String) throws -> ChromiumImporter.Browser { try #require(Self.chromium.first { $0.name == name }) }
        let helium = try entry("Helium")
        #expect(helium.root == "net.imput.helium" && helium.bundleIDs == ["net.imput.helium"])
        #expect(helium.safeStorage == ChromiumImporter.SafeStorage(service: "Helium Storage Key", account: "Helium"))
        let comet = try entry("Comet")
        #expect(comet.root == "Comet" && comet.bundleIDs == ["ai.perplexity.comet"])
        #expect(try entry("Chromium").bundleIDs.contains("io.ungoogled-software.ungoogled-chromium"))
        #expect(try entry("Chrome Canary").safeStorage == entry("Chrome").safeStorage)
        #expect(try entry("Brave Nightly").root == "BraveSoftware/Brave-Browser-Nightly")
        #expect(try entry("Yandex").safeStorage?.service == "Yandex Safe Storage")
        let firefox = try #require(Self.firefox.first { $0.name == "Firefox" })
        #expect(firefox.bundleIDs.first == "org.mozilla.firefox" && firefox.bundleIDs.contains("org.mozilla.firefoxdeveloperedition"))
    }

    /// Only these have no known Keychain item: their passwords and sign-ins stay behind, the rest still comes.
    @Test func unknownKeychainItemsBringNoPasswords() throws {
        #expect(Set(Self.chromium.filter { $0.safeStorage == nil }.map(\.name)) == ["Comet", "Thorium"])
        let comet = try #require(Self.chromium.first { $0.name == "Comet" })
        let offers = ImportCoordinator.Source(kind: .chromium(comet), name: comet.name, bundleID: comet.bundleID).offers
        #expect(!offers.contains(.passwords) && !offers.contains(.signIns))
        #expect(offers.contains(.bookmarks) && offers.contains(.history) && offers.contains(.extensions))
        // Never asks the Keychain for an item it only guessed.
        guard case .failure(.missing) = ChromiumImporter.safeStorageKey(comet) else { Issue.record("asked the Keychain for Comet"); return }
        let chrome = try #require(Self.chromium.first { $0.name == "Chrome" })
        #expect(ImportCoordinator.Source(kind: .chromium(chrome), name: chrome.name, bundleID: chrome.bundleID).offers.contains(.passwords))
    }
}

/// Dia's Markdown export: its spaces, their Favorites and pinned tabs in folders.
@MainActor
struct DiaExportTests {
    static let sample = """
    # Work

    ## Favorites
    - https://mail.example.com/mail/u/0/#inbox
    - [Calendar](https://calendar.example.com/)

    ## Tabs
    - https://example.com/loose

    ### Reading
    - https://news.example.org/story?id=1
    #### Later
    - Long read — https://blog.example.net/post
    ### Empty

    ### Tools ###
    1. <https://tools.example.com/>
    - chrome://settings
    - not a link

    # Home
    ## Tabs
    - https://recipes.example.com/
    """

    @Test func readsSpacesFavoritesAndFolders() throws {
        let export = try #require(DiaExport.parse(Self.sample, name: "Export"))
        #expect(export.spaces.map(\.name) == ["Work", "Home"])
        #expect(export.favorites.map(\.url.absoluteString) == ["https://mail.example.com/mail/u/0/#inbox", "https://calendar.example.com/"])
        #expect(export.favorites.map(\.title) == ["mail.example.com", "Calendar"])
        let work = export.spaces[0]
        #expect(work.folders.map(\.name) == ["Reading", "Later", "Empty", "Tools"])
        // Later is inside Reading; the rest sit among the pinned tabs.
        #expect(work.folders.map(\.parent) == [nil, 0, nil, nil])
        #expect(work.pages.map(\.url.absoluteString) == ["https://example.com/loose", "https://news.example.org/story?id=1",
                                                        "https://blog.example.net/post", "https://tools.example.com/"])
        #expect(work.pages.map(\.folder) == [nil, 0, 1, 3])
        #expect(work.pages[2].title == "Long read")
        #expect(export.spaces[1].pages.map { $0.url.host() } == ["recipes.example.com"])
    }

    @Test func pagesBeforeAnySpaceGoInOneNamedForTheFile() throws {
        let export = try #require(DiaExport.parse("Saved:\n- https://example.com/\n* https://example.org/", name: "Links"))
        #expect(export.spaces.map(\.name) == ["Links"])
        #expect(export.spaces[0].pages.count == 2)
    }

    @Test func aFileWithNoPagesIsNotAnExport() {
        #expect(DiaExport.parse("# Notes\n\nNothing here but words, and chrome://flags.", name: "Notes") == nil)
        #expect(DiaExport.parse("", name: "Empty") == nil)
    }

    @Test func headingsAndLinks() {
        #expect(DiaExport.heading("## Tabs")! == (2, "Tabs"))
        #expect(DiaExport.heading("### C#")! == (3, "C#"))
        #expect(DiaExport.heading("#hashtag") == nil)
        #expect(DiaExport.link("- https://example.com/a b")?.0.absoluteString == "https://example.com/a")
        #expect(DiaExport.link("- [Docs](https://docs.example.com/ \"Docs\")")?.1 == "Docs")
        #expect(DiaExport.link("- ftp://example.com/") == nil)
    }

    /// Each space gets a color not used yet, its pages are pinned in their folders, and a folder with no pages doesn't
    /// come over.
    @Test func becomesASidebarToImport() throws {
        let export = try #require(DiaExport.parse(Self.sample, name: "Export"))
        let taken = SpaceColor.next(unused: [])
        let sidebar = DiaExport.sidebar(export, colors: [taken])
        #expect(sidebar.spaces.map(\.name) == ["Work", "Home"])
        #expect(!sidebar.spaces.map(\.color).contains(taken))
        #expect(Set(sidebar.spaces.map(\.color)).count == 2)
        #expect(sidebar.favorites.count == 2)
        let work = sidebar.spaces[0]
        let folders = try #require(work.folders)
        #expect(folders.map(\.name) == ["Reading", "Later", "Tools"])
        #expect(folders[1].parentID == folders[0].id)
        #expect(work.bookmarks.count == 4)
        #expect(folders[2].bookmarkIDs == [work.bookmarks[3].id])
        #expect(sidebar.spaces[1].folders == nil)
    }

    /// Each space keeps its own Favorites: in Dia, each is a profile with its own.
    @Test func eachSpaceKeepsItsOwnFavorites() throws {
        let export = try #require(DiaExport.parse(Self.sample + "\n## Favorites\n- https://home.example.com/", name: "Export"))
        #expect(export.spaces.map { $0.favorites.map { $0.url.host() } } == [["mail.example.com", "calendar.example.com"], ["home.example.com"]])
        #expect(export.favorites.count == 3)
    }

    /// Dia's first space comes over on the profile chosen; every other one, with its Favorites, on a profile of its
    /// own named after it.
    @Test func everySpaceButTheFirstIsAProfileOfItsOwn() throws {
        let export = try #require(DiaExport.parse(Self.sample + "\n## Favorites\n- https://home.example.com/", name: "Export"))
        let sidebar = DiaExport.sidebar(export)
        #expect(sidebar.profilesInUse == ["Home"])
        #expect(sidebar.names == ["Home": "Home"])
        #expect(sidebar.profile(of: sidebar.spaces[0].id) == nil)
        #expect(sidebar.profile(of: sidebar.spaces[1].id) == "Home")
        #expect(sidebar.favoriteGroups.map(\.profile) == [nil, "Home"])
        #expect(sidebar.favoriteGroups.map { $0.favorites.map { $0.url.host() } } == [["mail.example.com", "calendar.example.com"], ["home.example.com"]])
        // Dia's first profile known by name (from Dia's own folder): that space is the one that isn't apart.
        let named = DiaExport.sidebar(export, first: "HOME")
        #expect(named.profilesInUse == ["Work"])
        #expect(named.profile(of: named.spaces[1].id) == nil)
        // A name that isn't there: the first space, as before.
        #expect(DiaExport.sidebar(export, first: "Gone").profilesInUse == ["Home"])
        // One space: no profile of its own.
        let one = try #require(DiaExport.parse("# Work\n## Favorites\n- https://mail.example.com/\n## Tabs\n- https://example.com/", name: "Export"))
        #expect(DiaExport.sidebar(one).profilesInUse.isEmpty)
    }

    /// From Dia's folder, each profile but its first goes to the profile here with its name, or one made for it when
    /// it brings bookmarks (a space): one bringing only sign-ins or history isn't made a profile that stands empty.
    @Test func diaProfilesGoToProfilesOfTheirName() {
        let labels: [(folder: String, name: String)] = [("Profile 1", "PERSONAL"), ("Default", "SWIFT"), ("Profile 2", "SETI"), ("Profile 3", "Timaci"), ("Profile 4", "Old")]
        let seti = ProfileInfo(id: UUID(), name: "Seti")
        let profiles = [ProfileInfo(id: Profile.defaultID), seti]
        var made: [String] = []
        let ids = [UUID(), UUID()]
        let targets = ImportCoordinator.diaTargets(labels, bringing: ["Default", "Profile 1", "Profile 2", "Profile 3"],
                                                   withBookmarks: ["Default", "Profile 1", "Profile 2"], profiles: profiles,
                                                   make: { made.append($0); return ids[made.count - 1] })
        #expect(made == ["PERSONAL"])
        #expect(targets == ["Profile 1": ids[0], "Profile 2": seti.id])
        // Without making any: only the ones there already.
        let found = ImportCoordinator.diaTargets(labels, bringing: ["Profile 1", "Profile 2"], withBookmarks: ["Profile 1", "Profile 2"],
                                                 profiles: profiles, make: nil)
        #expect(found == ["Profile 2": seti.id])
        #expect(ImportCoordinator.diaFirst(["Profile 1", "Default"]) == "Default")
        #expect(ImportCoordinator.diaFirst(["Profile 2", "Profile 3"]) == "Profile 2")
        #expect(ImportCoordinator.diaFirst([]) == nil)
    }

    /// History follows its browser profile, as sign-ins do.
    @Test func historyFollowsItsProfile() {
        let page = { (n: Int) in (URL(string: "https://example.com/\(n)")!, "Page", 1, Date()) }
        let into = UUID(), work = UUID()
        let groups = ImportCoordinator.grouped([page(0), page(1), page(2)], by: ["Default": [0..<2], "Profile 1": [2..<3]],
                                               apart: ["Profile 1": work], into: into)
        #expect(groups.map(\.profile) == [into, work])
        #expect(groups.map { $0.items.map { $0.0.lastPathComponent } } == [["0", "1"], ["2"]])
    }

    /// Arc's export as Arc 1.176 writes it: `## Favorites` is the profile's Favorites, then the space's pinned and Today
    /// tabs; every other `##` is a pinned folder, its subfolders deeper, an empty one listed bare.
    static let arcSample = """
    # Work

    ## Favorites
    - https://mail.example.com/
    - https://cal.example.com/
    - https://docs.example.com/
    - https://news.example.com/story

    ## Projects
    - https://example.com/board

    ### Specs
    - https://example.com/spec

    #### Drafts
    - https://example.com/draft

    ## Pull Requests

    # Home

    ## Favorites
    - https://mail.example.com/
    - https://cal.example.com/
    - https://shop.example.com/

    # Code

    ## Favorites
    - https://mail.example.com/u/2/
    - https://github.com/
    - arc://flags

    ## Tools
    - http://localhost:5173/
    """

    /// Only what a space's list shares with another's from its start stays a Favorite; the rest is pinned ahead of its
    /// folders, which keep their nesting. A space alone on its profile has all of its pinned.
    @Test func readsArcsExport() throws {
        let export = try #require(DiaExport.parse(Self.arcSample, name: "Arc Data Export"))
        #expect(export.isArc)
        #expect(export.spaces.map(\.name) == ["Work", "Home", "Code"])
        #expect(export.spaces.map { $0.favorites.map(\.url.absoluteString) } == [
            ["https://mail.example.com/", "https://cal.example.com/"], ["https://mail.example.com/", "https://cal.example.com/"], []])
        let work = export.spaces[0]
        #expect(work.folders.map(\.name) == ["Projects", "Specs", "Drafts", "Pull Requests"])
        #expect(work.folders.map(\.parent) == [nil, 0, 1, nil])
        #expect(work.pages.map(\.url.absoluteString) == ["https://docs.example.com/", "https://news.example.com/story",
                                                        "https://example.com/board", "https://example.com/spec", "https://example.com/draft"])
        #expect(work.pages.map(\.folder) == [nil, nil, 0, 1, 2])
        #expect(export.spaces[1].pages.map(\.url.absoluteString) == ["https://shop.example.com/"])
        let code = export.spaces[2]
        #expect(code.pages.map(\.url.absoluteString) == ["https://mail.example.com/u/2/", "https://github.com/", "http://localhost:5173/"])
        #expect(code.pages.map(\.folder) == [nil, nil, 0])

        // Everything on the profile chosen: no space is a profile of its own. The empty folder doesn't come over.
        let sidebar = DiaExport.sidebar(export)
        #expect(sidebar.profilesInUse.isEmpty)
        #expect(sidebar.favoriteGroups.map(\.profile) == [nil])
        #expect(try #require(sidebar.spaces[0].folders).map(\.name) == ["Projects", "Specs", "Drafts"])
    }

    /// Named neither, a file without Dia's `## Tabs` is read as Arc's; Dia's, by name or by its `## Tabs`, keeps every
    /// Favorite.
    @Test func tellsArcsExportFromDias() throws {
        #expect(try #require(DiaExport.parse(Self.arcSample, name: "Sidebar")).isArc)
        let dia = try #require(DiaExport.parse(Self.arcSample, name: "Dia Data Export"))
        #expect(!dia.isArc)
        #expect(dia.spaces[0].favorites.count == 4)
        #expect(try !#require(DiaExport.parse(Self.sample, name: "Export")).isArc)
    }

    /// A library of two profiles, one with nested folders and a page outside them, the other with only a folder.
    static func library() -> [DiaExport.Written] {
        let mail = Bookmark(url: URL(string: "https://mail.example.com/")!, title: "Mail")
        let loose = Bookmark(url: URL(string: "https://example.com/loose")!, title: "Loose [one](two)\nline")
        let board = Bookmark(url: URL(string: "https://example.com/board")!, title: "Board")
        let spec = Bookmark(url: URL(string: "https://example.com/spec")!, title: "")
        let deep = Bookmark(url: URL(string: "https://example.com/deep")!, title: "Deep")
        var work = SpaceInfo(name: "Work", color: .sky)
        work.bookmarks = [loose, board, spec, deep]
        var projects = BookmarkFolder(name: "Projects"); projects.bookmarkIDs = [board.id]
        var specs = BookmarkFolder(name: "Specs"); specs.parentID = projects.id; specs.bookmarkIDs = [spec.id]
        // Five levels in: deeper than headings go.
        var chain = [projects, specs]
        for n in 0..<3 {
            var folder = BookmarkFolder(name: "Level \(n)"); folder.parentID = chain.last!.id
            if n == 2 { folder.bookmarkIDs = [deep.id] }
            chain.append(folder)
        }
        work.folders = chain
        let shop = Bookmark(url: URL(string: "https://shop.example.com/")!, title: "Shop")
        var home = SpaceInfo(name: "Home", color: .rose)
        home.bookmarks = [shop]
        var errands = BookmarkFolder(name: "Errands"); errands.bookmarkIDs = [shop.id]
        home.folders = [errands]
        let news = Bookmark(url: URL(string: "https://news.example.com/")!, title: "News")
        return [DiaExport.Written(space: work, profile: "Default", favorites: [mail]),
                DiaExport.Written(space: SpaceInfo(name: "Notes", color: .sky), profile: "Default", favorites: [mail]),
                DiaExport.Written(space: home, profile: "Family", favorites: [news])]
    }

    /// Kavoom's own export comes back as it was: each space on its profile, its Favorites, its pinned pages in their
    /// folders, nested as deep as headings go.
    @Test func kavoomsExportComesBack() throws {
        let text = DiaExport.markdown(Self.library())
        #expect(text.hasPrefix(DiaExport.marker + "\n"))
        #expect(text.contains("\n# Work\n<!-- profile: Default -->\n\n## Favorites\n- [Mail](https://mail.example.com/)\n\n## Tabs\n- [Loose [one] (two) line](https://example.com/loose)\n\n### Projects\n"))
        #expect(text.contains("\n#### Specs\n- <https://example.com/spec>\n"))
        // A space with a folder and nothing outside it still says `## Tabs`, so the folder isn't read as Favorites.
        #expect(text.contains("\n## Tabs\n\n### Errands\n- [Shop](https://shop.example.com/)\n"))

        // Whatever the file is called.
        let export = try #require(DiaExport.parse(text, name: "Backup"))
        #expect(export.kind == .kavoom)
        #expect(export.spaces.map(\.name) == ["Work", "Notes", "Home"])
        #expect(export.spaces.map(\.profile) == ["Default", "Default", "Family"])
        let work = export.spaces[0]
        #expect(work.favorites.map(\.title) == ["Mail"])
        #expect(work.pages.map(\.title) == ["Loose [one] (two) line", "Board", "example.com", "Deep"])
        #expect(work.folders.map(\.name) == ["Projects", "Specs", "Level 0", "Level 1", "Level 2"])
        // Headings stop at six: Level 2, a level deeper than that, sits beside Level 1.
        #expect(work.folders.map(\.parent) == [nil, 0, 1, 2, 2])
        #expect(work.pages.map(\.folder) == [nil, 0, 1, 4])

        let sidebar = DiaExport.sidebar(export)
        #expect(sidebar.profilesInUse == ["Default", "Family"])
        #expect(sidebar.names == ["Default": "Default", "Family": "Family"])
        #expect(sidebar.favoriteGroups.map(\.profile) == ["Default", "Family"])
        #expect(sidebar.favoriteGroups.map { $0.favorites.map(\.title) } == [["Mail", "Mail"], ["News"]])
        #expect(try #require(sidebar.spaces[2].folders).map(\.name) == ["Errands"])
    }

    /// With one profile, no profile is named and everything goes to the one chosen; named so, a file of Favorites
    /// alone is still Kavoom's, its Favorites kept.
    @Test func kavoomsExportWithOneProfile() throws {
        let one = Self.library().map { DiaExport.Written(space: $0.space, favorites: $0.favorites) }
        let text = DiaExport.markdown(one)
        #expect(!text.contains(DiaExport.profilePrefix))
        let export = try #require(DiaExport.parse(text, name: DiaExport.fileName))
        #expect(DiaExport.sidebar(export).profilesInUse.isEmpty)
        let favorites = try #require(DiaExport.parse("# Work\n## Favorites\n- https://a.example.com/\n- https://b.example.com/", name: "Kavoom Data Export"))
        #expect(favorites.kind == .kavoom)
        #expect(favorites.spaces[0].favorites.count == 2)
    }

    /// A picked Markdown file is read as Dia's export and offers its bookmarks; Choose File… takes one.
    @Test func aMarkdownFileIsOffered() {
        let file = ImportCoordinator.fileSource(URL(fileURLWithPath: "/tmp/Dia Data Export.md"))
        #expect(file.offers == [.bookmarks])
        #expect(ImportCoordinator.fileSource(URL(fileURLWithPath: "/tmp/passwords.csv")).offers.contains(.passwords))
        let md = UTType(filenameExtension: "md")
        #expect(ImportCoordinator.fileTypes.contains { md?.conforms(to: $0) == true })
    }
}


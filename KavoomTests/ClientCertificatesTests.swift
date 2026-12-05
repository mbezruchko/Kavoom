import Foundation
import Security
import Testing
import WebKit
@testable import Kavoom

/// Client certificates (#297): offered identities, kept choices, nothing kept in private windows. Uses a temp keychain.
@MainActor @Suite(.serialized)
struct ClientCertificatesTests {
    private func info(_ name: String, sha: String, from: Date? = nil, until: Date? = nil) -> ClientCertificates.Info {
        ClientCertificates.Info(name: name, issuer: "Test CA", validFrom: from, validUntil: until, sha256: sha)
    }

    @Test func decidesFromSessionThenKeptChoice() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let a = info("A", sha: "AA"), b = info("B", sha: "BB")
        #expect(ClientCertificates.decide(candidates: [], session: nil, kept: "AA", now: now) == .noMatch)
        #expect(ClientCertificates.decide(candidates: [a, b], session: nil, kept: nil, now: now) == .ask)
        #expect(ClientCertificates.decide(candidates: [a, b], session: nil, kept: "BB", now: now) == .use(1))
        // A kept identity that's gone or expired: ask again.
        #expect(ClientCertificates.decide(candidates: [a], session: nil, kept: "BB", now: now) == .ask)
        #expect(ClientCertificates.decide(candidates: [a, b], session: .identity(sha256: "AA"), kept: "BB", now: now) == .use(0))
        #expect(ClientCertificates.decide(candidates: [b], session: .identity(sha256: "AA"), kept: nil, now: now) == .ask)
        // Cancel holds briefly, then the site may ask again.
        #expect(ClientCertificates.decide(candidates: [a], session: .declined(until: now.addingTimeInterval(5)), kept: "AA", now: now) == .declined)
        #expect(ClientCertificates.decide(candidates: [a], session: .declined(until: now.addingTimeInterval(-5)), kept: "AA", now: now) == .use(0))
    }

    @Test func onlyCertificatesValidNowAreOffered() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ClientCertificates.isValid(info("A", sha: "1", from: now.addingTimeInterval(-10), until: now.addingTimeInterval(10)), at: now))
        #expect(!ClientCertificates.isValid(info("A", sha: "1", until: now.addingTimeInterval(-1)), at: now))
        #expect(!ClientCertificates.isValid(info("A", sha: "1", from: now.addingTimeInterval(1)), at: now))
        #expect(ClientCertificates.isValid(info("A", sha: "1"), at: now))
    }

    @Test func aDroppedConnectionRightAfterAskingIsARefusal() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let lost = NSURLErrorNetworkConnectionLost, failed = NSURLErrorSecureConnectionFailed
        #expect(ClientCertificates.isRefusal(code: lost, askedAt: now.addingTimeInterval(-2), now: now))
        #expect(ClientCertificates.isRefusal(code: failed, askedAt: now.addingTimeInterval(-2), now: now))
        #expect(!ClientCertificates.isRefusal(code: lost, askedAt: nil, now: now))
        #expect(!ClientCertificates.isRefusal(code: lost, askedAt: now.addingTimeInterval(-ClientCertificates.refusalWindow - 1), now: now))
        #expect(!ClientCertificates.isRefusal(code: NSURLErrorTimedOut, askedAt: now, now: now))
        let error = NSError(domain: NSURLErrorDomain, code: lost)
        let store = WKWebsiteDataStore.nonPersistent()
        #expect(ClientCertificates.explain(error, url: URL(string: "https://never-asked.example/"), store: store).code == lost)
    }

    @Test func queryNamesTheIssuersTheSiteAsksFor() {
        let dn = Data([0x30, 0x00])
        #expect(ClientCertificates.query(issuers: [dn])[kSecMatchIssuers] as? [Data] == [dn])
        #expect(ClientCertificates.query(issuers: [])[kSecMatchIssuers] == nil)
        #expect(ClientCertificates.query(issuers: nil)[kSecMatchIssuers] == nil)
        #expect(ClientCertificates.query(issuers: nil)[kSecClass] as? String == kSecClassIdentity as String)
    }

    /// Temp keychain: one identity from CA A, one from CA B, one expired from CA A.
    @Test func findsIdentitiesIssuedByWhomTheSiteNames() throws {
        let path = NSTemporaryDirectory() + "mn-client-certificates-\(UUID().uuidString).keychain-db"
        var keychain: SecKeychain?
        let password = "mn-test"
        try #require(SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain) == errSecSuccess)
        let made = try #require(keychain)
        defer {
            SecKeychainDelete(made)
            try? FileManager.default.removeItem(atPath: path)
        }
        for p12 in [Self.clientA, Self.clientB, Self.clientExpired] {
            let data = try #require(Data(base64Encoded: p12, options: .ignoreUnknownCharacters))
            var items: CFArray?
            let options: [CFString: Any] = [kSecImportExportPassphrase: "test", kSecImportExportKeychain: made]
            try #require(SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess)
        }
        let caA = try #require(Data(base64Encoded: Self.caA)), caB = try #require(Data(base64Encoded: Self.caB))
        let names = { (issuers: [Data]?) in ClientCertificates.find(issuers: issuers, searchList: [made]).map(\.info.name) }
        #expect(names([caA]) == ["Test Client A"])
        #expect(names([caB]) == ["Test Client B"])
        #expect(names([caA, caB]) == ["Test Client A", "Test Client B"])
        // No issuers named: every valid identity is offered.
        #expect(names(nil) == ["Test Client A", "Test Client B"])
        #expect(names([]) == ["Test Client A", "Test Client B"])
        #expect(names([Data([0x30, 0x00])]).isEmpty)
        let found = try #require(ClientCertificates.find(issuers: [caA], searchList: [made]).first)
        #expect(found.info.issuer == "Mn Test CA A")
        #expect(found.info.sha256.count == 95)
        let credential = ClientCertificates.credential(for: found)
        #expect(credential.identity != nil)
        #expect(credential.persistence == .forSession)
    }

    private func withDefaults(_ body: () throws -> Void) rethrows {
        let suite = "ClientCertificatesTests-\(UUID().uuidString)"
        let before = ClientCertificates.defaults
        ClientCertificates.defaults = UserDefaults(suiteName: suite)!
        defer {
            ClientCertificates.defaults.removePersistentDomain(forName: suite)
            ClientCertificates.defaults = before
        }
        try body()
    }

    @Test func alwaysKeepsTheChoiceForTheHost() {
        withDefaults {
            let store = WKWebsiteDataStore.default()
            let a = info("Work ID", sha: "AA")
            ClientCertificates.noteChosen(a, host: "Login.Example.com", store: store, always: true)
            #expect(ClientCertificates.kept(host: "login.example.com") == .init(sha256: "AA", name: "Work ID"))
            #expect(ClientCertificates.sites == ["login.example.com"])
            #expect(ClientCertificates.sessionAnswer(host: "login.example.com", store: store) == .identity(sha256: "AA"))
            ClientCertificates.forget(site: "login.example.com")
            ClientCertificates.forgetSessions(site: "login.example.com")
            #expect(ClientCertificates.kept(host: "login.example.com") == nil)
            #expect(ClientCertificates.sessionAnswer(host: "login.example.com", store: store) == nil)
            // Without "always" it's session only.
            ClientCertificates.noteChosen(a, host: "intranet.example", store: store, always: false)
            #expect(ClientCertificates.kept(host: "intranet.example") == nil)
            #expect(ClientCertificates.sessionAnswer(host: "intranet.example", store: store) == .identity(sha256: "AA"))
            ClientCertificates.forgetSessions(site: "intranet.example")
        }
    }

    @Test func privateWindowsNeverKeepAChoice() {
        withDefaults {
            let privateStore = WKWebsiteDataStore.nonPersistent()
            let other = WKWebsiteDataStore.nonPersistent()
            ClientCertificates.noteChosen(info("Work ID", sha: "AA"), host: "login.example.com", store: privateStore, always: true)
            #expect(ClientCertificates.kept(host: "login.example.com") == nil)
            #expect(ClientCertificates.sites.isEmpty)
            #expect(ClientCertificates.defaults.dictionaryRepresentation()["ClientCertificateChoices"] == nil)
            // Per session: another window doesn't have it.
            #expect(ClientCertificates.sessionAnswer(host: "login.example.com", store: privateStore) == .identity(sha256: "AA"))
            #expect(ClientCertificates.sessionAnswer(host: "login.example.com", store: other) == nil)
            ClientCertificates.noteDeclined(host: "other.example", store: privateStore, now: Date(timeIntervalSince1970: 0))
            #expect(ClientCertificates.sessionAnswer(host: "other.example", store: privateStore) == .declined(until: Date(timeIntervalSince1970: ClientCertificates.declineHolds)))
        }
    }

    // Made with openssl when Kavoom was called Mn (hence the names inside): CA A and B subject names (DER) and three .p12 identities, password "test"; one expired in 2021, others valid to 2120.
    private static let caA = "MCkxEDAOBgNVBAoMB01uIFRlc3QxFTATBgNVBAMMDE1uIFRlc3QgQ0EgQQ=="
    private static let caB = "MCkxEDAOBgNVBAoMB01uIFRlc3QxFTATBgNVBAMMDE1uIFRlc3QgQ0EgQg=="
    private static let clientA = """
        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
        """
    private static let clientB = """
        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
        """
    private static let clientExpired = """
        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
        """
}

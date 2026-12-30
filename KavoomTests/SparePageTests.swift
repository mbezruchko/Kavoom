import Foundation
import Testing
import WebKit
@testable import Kavoom

/// The page made ahead for the next tab (`SparePage`): a tab that takes it can't be told from one that made its own.
@MainActor @Suite(.serialized) struct SparePageTests {
    private let profile = Profiles.shared.profile(Profile.defaultID)

    /// A spare made and ready.
    private func makeReady() async throws {
        SparePage.discard()
        SparePage.isOn = true
        SparePage.make(for: profile)
        try await until { SparePage.isReady }
    }

    private func until(_ what: @MainActor () -> Bool) async throws {
        for _ in 0..<500 where !what() { try await Task.sleep(for: .milliseconds(20)) }
        try #require(what())
    }

    private func done() {
        SparePage.isOn = false
        SparePage.discard()
    }

    private func page(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spare-page-tests", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name + ".html")
        try Data("<title>\(name)</title><p>\(name)".utf8).write(to: file)
        return file
    }

    @Test func aTabTakesItAndNothingOfTheEmptyDocumentShows() async throws {
        try await makeReady()
        defer { done() }
        let one = try page("one"), two = try page("two")
        let tab = Tab(url: one, spaceID: UUID())
        let webView = tab.ensureWebView()
        #expect(webView.isMadeAhead)
        #expect(webView.owner === tab)
        #expect(!SparePage.isReady)
        try await until { tab.title == "one" && !webView.isLoading }
        #expect(tab.url == one)
        #expect(!webView.canGoBack)
        #expect(webView.backForwardList.backList.isEmpty)
        tab.load(two)
        try await until { tab.title == "two" && !webView.isLoading }
        #expect(webView.backForwardList.backList.map(\.url) == [one])
        tab.close()
    }

    @Test func itHasNoAddressUntilATabLoadsOne() async throws {
        try await makeReady()
        defer { done() }
        let webView = try #require(SparePage.take(for: profile))
        #expect(webView.url == nil)
        #expect(webView.backForwardList.currentItem == nil)
    }

    @Test func aSleepingTabWakesOnItWithItsHistory() async throws {
        let one = try page("one"), two = try page("two")
        let tab = Tab(url: one, spaceID: UUID())
        tab.ensureWebView()
        try await until { tab.title == "one" && tab.webView?.isLoading == false }
        tab.load(two)
        try await until { tab.title == "two" && tab.webView?.isLoading == false }
        tab.suspend(because: "test")
        try await makeReady()
        defer { done() }
        let webView = tab.ensureWebView()
        #expect(webView.isMadeAhead)
        try await until { webView.url == two && !webView.isLoading }
        #expect(webView.backForwardList.backList.map(\.url) == [one])
        tab.close()
    }

    @Test func aPrivateTabNeverGetsIt() async throws {
        try await makeReady()
        defer { done() }
        let tab = Tab(url: nil, spaceID: UUID())
        tab.privateStore = .nonPersistent()
        #expect(!tab.ensureWebView().isMadeAhead)
        #expect(SparePage.isReady)
        tab.close()
    }

    @Test func aSettingChangedSinceThrowsItAway() async throws {
        try await makeReady()
        defer { done() }
        let before = LinkPrefetch.isOn
        LinkPrefetch.isOn = !before
        defer { LinkPrefetch.isOn = before }
        #expect(SparePage.take(for: profile) == nil)
        #expect(!SparePage.isReady)
    }

    @Test func aTabOnAnotherProfileLeavesIt() async throws {
        try await makeReady()
        defer { done() }
        #expect(SparePage.take(for: Profile(id: UUID())) == nil)
        #expect(SparePage.isReady)
        #expect(SparePage.take(for: profile) != nil)
    }

    @Test func itGoesWithItsProfileAndNoOther() async throws {
        try await makeReady()
        defer { done() }
        SparePage.discard(of: UUID())
        #expect(SparePage.isReady)
        SparePage.discard(of: profile.id)
        #expect(!SparePage.isReady)
    }
}

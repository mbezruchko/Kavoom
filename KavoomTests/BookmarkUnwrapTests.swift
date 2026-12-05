import Foundation
import Testing
@testable import Kavoom

/// A browser that keeps a profile's bookmarks in one folder named after the profile (Dia, whose profiles are its
/// spaces): that folder is the space they come into, so what's in it comes over at the top.
struct BookmarkUnwrapTests {
    private func mark(_ folders: [String]) -> ImportBatch.Bookmark {
        ImportBatch.Bookmark(url: URL(string: "https://example.com/\(UUID().uuidString)")!, title: "Example", folders: folders)
    }

    @Test func theProfilesOwnFolderComesUndone() {
        let marks = [mark(["PERSONAL", "Tools"]), mark(["PERSONAL"]), mark(["Other"]), mark([])]
        let out = ChromiumImporter.unwrapped(marks, profile: "Personal").map(\.folders)
        #expect(out == [["Tools"], [], ["Other"], []])
    }

    @Test func foldersThatComeOverStartFolded() {
        let folders = Library.filed([UUID(), UUID()], paths: [["Work"], ["Work", "Docs"]], into: [])
        #expect(folders.count == 2)
        #expect(folders.allSatisfy { !$0.isOpen })
    }

    @Test func foldersOfOtherNamesStay() {
        let marks = [mark(["Work", "Docs"]), mark(["Personal stuff"])]
        #expect(ChromiumImporter.unwrapped(marks, profile: "Personal").map(\.folders) == [["Work", "Docs"], ["Personal stuff"]])
        #expect(ChromiumImporter.unwrapped(marks, profile: nil).map(\.folders) == [["Work", "Docs"], ["Personal stuff"]])
    }
}

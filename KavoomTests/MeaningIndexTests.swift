import Foundation
import Testing
@testable import Kavoom

/// Search history by meaning's own parts, without the model: pieces, gates, the store and its forgetting.
struct MeaningIndexTests {
    /// A unit vector with its weight on `axis` (and a little on the next, so no two are the same).
    private static func vector(_ axis: Int, dimension: Int = 768) -> [Float] {
        var values = [Float](repeating: 0, count: dimension)
        values[axis] = 1
        values[(axis + 1) % dimension] = 0.1
        let length = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return values.map { $0 / length }
    }

    private static func temporaryIndex() -> (MeaningIndex, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("meaning-\(UUID().uuidString).sqlite")
        return (MeaningIndex(path: url.path), url)
    }

    @Test func shortTextIsOnePiece() {
        #expect(MeaningIndex.pieces(of: "A   short\n\npage") == ["A short page"])
        #expect(MeaningIndex.pieces(of: "  \n ").isEmpty)
    }

    /// Long text: overlapping pieces cut at spaces, no more than the most a page gives, together reaching its start.
    @Test func longTextIsOverlappingPiecesCutAtSpaces() {
        let words = (0..<4000).map { "word\($0)" }
        let pieces = MeaningIndex.pieces(of: words.joined(separator: " "))
        #expect(pieces.count == MeaningIndex.maxPieces)
        #expect(pieces[0].hasPrefix("word0 word1"))
        for piece in pieces {
            #expect(piece.count <= MeaningIndex.pieceCharacters)
            // Cut at spaces: every word whole.
            #expect(piece.split(separator: " ").allSatisfy { $0.hasPrefix("word") && Int($0.dropFirst(4)) != nil })
        }
        // Each starts back inside the one before.
        let firstEnd = pieces[0].split(separator: " ").last!
        #expect(pieces[1].contains(firstEnd))
    }

    /// The tail too short to stand alone joins the last piece.
    @Test func shortTailJoinsTheLastPiece() {
        let text = String(repeating: "abcd ", count: 260)   // 1,300 characters
        #expect(MeaningIndex.pieces(of: text).count == 1)
    }

    @Test func vectorsAreCutAndScaledToUnitLength() {
        let cut = MeaningIndex.cut(Self.vector(3))
        #expect(cut.count == MeaningIndex.dimension)
        let length = cut.reduce(0) { $0 + $1 * $1 }.squareRoot()
        #expect(abs(length - 1) < 1e-4)
    }

    /// A page that stands out from the middle one is shown; when none does, nothing is.
    @Test func gatesShowWhatStandsOut() {
        let urls = (0..<10).map { "https://example.com/\($0)" }
        var scores = [Float](repeating: 0.55, count: 10)
        scores[3] = 0.70
        let shown = MeaningIndex.rank(scores, urls: urls, limit: 10, gates: .init())
        #expect(shown.map(\.url) == [urls[3]])

        // The best only a little over the middle: a query with no answer.
        scores[3] = 0.62
        #expect(MeaningIndex.rank(scores, urls: urls, limit: 10, gates: .init()).isEmpty)
    }

    /// A page's best piece counts for it, and pages within the spread of the best come too, closest first.
    @Test func eachPageCountsByItsBestPiece() {
        let urls = ["a", "a", "b", "c", "d", "e", "f", "g", "h", "i"]
        let scores: [Float] = [0.60, 0.74, 0.71, 0.55, 0.55, 0.56, 0.54, 0.55, 0.53, 0.55]
        let shown = MeaningIndex.rank(scores, urls: urls, limit: 10, gates: .init())
        #expect(shown.map(\.url) == ["a", "b"])
        #expect(abs(shown[0].score - 0.74) < 1e-6)
    }

    /// With too few pages for a middle one, only a close page is shown.
    @Test func smallHistoryWantsACloserPage() {
        #expect(MeaningIndex.rank([0.65, 0.5], urls: ["a", "b"], limit: 10, gates: .init()).isEmpty)
        #expect(MeaningIndex.rank([0.72, 0.5], urls: ["a", "b"], limit: 10, gates: .init()).map(\.url) == ["a"])
    }

    @Test func storesFindsAndForgetsPages() {
        let (index, file) = Self.temporaryIndex()
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) } }
        index.store(url: "https://a.example/", digest: "aaa", vectors: [Self.vector(1), Self.vector(2)])
        index.store(url: "https://b.example/", digest: "bbb", vectors: [Self.vector(40)])
        index.finishWriting()
        #expect(index.pageCount() == 2)
        #expect(index.digest(of: "https://a.example/") == "aaa")
        #expect(index.digest(of: "https://c.example/") == nil)

        var open = MeaningIndex.Gates()
        open.minimum = -1
        open.spread = 2
        open.smallMinimum = -1
        let found = index.search(Self.vector(2), gates: open)
        #expect(found.first?.url == "https://a.example/")

        // Read again: its pieces are replaced, not added to.
        index.store(url: "https://a.example/", digest: "aab", vectors: [Self.vector(60)])
        index.finishWriting()
        #expect(index.digest(of: "https://a.example/") == "aab")
        #expect(index.search(Self.vector(60), gates: open).first?.url == "https://a.example/")

        index.remove(["https://a.example/"])
        index.finishWriting()
        #expect(index.pageCount() == 1)
        #expect(!index.search(Self.vector(60), gates: open).contains { $0.url == "https://a.example/" })

        index.removeAll()
        index.finishWriting()
        #expect(index.pageCount() == 0)
        #expect(index.search(Self.vector(40), gates: open).isEmpty)
    }

    @Test func promptsAreEmbeddingGemmas() {
        #expect(MeaningPrompts.query("borscht") == "task: search result | query: borscht")
        #expect(MeaningPrompts.document("Beet soup", title: "Borscht") == "title: Borscht | text: Beet soup")
        #expect(MeaningPrompts.document("Beet soup", title: "  ") == "title: none | text: Beet soup")
    }

    /// The test host never reads pages or loads the model.
    @Test func neverRunsInTheTestHost() {
        #expect(!MeaningSearch.isAvailable)
    }
}

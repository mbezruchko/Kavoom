import Foundation
import Testing
@testable import Kavoom

/// Emoji found by name in the icon picker's field (#163): "rocket" finds 🚀, letters stay in the field as a search,
/// and an emoji typed or pasted is still the icon.
struct EmojiSearchTests {
    private static let index = EmojiSearch.makeIndex()

    // MARK: The index

    @Test func theIndexHasEveryEverydayEmojiByName() throws {
        let byEmoji = Dictionary(Self.index.map { ($0.emoji, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(Self.index.count > 1000)
        #expect(byEmoji["🚀"]?.name == "rocket")
        #expect(byEmoji["🐈"]?.name == "cat")
        #expect(byEmoji["😀"]?.name == "grinning face")
        // A symbol that shows as an emoji when asked is kept in that form.
        #expect(byEmoji["❤️"] != nil)
        #expect(byEmoji["☀️"] != nil)
        #expect(byEmoji["❤"] == nil)
        // One of each.
        #expect(byEmoji.count == Self.index.count)
    }

    @Test func theIndexHasOnlyWholeEmojiThatShowAsEmoji() {
        for entry in Self.index {
            #expect(IconGrid.lastEmoji(in: entry.emoji) == entry.emoji, "\(entry.name)")
            #expect(!entry.name.isEmpty && entry.name == entry.name.lowercased())
            #expect(!entry.name.contains("\\N{"))
        }
        // No skin tones, hair, flags' letters, digits or "#".
        let parts: [UInt32] = [0x1F3FB, 0x1F3FF, 0x1F9B0, 0x1F1E6, 0x1F1EF, 0x31, 0x23, 0x2A]
        for value in parts {
            #expect(EmojiSearch.emoji(for: Unicode.Scalar(value)!) == nil)
        }
        #expect(!Self.index.contains { $0.emoji.unicodeScalars.contains { $0.properties.isEmojiModifier } })
    }

    @Test func aNameIsUnicodesLowercased() {
        #expect(EmojiSearch.name(of: "🚀") == "rocket")
        // Without "heavy" and a last "sign", which say nothing about the picture.
        #expect(EmojiSearch.name(of: "👍") == "thumbs up")
        #expect(EmojiSearch.name(of: "\u{2795}") == "plus")
        #expect(EmojiSearch.name(of: "\u{2764}") == "black heart")
        #expect(EmojiSearch.emoji(for: "\u{2764}") == "❤️")
        #expect(EmojiSearch.emoji(for: "🚀") == "🚀")
    }

    // MARK: Matching

    @Test func theBestMatchesComeFirst() {
        let entries = [
            EmojiSearch.Entry(emoji: "🐯", name: "tiger face"),
            EmojiSearch.Entry(emoji: "😺", name: "smiling cat face with open mouth"),
            EmojiSearch.Entry(emoji: "🐱", name: "cat face"),
            EmojiSearch.Entry(emoji: "🐈", name: "cat"),
            EmojiSearch.Entry(emoji: "🛒", name: "shopping trolley", keywords: ["cart"]),
            EmojiSearch.Entry(emoji: "🦆", name: "duck"),
        ]
        func found(_ query: String) -> [String] { EmojiSearch.search(query, in: entries).map(\.emoji) }
        // The name itself, then a name that starts with it, then a word in it, then the everyday words.
        #expect(found("cat") == ["🐈", "🐱", "😺"])
        #expect(found("ca") == ["🐈", "🐱", "😺", "🛒"])
        // Any case, extra spaces, words in any order.
        #expect(found("  Face   CAT ") == ["🐱", "😺"])
        #expect(found("smil") == ["😺"])
        // Inside a word, once it's long enough to mean something.
        #expect(found("olley") == ["🛒"])
        #expect(found("uck").isEmpty)
        #expect(found("zebra").isEmpty)
        #expect(found("   ").isEmpty)
    }

    @Test func typingANameFindsItsEmoji() {
        func first(_ query: String) -> String? { EmojiSearch.search(query, in: Self.index).first?.emoji }
        #expect(first("rocket") == "🚀")
        #expect(first("cat") == "🐈")
        #expect(!EmojiSearch.search("cat", in: Self.index).contains { $0.emoji == "🪪" })
        #expect(first("thumbs up") == "👍")
        #expect(first("pizza") == "🍕")
        #expect(EmojiSearch.search("love", in: Self.index).contains { $0.emoji == "❤️" })
        #expect(!EmojiSearch.search("a", in: Self.index).isEmpty)
        #expect(EmojiSearch.search("qqzzx", in: Self.index).isEmpty)
    }

    // MARK: The field

    @Test func lettersAreASearchAndAnEmojiIsTheIcon() {
        #expect(IconGrid.fieldState("", shown: nil) == .empty)
        #expect(IconGrid.fieldState("", shown: "🍕") == .empty)
        // Letters stay, as a search.
        #expect(IconGrid.fieldState("a", shown: nil) == .search("a"))
        #expect(IconGrid.fieldState("red heart", shown: nil) == .search("red heart"))
        #expect(IconGrid.fieldState("1", shown: nil) == .search("1"))
        // An emoji typed or pasted is the icon, as before, even among words.
        #expect(IconGrid.fieldState("🚀", shown: nil) == .emoji("🚀"))
        #expect(IconGrid.fieldState("I love 🍕", shown: nil) == .emoji("🍕"))
        #expect(IconGrid.fieldState("🍕🚀", shown: "🍕") == .emoji("🚀"))
        #expect(IconGrid.fieldState("❤️", shown: nil) == .emoji("❤️"))
        // Letters typed beside the emoji the field shows start a search in its place.
        #expect(IconGrid.fieldState("🍕d", shown: "🍕") == .search("d"))
        #expect(IconGrid.fieldState("c🍕", shown: "🍕") == .search("c"))
        #expect(IconGrid.fieldState("🍕", shown: "🍕") == .emoji("🍕"))
    }

    @Test @MainActor func aSearchShowsMatchesAndEscGoesBack() async throws {
        let grid = IconGrid(noneSymbol: "circle.dashed", selected: "🍕")
        // An emoji chosen opens among the emoji.
        #expect(grid.kind == .emoji)
        grid.kind = .icons
        var picked: [String?] = []
        grid.onPick = { picked.append($0) }
        _ = await withCheckedContinuation { done in EmojiSearch.index { done.resume(returning: $0) } }
        grid.type("🍕rocket")
        #expect(grid.query == "rocket")
        // Among the icons, the icons that match; among the emoji, the emoji.
        #expect(grid.results.first?.emoji == "ph.rocket")
        #expect(grid.results.allSatisfy { PhosphorIcons.isIcon($0.emoji) })
        grid.kind = .emoji
        #expect(grid.results.contains { $0.emoji == "🚀" } && !grid.results.contains { PhosphorIcons.isIcon($0.emoji) })
        grid.kind = .icons
        // Searching changes nothing yet.
        #expect(grid.selected == "🍕")
        #expect(picked.isEmpty)
        // Esc: back to the icon.
        #expect(grid.endSearch())
        #expect(grid.query == nil && grid.results.isEmpty)
        #expect(!grid.endSearch())
        // Return picks the best match.
        grid.type("🍕rocket")
        #expect(grid.pickFirstResult())
        #expect(grid.selected == "ph.rocket" && picked == ["ph.rocket"])
        #expect(grid.query == nil)
        // An emoji typed is the icon. A search emptied isn't the emoji deleted; the emoji deleted is.
        grid.type("🚀")
        #expect(grid.selected == "🚀")
        grid.type("🚀x")
        grid.type("")
        #expect(grid.selected == "🚀")
        grid.type("🚀")
        grid.type("")
        #expect(grid.selected == nil && picked.first == "ph.rocket" && picked.last == .some(nil))
    }

    /// A letter finds hundreds: only the rows in sight, and one past each edge, get a cell.
    @Test func onlyTheResultsInSightGetACell() {
        let row = IconGrid.cell + IconGrid.gap, columns = IconGrid.columns
        // At the top: the rows in sight and one under them.
        #expect(IconGrid.inSight(of: 700, top: 0) == 0..<(IconGrid.visibleRows + 1) * columns)
        // Scrolled: from the row above the first one seen.
        let shown = IconGrid.inSight(of: 700, top: row * 10)
        #expect(shown.lowerBound == 9 * columns)
        #expect(shown.count <= (IconGrid.visibleRows + 3) * columns)
        // Fewer than fill the grid: all of them; none, none.
        #expect(IconGrid.inSight(of: 5, top: 0) == 0..<5)
        #expect(IconGrid.inSight(of: 0, top: 0).isEmpty)
        // Scrolled to the end: up to the last.
        #expect(IconGrid.inSight(of: 700, top: CGFloat(700 / columns) * row).upperBound == 700)
    }
}

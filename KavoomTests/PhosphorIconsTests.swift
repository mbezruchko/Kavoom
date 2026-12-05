import AppKit
import Testing
@testable import Kavoom

/// Phosphor's icons in their regular weight, the choices for a space, a folder or a page.
@MainActor
struct PhosphorIconsTests {
    @Test func everyIconIsThere() {
        #expect(PhosphorIcons.all.count >= 1500)
    }

    /// Each choice in the grid is one of them, drawn as a template at the size asked.
    @Test func everyChoiceDrawsAsATemplate() throws {
        for icon in IconChoice.icons {
            let image = try #require(PhosphorIcons.image(icon, side: 18), "\(icon)")
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 18, height: 18))
        }
        #expect(Set(IconChoice.icons).count == IconChoice.icons.count)
    }

    /// It takes the ink around it as a symbol does, never the emoji's own colors, and shows as big as a filled
    /// symbol of the same size.
    @Test func anIconIsASymbolNotAnEmoji() {
        #expect(IconChoice.isSymbol("ph.rocket"))
        #expect(!IconChoice.isEmoji("ph.rocket"))
        #expect(IconChoice.image("ph.rocket", size: 14).size.width == round(14 * PhosphorIcons.symbolScale))
        #expect(!PhosphorIcons.isIcon("ph.no-such-icon"))
        #expect(!PhosphorIcons.isIcon("rocket"))
    }

    /// Chosen before there were Phosphor's: an SF Symbol still draws, and an emoji is still an emoji.
    @Test func iconsChosenBeforeStillShow() {
        #expect(IconChoice.isSymbol("star.fill"))
        #expect(IconChoice.image("star.fill", size: 14).isTemplate)
        #expect(IconChoice.isEmoji("🚀"))
    }

    /// Found by name or by a tag, best first.
    @Test func aSearchFindsIconsByNameAndTag() {
        #expect(EmojiSearch.search("rocket", in: PhosphorIcons.searchEntries).first?.emoji == "ph.rocket")
        #expect(EmojiSearch.search("favorites", in: PhosphorIcons.searchEntries).contains { $0.emoji == "ph.star" })
    }

    /// A folder's stack with one cut out of it, taking the row's color; an emoji stands on its own.
    @Test func aFolderTakesAnIcon() {
        #expect(IconChoice.folder("ph.rocket", size: 16).isTemplate)
        #expect(IconChoice.folder(nil, size: 16).isTemplate)
        #expect(!IconChoice.folder("🚀", size: 16).isTemplate)
    }
}

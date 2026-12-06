import Foundation
import Testing
@testable import Kavoom

/// Text typed with the wrong keyboard layout on, read as the same keys type it in another: the maps come from the
/// Mac's own layouts, picked by ID so the tests don't depend on the layouts this Mac has turned on.
@MainActor
struct LayoutFixTests {
    private static let abc = "com.apple.keylayout.ABC"
    private static let russian = "com.apple.keylayout.Russian"
    private static let russianPC = "com.apple.keylayout.RussianWin"
    private static let ukrainian = "com.apple.keylayout.Ukrainian-PC"
    private static let german = "com.apple.keylayout.German"

    private func layout(_ id: String) throws -> KeyboardLayout {
        try #require(KeyboardLayout.installed([id]).first)
    }

    /// Only the layouts' own languages: the Mac's listed languages would make the answers this Mac's.
    private let speller = Speller(preferred: [])

    private func guesses(_ typed: String, _ ids: [String] = [abc, russian], partial: Bool = false) -> [LayoutFix.Guess] {
        LayoutFix.guesses(for: typed, partial: partial, layouts: KeyboardLayout.installed(ids), speller: speller)
    }

    @Test func layoutsAreReadFromTheMac() throws {
        let layouts = KeyboardLayout.installed([Self.abc, Self.russian, Self.russianPC, Self.ukrainian, Self.german])
        #expect(layouts.map(\.id) == [Self.abc, Self.russian, Self.russianPC, Self.ukrainian, Self.german])
        #expect(layouts.map(\.script) == ["Latn", "Cyrl", "Cyrl", "Cyrl", "Latn"])
        #expect(layouts.map(\.language) == ["en", "ru", "ru", "uk", "de"])
        let abc = try layout(Self.abc)
        #expect(abc.character(at: .init(code: 0, layer: .plain)) == "a")
        #expect(abc.character(at: .init(code: 0, layer: .shift)) == "A")
        #expect(abc.key(for: "a") == .init(code: 0, layer: .plain))
        // Without Option first: "§" is a key of its own and ⌥6.
        #expect(abc.key(for: "Ω")?.layer == .option)
    }

    @Test func aWordTypedInTheWrongLayoutIsOfferedFixed() {
        #expect(guesses("ghbdtn").first == LayoutFix.Guess(text: "привет", readsFine: true))
        #expect(guesses("руддщ").first == LayoutFix.Guess(text: "hello", readsFine: true))
        #expect(guesses("нщгегиу").first == LayoutFix.Guess(text: "youtube", readsFine: true))
        // A few words at once.
        #expect(guesses("ghbdtn rfr ltkf").first == LayoutFix.Guess(text: "привет как дела", readsFine: true))
        #expect(guesses("руддщ цщкдв").first?.text == "hello world")
        // Keys that are punctuation in one layout and letters in the other: "сюда" has its "ю" on the full stop key.
        #expect(guesses("c.lf").first == LayoutFix.Guess(text: "сюда", readsFine: true))
        #expect(guesses("[jhjij").first == LayoutFix.Guess(text: "хорошо", readsFine: true))
    }

    @Test func capitalsComeFromShift() throws {
        let abc = try layout(Self.abc), russian = try layout(Self.russian)
        #expect(abc.retyped("Ghbdtn", in: russian) == "Привет")
        #expect(abc.retyped("GHBDTN", in: russian) == "ПРИВЕТ")
        #expect(russian.retyped("Руддщ", in: abc) == "Hello")
        // Caps Lock: the checker lets words in capitals through, so they're checked in lowercase.
        #expect(guesses("GHBDTN").first == LayoutFix.Guess(text: "ПРИВЕТ", readsFine: true))
        #expect(guesses("ПРИВЕТ").isEmpty)
    }

    /// Apple's Russian has the full stop on ⇧7 and the comma on ⇧6; Russian – PC has both on the slash key, as
    /// Windows does. Each comes out as its own layout has it.
    @Test func punctuationIsEachLayoutsOwn() throws {
        let abc = try layout(Self.abc), russian = try layout(Self.russian), pc = try layout(Self.russianPC)
        #expect(abc.retyped("ghbdtn^ rfr ltkf&", in: russian) == "привет, как дела.")
        #expect(abc.retyped("ghbdtn? rfr ltkf/", in: pc) == "привет, как дела.")
        #expect(abc.retyped("ghbdtn? rfr ltkf/", in: russian) == "привет? как дела/")
        // "youtube.com/" typed with each Russian layout on: the slash is a key of its own in Apple's, ⇧\ in PC's.
        #expect(abc.retyped("youtube.com/", in: russian) == "нщгегиуюсщь/")
        #expect(abc.retyped("youtube.com/", in: pc) == "нщгегиуюсщь.")
        #expect(russian.retyped("нщгегиуюсщь/", in: abc) == "youtube.com/")
        #expect(pc.retyped("нщгегиуюсщь.", in: abc) == "youtube.com/")
        #expect(pc.retyped("нщгегиуюсщь/", in: abc) == "youtube.com|")
        // Ё is on the backslash key in Apple's, left of 1 in PC's.
        #expect(abc.retyped("\\krf", in: russian) == "ёлка")
        #expect(russian.retyped("ёлка", in: abc) == "\\krf")
    }

    @Test func germanKeysMeetRussianOnes() throws {
        let german = try layout(Self.german), russian = try layout(Self.russian)
        // QWERTZ: Z is where QWERTY's Y is, so a German typing "youtube" with Russian on gets "ящгегиу".
        #expect(russian.retyped("ящгегиу", in: german) == "youtube")
        #expect(russian.retyped("нщгегиу", in: german) == "zoutube")
        #expect(german.retyped("üjhjij", in: russian) == "хорошо")
        #expect(russian.retyped("хорошо", in: german) == "üjhjij")
        #expect(russian.retyped("жэ", in: german) == "öä")
        #expect(german.retyped("ß", in: russian) == "-")
        // With ABC and German both on, each gives its own reading, and the one that's a word comes first.
        let both = guesses("нщгегиу", [Self.russian, Self.german, Self.abc])
        #expect(both.map(\.text) == ["youtube", "zoutube"])
        #expect(guesses("ghbdtn", [Self.german, Self.russian]).first?.text == "привет")
    }

    @Test func ukrainianHasItsOwnLetters() {
        #expect(guesses("ghbdsn", [Self.abc, Self.ukrainian]).first == LayoutFix.Guess(text: "привіт", readsFine: true))
        // With Russian and Ukrainian both on, the one that's a word comes first.
        #expect(guesses("ghbdsn", [Self.abc, Self.russian, Self.ukrainian]).map(\.text) == ["привіт", "привыт"])
        #expect(guesses("ghbdtn", [Self.abc, Self.russian, Self.ukrainian]).first?.text == "привет")
    }

    @Test func textThatReadsFineIsLeftAlone() {
        for typed in ["hello", "test", "Hello world", "привет", "мир", "как дела", "London"] {
            #expect(guesses(typed).isEmpty, "\(typed)")
        }
        // Any real part of it: "hello" was meant.
        #expect(guesses("hello ghbdtn").isEmpty)
        // The start of a word, while it's still being typed.
        #expect(guesses("hel", partial: true).isEmpty)
        #expect(guesses("worl", partial: true).isEmpty)
        #expect(guesses("прив", partial: true).isEmpty)
        // Typed once more past a word: not the start of any.
        #expect(guesses("ghbd", partial: true).first?.text == "прив")
    }

    @Test func shortTextAddressesAndMixedScriptsAreLeftAlone() {
        // Under three letters.
        for typed in ["lf", "ok", "z", "1234", "ns 1"] { #expect(guesses(typed).isEmpty, "\(typed)") }
        // Addresses, typed as such: in Latin, and in Cyrillic with a dot typed on purpose.
        for typed in ["youtube.com", "github.com/apple", "localhost:3000", "https://example.com", "президент.рф", "пример.испытание"] {
            #expect(guesses(typed).isEmpty, "\(typed)")
        }
        // Two scripts: which part was meant isn't clear.
        for typed in ["ghbdtn мир", "iPhone обзор", "нщгегиу.com"] { #expect(guesses(typed).isEmpty, "\(typed)") }
        // Same script, other layout: ABC to German isn't a wrong layout, "yes" and "zes" are both a key away.
        #expect(KeyboardLayout.conversions(of: "zes", among: KeyboardLayout.installed([Self.abc, Self.german])).isEmpty)
    }

    /// Not a word either way: still a guess, for what you have (History, a site) to decide, but not one that
    /// reads fine on its own.
    /// Short words typed with the wrong layout on are offered as the phrase they read as together, though each is too
    /// short to tell by, or a word elsewhere ("еру" is one in Ukrainian). Phrases typed as meant aren't.
    @Test func shortWordsAreOfferedAsAPhrase() {
        let ids = [Self.abc, Self.russian, Self.ukrainian]
        #expect(guesses("Ш пщ ещ еру", ids).first == LayoutFix.Guess(text: "I go to the", readsFine: true))
        #expect(guesses("z yt pyf.", ids).first == LayoutFix.Guess(text: "я не знаю", readsFine: true))
        for typed in ["я не знаю", "он и она", "I go to the", "it is on the way", "plan A vs B"] {
            #expect(guesses(typed, ids).allSatisfy { !$0.readsFine }, "\(typed)")
        }
    }

    /// A word split by ABC's punctuation keys, which are Russian letters, is offered when it reads as one whole word,
    /// though a short piece of it reads as an abbreviation ("uhf"); punctuation that's meant isn't.
    @Test func aWordSplitByPunctuationKeysIsOffered() {
        #expect(guesses("uhf;lfyt").first == LayoutFix.Guess(text: "граждане", readsFine: true))
        #expect(guesses("k.,db").first == LayoutFix.Guess(text: "любви", readsFine: true))
        #expect(guesses("fh[bd", partial: true).first == LayoutFix.Guess(text: "архив", readsFine: true))
        for typed in ["e.g.", "hello,", "foo.bar", "don't", "self.view", "hello, world", "uhf;lfyt hello"] {
            #expect(guesses(typed).isEmpty, "\(typed)")
        }
    }

    @Test func garbageEitherWayIsOnlyAGuess() {
        #expect(guesses("xjqz").allSatisfy { !$0.readsFine })
        #expect(guesses("еифтл").first == LayoutFix.Guess(text: "tbank", readsFine: false))
        // A web address it turns into reads fine.
        #expect(guesses("нщгегиуюсщь").first == LayoutFix.Guess(text: "youtube.com", readsFine: true))
    }

    @Test func wordsSplitOnWhatIsntALetter() {
        #expect(Speller.words(in: "don't stop, кто-то мʼята!") == ["don't", "stop", "кто-то", "мʼята"])
        #expect(Speller.words(in: "a1b -c- 'd'") == ["a", "b", "c", "d"])
    }

    /// Asked on every letter typed in the command bar: what it costs, typing a few words one letter at a time.
    @Test func aKeystrokeIsCheckedQuickly() {
        let layouts = KeyboardLayout.installed([Self.abc, Self.russian, Self.ukrainian])
        let speller = Speller(preferred: ["en", "ru", "uk"])
        var times: [Double] = []
        for text in ["ghbdtn rfr ltkf", "hello world", "нщгегиу", "how to fix layout", "руддщ"] {
            for end in 1...text.count {
                let start = Date()
                _ = LayoutFix.guesses(for: String(text.prefix(end)), partial: true, layouts: layouts, speller: speller)
                times.append(Date().timeIntervalSince(start) * 1000)
            }
        }
        let sorted = times.sorted()
        let average = times.reduce(0, +) / Double(times.count)
        print("LayoutFix per keystroke: average \(average) ms, median \(sorted[sorted.count / 2]) ms, max \(sorted.last ?? 0) ms over \(times.count)")
        #expect(average < 5)
    }
}

import AppKit

/// Text typed with the wrong keyboard layout on: "ghbdtn" meant as "привет", "нщгегиу" as "youtube", "руддщ" as
/// "hello". Kavoom never rewrites what you typed on its own, as a system-wide switcher does; where you type (the command
/// bar, Find, a page's text field) it offers what you meant beside it, when that's clearly better. This says what the
/// text could have been and whether that reads as real words; each place adds what it knows to decide (History and
/// the sites you keep, the page's own text).
enum LayoutFix {
    /// The text as the same keys type it in another layout.
    struct Guess: Equatable {
        let text: String
        /// Real words in the other layout's script (or a web address), where what was typed isn't: worth offering
        /// on its own. Without it, only a match with something you have makes it worth offering.
        let readsFine: Bool
    }

    /// What `typed` could have been meant as, real words first; nothing when it should be left as it is: fewer than
    /// three letters, an address (президент.рф is typed on purpose), scripts mixed, or words that read fine as
    /// typed. `partial`: the last word may still be being typed, so the start of a real word ("hel") counts as one.
    static func guesses(for typed: String, partial: Bool, layouts: [KeyboardLayout] = KeyboardLayout.enabled,
                        speller: Speller = .shared) -> [Guess] {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= maxLength, text.filter(\.isLetter).count >= 3, !isAddress(text) else { return [] }
        let conversions = KeyboardLayout.conversions(of: text, among: layouts)
        guard let script = conversions.first?.from.script else { return [] }
        // Any real part of what was typed means it was meant: "hello ghbdtn" stays as it is.
        let typedSoFar = partial && typed.last?.isWhitespace != true
        if speller.knownShare(text, languages: speller.languages(for: script, layouts: layouts), partial: typedSoFar) > 0.4 { return [] }
        let guesses = conversions.map { conversion in
            let languages = conversion.to.script.map { speller.languages(for: $0, layouts: layouts) } ?? []
            return Guess(text: conversion.text,
                         readsFine: CommandRanker.destination(from: conversion.text) != nil
                             || speller.knownShare(conversion.text, languages: languages, partial: false) >= 0.75)
        }
        return guesses.filter(\.readsFine) + guesses.filter { !$0.readsFine }
    }

    /// The reading of `typed` that is `text`, with the layouts it's from and in.
    static func conversion(of typed: String, to text: String, layouts: [KeyboardLayout] = KeyboardLayout.enabled) -> KeyboardLayout.Conversion? {
        KeyboardLayout.conversions(of: typed.trimmingCharacters(in: .whitespacesAndNewlines), among: layouts).first { $0.text == text }
    }

    /// Longer than a search or a sentence or two isn't text typed in the wrong layout.
    static let maxLength = 200

    /// An address, typed as one: "youtube.com", "localhost:3000", or one in its own script, like президент.рф, whose
    /// dot was typed on purpose (in the wrong layout it would have been a letter). Latin text with a dot that's no
    /// address is left to be read: "c.lf" is "сюда", its dot the key for "ю".
    static func isAddress(_ text: String) -> Bool {
        if CommandRanker.destination(from: text) != nil { return true }
        guard !text.contains(where: \.isWhitespace), text.contains("."),
              text.contains(where: { KeyboardLayout.script(of: $0).map { $0 != "Latn" } ?? false }) else { return false }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let last = labels.last else { return false }
        return last.count >= 2 && last.allSatisfy(\.isLetter)
    }

    /// The word just finished (a space typed after it) as it's fixed as you type (`LayoutAutoFix`): the reading in
    /// another layout when that's clearly what was meant, nil otherwise. Stricter than an offer, as nothing is asked
    /// first: no part of the word is a word as typed, the whole reading is real words, and only one layout reads it
    /// so ("lsv" is "дым" in Russian and "дім" in Ukrainian: neither is picked). Never for a word you took a fix back
    /// on, nor one with digits, @, / or :, an address or an e-mail, or under three letters.
    /// `partial`: the word may not be finished (typing paused in it), so the start of a real word ("hel") is left too.
    static func autoFix(_ word: String, layouts: [KeyboardLayout] = KeyboardLayout.enabled, speller: Speller = .shared,
                        exceptions: Set<String> = [], partial: Bool = false) -> KeyboardLayout.Conversion? {
        guard word.count <= 40, !word.contains(where: { $0.isWhitespace || $0.isNumber || "@/:".contains($0) }),
              word.filter(\.isLetter).count >= 3, !isAddress(word), !exceptions.contains(word.lowercased()) else { return nil }
        let conversions = KeyboardLayout.conversions(of: word, among: layouts)
        guard let script = conversions.first?.from.script else { return nil }
        let typedLanguages = speller.languages(for: script, layouts: layouts)
        // Without a dictionary for what was typed, there's no telling it isn't a word.
        guard !typedLanguages.isEmpty,
              !Speller.words(in: word).contains(where: { part in part.count >= 2 && typedLanguages.contains { speller.isWord(part, in: $0) } }),
              speller.knownShare(word, languages: typedLanguages, partial: false) < 0.34,
              !partial || !typedLanguages.contains(where: { speller.startsWord(word, in: $0) }) else { return nil }
        let fixes = conversions.filter { conversion in
            guard let target = conversion.to.script, conversion.text.filter(\.isLetter).count >= 3, !isAddress(conversion.text),
                  !conversion.text.contains(where: { $0.isNumber || "@/:".contains($0) }) else { return false }
            return speller.knownShare(conversion.text, languages: speller.languages(for: target, layouts: layouts), partial: false) == 1
        }
        return fixes.count == 1 ? fixes.first : nil
    }
}

/// Fixing the keyboard layout as you type, as Punto Switcher does: a word typed with the wrong layout on ("ghbdtn"
/// for "привет") is retyped in the right one once a space follows it, and the layout you type in switches to that
/// one. Delete or ⌘Z right after puts the word back as typed, switches back, and the word is never fixed again.
/// Settings › General turns it off; the offers (the command bar's row, Find, Fix Keyboard Layout) stay either way.
enum LayoutAutoFix {
    private static let onKey = "FixLayoutAsYouType"
    private static let exceptionsKey = "LayoutFixExceptions"

    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: onKey) }
    }

    /// The words you took a fix back on, as typed, in lowercase: they stay as they are from then on.
    static func exceptions(in defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: exceptionsKey) ?? [])
    }

    static func addException(_ word: String, in defaults: UserDefaults = .standard) {
        var words = defaults.stringArray(forKey: exceptionsKey) ?? []
        let word = word.lowercased()
        guard !words.contains(word) else { return }
        words.append(word)
        defaults.set(words, forKey: exceptionsKey)
    }

    /// The word a space just finished: `before` is the text up to the caret, ending in `tail`, what's been typed
    /// since that space (a fast typist's next letters, in the wrong layout too). The word, the spaces after it and
    /// that tail; nil when the text doesn't end that way (the space hasn't reached the page yet, or a line ended).
    static func lastWord(in before: String, tail: String = "") -> (word: String, gap: String, tail: String)? {
        guard before.hasSuffix(tail) else { return nil }
        let rest = before.dropLast(tail.count)
        let gap = String(rest.reversed().prefix { $0.isWhitespace && !$0.isNewline }.reversed())
        let word = String(rest.dropLast(gap.count).reversed().prefix { !$0.isWhitespace }.reversed())
        return gap.isEmpty || word.isEmpty ? nil : (word, gap, tail)
    }

    /// Common words of one or two letters, which are too short to tell by on their own ("z" is "я", "yt" is "не"):
    /// a word after them says which layout they were meant in (`plan`). Those of the layout typed in stay as typed.
    static let shortWords: [String: Set<String>] = [
        "ru": ["я", "а", "и", "в", "к", "с", "у", "о", "не", "на", "по", "он", "то", "за", "из", "до", "но", "же", "бы", "ли",
               "мы", "вы", "ты", "да", "их", "от", "об", "во", "со", "ко", "ну", "ей", "им", "её", "ой", "ни", "уж", "мне", "нам", "вас"],
        "uk": ["і", "й", "в", "у", "з", "я", "а", "о", "не", "на", "по", "до", "за", "ти", "ми", "ви", "та", "це", "як", "що",
               "ще", "би", "бо", "де", "ні", "із", "зі", "ж", "їх", "її", "ну", "чи", "то", "он"],
        "en": ["a", "i", "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "im", "in", "is", "it", "me", "my",
               "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we", "ye", "yo"],
        "de": ["ab", "am", "an", "da", "du", "er", "es", "im", "in", "ja", "je", "ob", "so", "um", "wo", "zu", "eh"],
    ]

    /// A short word of these languages.
    static func isShortWord(_ text: String, in languages: [String]) -> Bool {
        let lower = text.lowercased()
        return languages.contains { shortWords[$0]?.contains(lower) == true }
    }

    /// The edit a finished word makes: the word fixed (`fix`), or typed in the right layout already (the layout was
    /// switched by hand), together with the short words right before it, in the same line, when they read as common
    /// short words in that layout and not in their own: "z yt ghbdtn " becomes "я не привет ", "z yt могу " becomes
    /// "я не могу ". A short word of its own layout ("a", "I", "in") stops it, and stays. `preceding`: the text before
    /// the word; `gap`, `tail`: the spaces after it and what's been typed since. Nil when nothing changes. `words`: what
    /// was typed, to leave alone from then on if the edit is taken back.
    struct Plan: Equatable {
        let expected: String
        let replacement: String
        let words: [String]
        /// The layouts the change is from and to: the Mac's switches to its target.
        let conversion: KeyboardLayout.Conversion
    }

    static func plan(preceding: String, word: String, gap: String = "", tail: String = "", fix: KeyboardLayout.Conversion?,
                     layouts: [KeyboardLayout] = KeyboardLayout.enabled, speller: Speller = .shared, exceptions: Set<String> = []) -> Plan? {
        // The target: the fixed word's layout, or the script a word typed in it already is in, when it's a real word there.
        let target: String
        if let fix, let script = fix.to.script {
            target = script
        } else {
            let scripts = Set(word.compactMap(KeyboardLayout.script(of:)))
            guard fix == nil, scripts.count == 1, let script = scripts.first, word.filter(\.isLetter).count >= 2,
                  speller.knownShare(word, languages: speller.languages(for: script, layouts: layouts), partial: false) == 1 else { return nil }
            target = script
        }
        let targetLanguages = speller.languages(for: target, layouts: layouts)
        // The short words before it, nearest first, each after the spaces that follow it, in the same line.
        var tokens: [(typed: String, converted: String, gap: String, conversion: KeyboardLayout.Conversion)] = []
        var rest = Substring(preceding)
        while tokens.count < 4 {
            let space = rest.reversed().prefix { $0 == " " || $0 == "\u{A0}" }
            guard !space.isEmpty else { break }
            let beforeSpace = rest.dropLast(space.count)
            let token = String(beforeSpace.reversed().prefix { !$0.isWhitespace }.reversed())
            guard !token.isEmpty, token.count <= 3, !exceptions.contains(token.lowercased()),
                  let own = Set(token.compactMap(KeyboardLayout.script(of:))).first, own != target,
                  !isShortWord(token, in: speller.languages(for: own, layouts: layouts)) else { break }
            let conversion: KeyboardLayout.Conversion?
            if let fix, fix.from.types(token) {
                conversion = KeyboardLayout.Conversion(text: fix.from.retyped(token, in: fix.to), from: fix.from, to: fix.to)
            } else {
                conversion = KeyboardLayout.conversions(of: token, among: layouts).first { $0.to.script == target && isShortWord($0.text, in: targetLanguages) }
            }
            guard let conversion, isShortWord(conversion.text, in: targetLanguages) else { break }
            tokens.append((token, conversion.text, String(space.reversed()), conversion))
            rest = beforeSpace.dropLast(token.count)
        }
        guard let conversion = fix ?? tokens.first?.conversion else { return nil }
        let ordered = tokens.reversed()
        let expected = ordered.map { $0.typed + $0.gap }.joined() + word + gap + tail
        let fixedTail = fix.map { $0.from.retyped(tail, in: $0.to) } ?? tail
        let replacement = ordered.map { $0.converted + $0.gap }.joined() + (fix?.text ?? word) + gap + fixedTail
        return Plan(expected: expected, replacement: replacement, words: ordered.map(\.typed) + (fix == nil ? [] : [word]), conversion: conversion)
    }

    /// What replaces the word, the spaces and the letters after it: the word fixed, the letters typed after it fixed
    /// the same way (the layout hadn't switched yet when they were typed).
    static func replacement(for found: (word: String, gap: String, tail: String), with fix: KeyboardLayout.Conversion) -> (expected: String, replacement: String) {
        (found.word + found.gap + found.tail, fix.text + found.gap + fix.from.retyped(found.tail, in: fix.to))
    }
}

/// The Mac's spelling dictionaries, asked word by word: whether text is real words, in the languages of the
/// keyboard layouts and the languages you've listed in System Settings. Answers are kept for the next letter, which
/// asks about nearly the same text.
final class Speller {
    static let shared = Speller()

    private let preferred: [String]
    private let available: Set<String>
    private var words: [String: Bool] = [:]
    /// Starts of words the dictionary has words for, with those words; and starts it has none for, so a longer one
    /// is known to have none either.
    private var starts: [(language: String, start: String, words: [String])] = []
    private var deadStarts: [String: Set<String>] = [:]

    init(preferred: [String] = Locale.preferredLanguages) {
        self.preferred = preferred
        available = Set(NSSpellChecker.shared.availableLanguages)
    }

    /// The languages text in `script` is checked in: those of the layouts that type it, then those you prefer,
    /// written in it, that the Mac has a dictionary for.
    func languages(for script: String, layouts: [KeyboardLayout]) -> [String] {
        var found: [String] = []
        let candidates = layouts.filter { $0.script == script }.compactMap(\.language)
            + preferred.filter { Self.script(ofLanguage: $0) == script }
        for candidate in candidates {
            guard let code = Locale.Language(identifier: candidate).languageCode?.identifier, !found.contains(code),
                  available.contains(code) || available.contains(where: { $0.hasPrefix(code + "_") }) else { continue }
            found.append(code)
        }
        return found
    }

    private static func script(ofLanguage identifier: String) -> String? {
        Locale.Language(identifier: Locale.Language(identifier: identifier).maximalIdentifier).script?.identifier
    }

    /// The share of the text's letters in words the dictionaries know, from 0 to 1. `partial`: the last word may
    /// still be being typed, so the start of a real word counts.
    func knownShare(_ text: String, languages: [String], partial: Bool) -> Double {
        guard !languages.isEmpty else { return 0 }
        let words = Self.words(in: text)
        let letters = words.reduce(0) { $0 + $1.count }
        guard letters > 0 else { return 0 }
        let endsInWord = text.last.map { $0.isLetter || "'’ʼ".contains($0) } ?? false
        var known = 0
        for (index, word) in words.enumerated() {
            let last = index == words.count - 1
            if languages.contains(where: { isWord(word, in: $0) })
                || (partial && last && endsInWord && languages.contains(where: { startsWord(word, in: $0) })) {
                known += word.count
            }
        }
        return Double(known) / Double(letters)
    }

    /// Runs of letters, with an apostrophe or hyphen inside a word kept ("don't", "мʼята", "кто-то").
    static func words(in text: String) -> [String] {
        let joins: Set<Character> = ["'", "’", "ʼ", "-"]
        var words: [String] = []
        var current = ""
        for character in text {
            if character.isLetter || (joins.contains(character) && !current.isEmpty) {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { String($0.reversed().drop { joins.contains($0) }.reversed()) }.filter { !$0.isEmpty }
    }

    /// A word the dictionary has. All capitals are checked as lowercase: the checker lets any word in capitals
    /// through as an abbreviation, so "GHBDTN" (Caps Lock on) would always read fine.
    func isWord(_ word: String, in language: String) -> Bool {
        let checked = word.count > 1 && word == word.uppercased() && word != word.lowercased() ? word.lowercased() : word
        let key = language + "|" + checked
        if let known = words[key] { return known }
        let found = NSSpellChecker.shared.checkSpelling(of: checked, startingAt: 0, language: language, wrap: false,
                                                        inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        if words.count > 2000 { words.removeAll() }
        words[key] = found
        return found
    }

    /// The start of a longer word the dictionary has: "hel" for "hello". The words found for one start answer the
    /// next letter's too, and a start with none rules out every longer one.
    func startsWord(_ start: String, in language: String) -> Bool {
        let lower = start.lowercased()
        if deadStarts[language]?.contains(where: { lower.hasPrefix($0) }) == true { return false }
        if starts.contains(where: { $0.language == language && lower.hasPrefix($0.start) && $0.words.contains { $0.count > lower.count && $0.lowercased().hasPrefix(lower) } }) {
            return true
        }
        let found = (NSSpellChecker.shared.completions(forPartialWordRange: NSRange(location: 0, length: (start as NSString).length), in: start,
                                                       language: language, inSpellDocumentWithTag: 0) ?? [])
            .filter { $0.count > lower.count && $0.lowercased().hasPrefix(lower) }
        if found.isEmpty {
            if deadStarts[language, default: []].count > 200 { deadStarts[language] = [] }
            deadStarts[language, default: []].insert(lower)
            return false
        }
        if starts.count > 32 { starts.removeFirst() }
        starts.append((language, lower, found))
        return true
    }
}

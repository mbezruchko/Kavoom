import AppKit
import NaturalLanguage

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
        // Any real part of what was typed means it was meant: "hello ghbdtn" stays as it is. But for a word split by keys
        // that are letters in the other layout, when it reads as one whole word there ("uhf;lfyt", `isSplitWord`).
        let typedLanguages = speller.languages(for: script, layouts: layouts)
        let typedSoFar = partial && typed.last?.isWhitespace != true
        let meant = speller.knownShare(text, languages: typedLanguages, partial: typedSoFar) > 0.4
        // Short words typed with the wrong layout on, each too short to tell by alone, that read as common ones together
        // ("Ш пщ ещ еру" is "I go to the"; `isPhrase`).
        if meant, let phrase = conversions.first(where: { isPhrase(typed: text, as: $0, layouts: layouts, speller: speller) }) {
            return [Guess(text: phrase.text, readsFine: true)]
        }
        if meant, text.contains(where: \.isWhitespace) || !isSplit(text) || hasClearWord(text, languages: typedLanguages, speller: speller) {
            return []
        }
        let guesses = conversions.map { conversion in
            let languages = conversion.to.script.map { speller.languages(for: $0, layouts: layouts) } ?? []
            return Guess(text: conversion.text,
                         readsFine: CommandRanker.destination(from: conversion.text) != nil
                             || speller.knownShare(conversion.text, languages: languages, partial: false) >= 0.75)
        }
        if meant { return guesses.filter { $0.readsFine && isSplitWord($0.text) } }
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
    /// first: no part of the word is a word as typed (but for short pieces of a word split by keys that are letters in
    /// the other layout, `isSplit`), the whole reading is real words, and only one layout reads it so ("lsv" is "дым"
    /// in Russian and "дім" in Ukrainian: neither is picked). Never for a word you took a fix back
    /// on, nor one with digits, @, / or :, an address or an e-mail, or under three letters.
    /// `partial`: the word may not be finished (typing paused in it), so the start of a real word ("hel") is left too.
    static func autoFix(_ word: String, layouts: [KeyboardLayout] = KeyboardLayout.enabled, speller: Speller = .shared,
                        exceptions: Set<String> = [], partial: Bool = false) -> KeyboardLayout.Conversion? {
        guard word.count <= 40, !word.contains(where: { $0.isWhitespace || $0.isNumber || "@/:".contains($0) }),
              word.filter(\.isLetter).count >= 3, !isAddress(word), !isAcronym(word), !exceptions.contains(word.lowercased()) else { return nil }
        let conversions = KeyboardLayout.conversions(of: word, among: layouts)
        guard let script = conversions.first?.from.script else { return nil }
        let typedLanguages = speller.languages(for: script, layouts: layouts)
        // Without a dictionary for what was typed, there's no telling it isn't a word.
        guard !typedLanguages.isEmpty,
              !partial || !typedLanguages.contains(where: { speller.startsWord(word, in: $0) }) else { return nil }
        let meant = Speller.words(in: word).contains(where: { part in part.count >= 2 && typedLanguages.contains { speller.isWord(part, in: $0) } })
            || speller.knownShare(word, languages: typedLanguages, partial: false) >= 0.34
        // A part of it that's a word means it was meant; but for short pieces between keys that are letters in the other
        // layout, when what it reads as there is one whole word (`isSplitWord`).
        if meant, !isSplit(word) || hasClearWord(word, languages: typedLanguages, speller: speller) { return nil }
        let fixes = conversions.filter { conversion in
            guard let target = conversion.to.script, conversion.text.filter(\.isLetter).count >= 3, !isAddress(conversion.text),
                  !conversion.text.contains(where: { $0.isNumber || "@/:".contains($0) }) else { return false }
            return speller.knownShare(conversion.text, languages: speller.languages(for: target, layouts: layouts), partial: false) == 1
        }
        guard fixes.count == 1, let fix = fixes.first else { return nil }
        return !meant || isSplitWord(fix.text) ? fix : nil
    }

    /// Words typed with the wrong layout on that read as a phrase in `reading`'s layout: two or more, each a short word
    /// fixed by the ones around it (`LayoutAutoFix.runWord`) or one not a word as typed that reads as real words.
    static func isPhrase(typed text: String, as reading: KeyboardLayout.Conversion, layouts: [KeyboardLayout], speller: Speller) -> Bool {
        let typed = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let read = reading.text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard typed.count >= 2, typed.count == read.count, let own = reading.from.script, let target = reading.to.script else { return false }
        let ownLanguages = speller.languages(for: own, layouts: layouts), targetLanguages = speller.languages(for: target, layouts: layouts)
        return zip(typed, read).allSatisfy { typed, read in
            if typed.count <= 3 { return LayoutAutoFix.runWord(typed, into: target, via: reading, layouts: layouts, speller: speller) != nil }
            return !Speller.words(in: typed).contains { part in part.count >= 2 && ownLanguages.contains { speller.isWord(part, in: $0) } }
                && speller.knownShare(read, languages: targetLanguages, partial: false) == 1
        }
    }

    /// Two or three Latin capitals and nothing else ("CSV", "PDF"): an abbreviation, typed as it's meant ("CSV" reads
    /// as "СІМ", a Ukrainian word). In Cyrillic it's the other way round: "ЗВА" is "PDF" typed with Russian on, as
    /// those who write in Cyrillic type the Latin ones. Caps Lock on in the wrong layout types longer words, which are
    /// fixed.
    static func isAcronym(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        return (2...3).contains(letters.count) && letters.allSatisfy { $0.isUppercase && KeyboardLayout.script(of: $0) == "Latn" }
    }

    // MARK: Words split by punctuation

    /// Keys between its letters that aren't letters here (";", ",", ".", "[", "'" with ABC on) and may be in the other
    /// layout, where they're "ж", "б", "ю", "х", "э". The pieces between them aren't words of their own: "uhf;lfyt" is
    /// "граждане" typed with ABC on, and its "uhf" is no abbreviation. Only between letters: a word with a comma or a
    /// full stop after it ("API,", "lek.") is that word, typed as it's meant.
    static func isSplit(_ text: String) -> Bool {
        let characters = Array(text)
        guard let first = characters.firstIndex(where: \.isLetter), let last = characters.lastIndex(where: \.isLetter) else { return false }
        return characters[first...last].contains { !$0.isLetter && !joins.contains($0) }
    }

    /// What joins letters into one word ("don't", "кто-то") rather than splitting them.
    private static let joins: Set<Character> = ["'", "’", "ʼ", "-"]

    /// A piece of `text` that's clearly a word as typed: one of four letters or more the dictionary has, a common short
    /// one, or an abbreviation of three letters ("etc", "Mrs"). Not one of two letters ("tv" in "vj;tv", можем), nor
    /// another of three the dictionary has only as an abbreviation or a rare word ("uhf", "db", "fh").
    static func hasClearWord(_ text: String, languages: [String], speller: Speller) -> Bool {
        Speller.words(in: text).contains { part in
            part.count >= 4 ? languages.contains { speller.isWord(part, in: $0) }
                : isCommonShortWord(part, in: languages) || (part.count == 3 && isMeantShortWord(part, in: languages))
        }
    }

    /// The reading of a split word that's one whole word, of four letters or more, every key between its letters a
    /// letter in it: "граждане", "любви", "архив". Shorter ones are left as typed: "re." reads as "кую".
    static func isSplitWord(_ text: String) -> Bool {
        text.allSatisfy { $0.isLetter || joins.contains($0) } && text.filter(\.isLetter).count >= 4 && Speller.words(in: text).count == 1
    }

    /// One of the short words common in these languages: those too short to tell by on their own
    /// (`LayoutAutoFix.shortWords`) and the common ones of three letters (`commonShortWords`).
    static func isCommonShortWord(_ text: String, in languages: [String]) -> Bool {
        let lower = text.lowercased()
        return LayoutAutoFix.isShortWord(lower, in: languages) || languages.contains { commonShortWords[$0]?.contains(lower) == true }
    }

    /// A short word written on purpose in these languages: a common one (`isCommonShortWord`), or an abbreviation
    /// written in prose ("vs", "kb", "etc", "Mrs."), which a word typed with the wrong layout on never reads as.
    static func isMeantShortWord(_ text: String, in languages: [String]) -> Bool {
        let lower = text.lowercased()
        return isCommonShortWord(lower, in: languages) || languages.contains { abbreviations[$0]?.contains(lower) == true }
    }

    /// Common words of three letters, by language, beside those of one or two letters (`LayoutAutoFix.shortWords`).
    static let commonShortWords: [String: Set<String>] = [
        "en": ["the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our", "out",
               "day", "get", "has", "him", "his", "how", "man", "new", "now", "old", "see", "two", "way", "who", "boy", "did",
               "its", "let", "put", "say", "she", "too", "use", "yes", "yet", "ago", "add", "age", "ask", "big", "bad", "end",
               "few", "got", "far", "own", "off", "run", "set", "try", "why", "may", "per", "via", "max", "min", "top", "ten",
               "six", "lot", "low", "job", "car", "buy", "pay", "fix", "map", "web", "app", "log", "key", "bar", "foo", "red",
               "god", "war", "law", "art", "air", "sun", "sea", "eye", "leg", "arm", "cat", "dog", "box", "cup", "tea", "i'm",
               "i'd"],
        "de": ["der", "die", "das", "und", "ist", "ein", "mit", "den", "von", "sie", "auf", "für", "ich", "dem", "des", "aus",
               "bei", "nur", "was", "wie", "wir", "ihr", "man", "uns", "zum", "zur", "vor", "hat", "war", "bin", "gut", "neu"],
        "ru": ["как", "что", "это", "все", "всё", "был", "она", "они", "оно", "нет", "его", "так", "уже", "для", "вот", "кто",
               "где", "чем", "там", "тут", "еще", "ещё", "мой", "моя", "моё", "мое", "мои", "тот", "при", "год", "раз", "без",
               "под", "над", "про", "или", "ему", "ней", "нем", "нём", "них", "чей", "чья", "чьё", "чьи", "нас", "тех", "той",
               "том", "тем", "эти", "эта", "сам", "мог", "дом", "два", "три", "сто", "бог", "ага", "угу", "ого", "кем", "чём",
               "ваш", "наш", "вся", "всю", "сей", "оба", "лет", "ест", "иду", "шёл", "дал", "ее", "ах", "ох", "эх", "эй", "ай",
               "ух", "ль", "ж", "б", "ок", "аж"],
        "uk": ["але", "так", "все", "вже", "мій", "моя", "моє", "мої", "для", "про", "без", "під", "над", "при", "він", "яка",
               "які", "яке", "хто", "чим", "нас", "вас", "нам", "вам", "ось", "або", "аби", "щоб", "той", "цей", "ця", "ці",
               "раз", "рік", "там", "тут", "ані", "лиш", "нею", "них", "їй", "їм", "наш", "ваш", "два", "три", "сто", "дім",
               "бог", "ага", "ого", "ох", "ах", "ой", "от", "ти"],
    ]

    /// Short abbreviations written in prose, by language: as typed they're meant, but no word typed with the wrong
    /// layout on is put right into one. None that's a common word typed in another layout ("vs" is "мы", "kb" is "ли",
    /// "шт" is "in"): that word is the likelier.
    static let abbreviations: [String: Set<String>] = [
        "en": ["etc", "mrs", "inc", "ltd", "vol", "fig", "est", "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "oct",
               "nov", "dec", "mon", "tue", "wed", "thu", "fri", "sat", "mb", "gb", "tb", "pc", "tv", "id", "ai", "eu", "uk",
               "pm", "mr", "ms", "dr", "st", "re", "js", "io", "os", "ui", "ux", "qa", "hr", "ad", "co", "eg", "ie"],
        "de": ["usw", "bzw", "evtl", "ca", "bsp", "nr", "str"],
        "ru": ["тыс", "руб", "млн", "млрд", "др", "пр", "см", "гг", "вв", "ул", "им", "г", "ии"],
        "uk": ["тис", "грн", "млн", "ін", "див", "вул", "р"],
    ]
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
    /// short words in that layout and not in their own (`runWord`): "z yt ghbdtn " becomes "я не привет ", "z yt могу "
    /// becomes "я не могу ", "Ш пщ ещ еру school " becomes "I go to the school ". A short word of its own layout ("a",
    /// "I", "in") stops it, and stays.
    ///
    /// A short word too short to tell by on its own ("пщ"), or a word of its own elsewhere ("еру" is one in Ukrainian),
    /// is fixed by what's around it: with the short words before it that read so too ("Ш пщ ещ еру " is "I go to the "),
    /// or after a word typed in the layout it reads in already ("I go to еру " is "I go to the ").
    ///
    /// `preceding`: the text before the word; `gap`, `tail`: the spaces after it and what's been typed since. Nil when
    /// nothing changes. `words`: what was typed, to leave alone from then on if the edit is taken back.
    struct Plan: Equatable {
        let expected: String
        let replacement: String
        let words: [String]
        /// The layouts the change is from and to: the Mac's switches to its target.
        let conversion: KeyboardLayout.Conversion
    }

    static func plan(preceding: String, word: String, gap: String = "", tail: String = "", fix: KeyboardLayout.Conversion?,
                     layouts: [KeyboardLayout] = KeyboardLayout.enabled, speller: Speller = .shared, exceptions: Set<String> = []) -> Plan? {
        // The word fixed on its own, and the short words before it.
        if let fix {
            guard let target = fix.to.script else { return nil }
            let run = runBefore(preceding, into: target, via: fix, layouts: layouts, speller: speller, exceptions: exceptions)
            return edit(run, word: word, gap: gap, tail: tail, finished: fix, conversion: fix)
        }
        // A short word fixed by what's around it: the short words before it, or a word in its reading's layout. Only once
        // it's finished (a space after it): typing paused in a longer one ("ещ" for "ещё") is no word yet.
        // Not while it reads so in two layouts of a script (Russian and Ukrainian: "lj" is "до" in both): which one
        // typing goes on in isn't known yet, and the word that tells fixes it with the rest (`runBefore`).
        let readings = gap.isEmpty || isCapitalLetter(word) || exceptions.contains(word.lowercased()) ? []
            : runReadings(word, into: nil, via: nil, layouts: layouts, speller: speller)
        if let own = readings.first, let target = own.to.script,
           Set(readings.filter { $0.to.script == target }.map(\.to.id)).count == 1 {
            let run = runBefore(preceding, into: target, via: own, layouts: layouts, speller: speller, exceptions: exceptions)
            if !run.isEmpty || (own.text.filter(\.isLetter).count >= 3 && isWord(before: preceding, in: target, layouts: layouts, speller: speller)) {
                return edit(run, word: word, gap: gap, tail: tail, finished: own, conversion: own)
            }
        }
        // Typed in the right layout already: the short words before it.
        let scripts = Set(word.compactMap(KeyboardLayout.script(of:)))
        guard scripts.count == 1, let target = scripts.first, word.filter(\.isLetter).count >= 2,
              speller.knownShare(word, languages: speller.languages(for: target, layouts: layouts), partial: false) == 1 else { return nil }
        let run = runBefore(preceding, into: target, via: nil, layouts: layouts, speller: speller, exceptions: exceptions)
        guard let first = run.first else { return nil }
        return edit(run, word: word, gap: gap, tail: tail, finished: nil, conversion: first.conversion)
    }

    /// A short word before another, typed with the wrong layout on, as it reads in the right one.
    private typealias RunWord = (typed: String, converted: String, gap: String, conversion: KeyboardLayout.Conversion)

    /// The short words right before the end of `preceding`, in the same line, each typed in another script than
    /// `target` and reading as a common short word in it (`runWord`), nearest first; `via`: the layouts a word after them
    /// was read in, which they're read in too where they can be.
    private static func runBefore(_ preceding: String, into target: String, via: KeyboardLayout.Conversion?, layouts: [KeyboardLayout],
                                  speller: Speller, exceptions: Set<String>) -> [RunWord] {
        var run: [RunWord] = []
        var rest = Substring(preceding)
        while run.count < 8 {
            let space = rest.reversed().prefix { $0 == " " || $0 == "\u{A0}" }
            guard !space.isEmpty else { break }
            let beforeSpace = rest.dropLast(space.count)
            let token = String(beforeSpace.reversed().prefix { !$0.isWhitespace }.reversed())
            guard !token.isEmpty, !exceptions.contains(token.lowercased()),
                  let conversion = runWord(token, into: target, via: via, layouts: layouts, speller: speller) else { break }
            run.append((token, conversion.text, String(space.reversed()), conversion))
            rest = beforeSpace.dropLast(token.count)
            // A capital letter alone starts a sentence ("Z yt", "Ш пщ"); within one it's a name of something ("plan B").
            if isCapitalLetter(token) { break }
        }
        return run
    }

    /// A short word typed with the wrong layout on, as it reads in another (`target`, any when nil): three characters at
    /// most, not a short word written on purpose in its own languages (`LayoutFix.isMeantShortWord`), and a common short
    /// word in the other's (`LayoutFix.isCommonShortWord`): "пщ" is "go", "yt" is "не", "еру" is "the".
    static func runWord(_ token: String, into target: String?, via: KeyboardLayout.Conversion?, layouts: [KeyboardLayout],
                        speller: Speller) -> KeyboardLayout.Conversion? {
        runReadings(token, into: target, via: via, layouts: layouts, speller: speller).first
    }

    /// Every reading of a short word that makes it one of a run (`runWord`), in the order they're preferred.
    private static func runReadings(_ token: String, into target: String?, via: KeyboardLayout.Conversion?, layouts: [KeyboardLayout],
                                    speller: Speller) -> [KeyboardLayout.Conversion] {
        let scripts = Set(token.compactMap(KeyboardLayout.script(of:)))
        guard token.count <= 3, scripts.count == 1, let own = scripts.first, own != target, !LayoutFix.isAcronym(token) else { return [] }
        let ownLanguages = speller.languages(for: own, layouts: layouts)
        guard !Speller.words(in: token).contains(where: { LayoutFix.isMeantShortWord($0, in: ownLanguages) }) else { return [] }
        // Read in the layouts of the word after it, where they type it; otherwise in the layout whose own language has the
        // word ("vb" is "ми" in Ukrainian and Russian alike, a word only in Ukrainian), so typing goes on in that one.
        var readings: [(reading: KeyboardLayout.Conversion, languages: [String])] = []
        if let via, via.from.script == own, via.to.script == target ?? via.to.script, via.from.types(token), let script = via.to.script {
            readings = [(KeyboardLayout.Conversion(text: via.from.retyped(token, in: via.to), from: via.from, to: via.to),
                         speller.languages(for: script, layouts: layouts))]
        } else {
            for source in layouts where source.script == own && source.types(token) {
                for other in layouts where other.script != nil && other.script != own && (target == nil || other.script == target) {
                    readings.append((KeyboardLayout.Conversion(text: source.retyped(token, in: other), from: source, to: other),
                                     other.language.map { [Locale.Language(identifier: $0).languageCode?.identifier ?? $0] } ?? []))
                }
            }
        }
        return readings.filter { reading, languages in
            reading.text.allSatisfy({ $0.isLetter || "'’ʼ".contains($0) }) && LayoutFix.isCommonShortWord(reading.text, in: languages)
        }.map(\.reading)
    }

    /// A capital letter on its own: "Z", "Ш", "B".
    private static func isCapitalLetter(_ token: String) -> Bool {
        token.count == 1 && token.first?.isUppercase == true
    }

    /// Whether the last word of `preceding`, right before the spaces it ends in, is a real word typed in `script`.
    private static func isWord(before preceding: String, in script: String, layouts: [KeyboardLayout], speller: Speller) -> Bool {
        let rest = preceding.reversed().drop { $0 == " " || $0 == "\u{A0}" }
        guard rest.count < preceding.count else { return false }
        let token = String(rest.prefix { !$0.isWhitespace }.reversed())
        let letters = token.filter(\.isLetter)
        return !letters.isEmpty && Set(letters.compactMap(KeyboardLayout.script(of:))) == [script]
            && speller.knownShare(token, languages: speller.languages(for: script, layouts: layouts), partial: false) == 1
    }

    /// The edit: the run of short words before the word, read in the other layout, and the word read so too
    /// (`finished`) or as typed, with the letters typed after it read as it is.
    private static func edit(_ run: [RunWord], word: String, gap: String, tail: String, finished: KeyboardLayout.Conversion?,
                             conversion: KeyboardLayout.Conversion) -> Plan {
        let ordered = run.reversed()
        let expected = ordered.map { $0.typed + $0.gap }.joined() + word + gap + tail
        let fixedTail = finished.map { $0.from.retyped(tail, in: $0.to) } ?? tail
        let replacement = ordered.map { $0.converted + $0.gap }.joined() + (finished?.text ?? word) + gap + fixedTail
        return Plan(expected: expected, replacement: replacement, words: ordered.map(\.typed) + (finished == nil ? [] : [word]),
                    conversion: conversion)
    }

    /// What replaces the word, the spaces and the letters after it: the word fixed, the letters typed after it fixed
    /// the same way (the layout hadn't switched yet when they were typed).
    static func replacement(for found: (word: String, gap: String, tail: String), with fix: KeyboardLayout.Conversion) -> (expected: String, replacement: String) {
        (found.word + found.gap + found.tail, fix.text + found.gap + fix.from.retyped(found.tail, in: fix.to))
    }
}

/// The Mac's spelling dictionaries, asked word by word, and its lemmatizers for the words they lack: whether text is
/// real words, in the languages of the keyboard layouts and the languages you've listed in System Settings. Answers
/// are kept for the next letter, which asks about nearly the same text.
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

    /// A word the dictionary has, or the language's lemmatizer knows (`lemmatizes`). A word with capitals after its
    /// first letter is checked in lowercase: the checker lets any word in capitals through as an abbreviation, and one
    /// with capitals inside as a name ("iPhone"), so "GHBDTN" (Caps Lock on) or "ЗВАб" ("PDF," read in Russian) would
    /// always read fine. Longer than words get (`longestWord`) is none: Apple's Ukrainian dictionary lets through
    /// anything of 37 letters or more, which a long name in code typed with ABC on reads as.
    func isWord(_ word: String, in language: String) -> Bool {
        let checked = word.dropFirst().contains(where: \.isUppercase) ? word.lowercased() : word
        let key = language + "|" + checked
        if let known = words[key] { return known }
        let found = checked.count <= Self.longestWord
            && (NSSpellChecker.shared.checkSpelling(of: checked, startingAt: 0, language: language, wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
                || lemmatizes(checked, in: language))
        if words.count > 2000 { words.removeAll() }
        words[key] = found
        return found
    }

    /// The most letters a word is read as one with.
    static let longestWord = 32

    /// Words the spelling dictionary lacks that the language's lemmatizer (NaturalLanguage's, which has English,
    /// German and Russian among others) knows: Apple's Russian dictionary hasn't "готовка" or its forms, the
    /// lemmatizer has them. A word counts when it's read as one whole word with a lemma, has five letters or more, and
    /// isn't a name (whose lemma is capitalized: "инна" is Инна). Shorter ones are left to the dictionary: a few keys
    /// typed in the other layout make one often enough ("ирге").
    private func lemmatizes(_ word: String, in language: String) -> Bool {
        guard word.filter(\.isLetter).count >= 5, let tagger = lemmatizer(for: language) else { return false }
        let lower = word.lowercased()
        let whole = lower.startIndex..<lower.endIndex
        tagger.string = lower
        tagger.setLanguage(NLLanguage(rawValue: language), range: whole)
        let (lemma, range) = tagger.tag(at: lower.startIndex, unit: .word, scheme: .lemma)
        guard range == whole, let first = lemma?.rawValue.first else { return false }
        return !first.isUppercase
    }

    /// A lemmatizer for each language that has one, made the first time it's asked for.
    private var lemmatizers: [String: NLTagger?] = [:]

    private func lemmatizer(for language: String) -> NLTagger? {
        if let tagger = lemmatizers[language] { return tagger }
        let tagger = NLTagger.availableTagSchemes(for: .word, language: NLLanguage(rawValue: language)).contains(.lemma)
            ? NLTagger(tagSchemes: [.lemma]) : nil
        // Kept when there's none too, so it isn't asked about again.
        lemmatizers.updateValue(tagger, forKey: language)
        return tagger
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

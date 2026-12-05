import Carbon
import Foundation

/// A keyboard layout the Mac has, as its keys type: read from the layout itself with UCKeyTranslate, so every pair
/// someone types in (ABC and Russian, German and Ukrainian, French and Greek) works without tables of our own, and
/// each layout's own punctuation and letters (Apple's Russian puts the full stop on ⇧7, Russian – PC on the slash
/// key) come out as that layout has them.
nonisolated struct KeyboardLayout: Sendable, Equatable, CustomStringConvertible {
    /// A key, and the modifiers held with it.
    struct Key: Hashable, Sendable {
        let code: UInt16
        let layer: Layer
    }

    /// The modifiers a key is read with. Shift and Option, alone and together; Command and Control type no text.
    enum Layer: Int, CaseIterable, Sendable {
        case plain, shift, option, shiftOption

        /// UCKeyTranslate's modifier state: Carbon's modifier bits, shifted down a byte.
        var modifierState: UInt32 {
            switch self {
            case .plain: 0
            case .shift: UInt32(shiftKey >> 8)
            case .option: UInt32(optionKey >> 8)
            case .shiftOption: UInt32((shiftKey | optionKey) >> 8)
            }
        }

        /// What you type without Option: where letters are, and what typing in the wrong layout is made of.
        var isBasic: Bool { self == .plain || self == .shift }
    }

    /// The input source's ID, like com.apple.keylayout.Russian.
    let id: String
    /// The language it's for: the first the layout lists ("ru" for Russian, "en" for ABC, "de" for German).
    let language: String?
    /// The script its letters are written in (`KeyboardLayout.script(of:)`): "Latn", "Cyrl", "Grek".
    let script: String?
    private let typed: [Key: Character]
    private let keys: [Character: Key]

    var description: String { id }

    static func == (a: KeyboardLayout, b: KeyboardLayout) -> Bool { a.id == b.id }

    /// The character a key types, if it types one.
    func character(at key: Key) -> Character? { typed[key] }

    /// The key that types a character: without Option when it can, the lowest key code first.
    func key(for character: Character) -> Key? { keys[character] }

    init(id: String, language: String?, typed: [Key: Character]) {
        self.id = id
        self.language = language
        self.typed = typed
        var keys: [Character: Key] = [:]
        for layer in Layer.allCases {
            for (key, character) in typed.filter({ $0.key.layer == layer }).sorted(by: { $0.key.code < $1.key.code }) where keys[character] == nil {
                keys[character] = key
            }
        }
        self.keys = keys
        // The script most of its plain keys' letters are in.
        var counts: [String: Int] = [:]
        for (key, character) in typed where key.layer == .plain {
            if let script = Self.script(of: character) { counts[script, default: 0] += 1 }
        }
        script = counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    // MARK: Reading the Mac's layouts

    /// The keys read: the main block's letters, digits and punctuation, the key left of 1 (and its ISO twin)
    /// included. Return, Tab and Space aren't, nor the keypad, whose full stop would otherwise stand in for the main one.
    private static let keyCodes: [UInt16] = (0...50).filter { ![36, 48, 49].contains($0) }

    /// The keyboard layouts turned on in System Settings, in the order they're listed there. Read once, and again
    /// when they change. Text Input Sources are only asked on the main thread, which they insist on.
    @MainActor static var enabled: [KeyboardLayout] {
        if let cached = EnabledCache.layouts { return cached }
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        let sources = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
        let layouts = sources.compactMap { read($0, keyboardType: UInt32(LMGetKbdType())) }
        EnabledCache.layouts = layouts
        EnabledCache.watch()
        return layouts
    }

    /// Layouts the Mac has, turned on or not, by ID, in the order asked: for tests, which can't go by what this Mac
    /// has turned on. `keyboardType`: the physical keyboard the keys are read for (ANSI by default, so the key left
    /// of 1 reads the same on any Mac).
    @MainActor static func installed(_ ids: [String], keyboardType: UInt32 = 40) -> [KeyboardLayout] {
        let filter = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
                      kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        let sources = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
        let byID = Dictionary(sources.compactMap { source in property(source, kTISPropertyInputSourceID).map { ($0 as String, source) } },
                              uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0].flatMap { read($0, keyboardType: keyboardType) } }
    }

    private enum EnabledCache {
        nonisolated(unsafe) static var layouts: [KeyboardLayout]?
        nonisolated(unsafe) static var watching = false

        /// Turning a layout on or off in System Settings reads them afresh next time.
        static func watch() {
            guard !watching else { return }
            watching = true
            DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
                                                                object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { layouts = nil }
            }
        }
    }

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? T
    }

    /// Every key on each layer, through the layout's own Unicode key map. Input methods (Pinyin, Kana) have none.
    private static func read(_ source: TISInputSource, keyboardType: UInt32) -> KeyboardLayout? {
        guard let id: String = property(source, kTISPropertyInputSourceID),
              let data: Data = (property(source, kTISPropertyUnicodeKeyLayoutData) as CFData?).map({ $0 as Data }) else { return nil }
        let languages: [String] = property(source, kTISPropertyInputSourceLanguages) ?? []
        var typed: [Key: Character] = [:]
        data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for layer in Layer.allCases {
                for code in keyCodes {
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var characters = [UniChar](repeating: 0, count: 4)
                    // Dead keys (German's ^ and ´) give their own mark rather than waiting for the next key.
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), layer.modifierState, keyboardType,
                                                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
                    guard status == noErr, length > 0 else { continue }
                    let text = String(utf16CodeUnits: characters, count: length)
                    guard text.count == 1, let character = text.first, !character.isWhitespace,
                          !character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { continue }
                    typed[Key(code: code, layer: layer)] = character
                }
            }
        }
        return typed.isEmpty ? nil : KeyboardLayout(id: id, language: languages.first, typed: typed)
    }

    // MARK: Retyping

    /// Whether this layout could have typed the whole text: every letter without Option (no one types a word with
    /// Option held), anything else on any layer; spaces and line breaks are the same in every layout.
    func types(_ text: String) -> Bool {
        text.allSatisfy { character in
            if character.isWhitespace { return true }
            guard let key = keys[character] else { return false }
            return key.layer.isBasic || !character.isLetter
        }
    }

    /// The text as the same keys type it in `other`. A key `other` types nothing on stays as it was.
    func retyped(_ text: String, in other: KeyboardLayout) -> String {
        String(text.map { character in
            guard !character.isWhitespace, let key = keys[character] else { return character }
            return other.typed[key] ?? character
        })
    }

    /// Text typed with one layout, as the same keys type it in another.
    struct Conversion: Equatable, Sendable {
        let text: String
        let from: KeyboardLayout
        let to: KeyboardLayout
    }

    /// What `text` becomes typed with each other layout's keys: "ghbdtn" as "привет", "руддщ" as "hello". Only
    /// across scripts (Latin to Cyrillic and back, not ABC to German, where "yes" and "zes" are both a key away), only
    /// from a layout that could have typed all of it, and nothing for text that mixes scripts, where it isn't clear
    /// which part was meant. Each text once, in the order the layouts are listed.
    static func conversions(of text: String, among layouts: [KeyboardLayout]) -> [Conversion] {
        let scripts = Set(text.compactMap(script(of:)))
        guard scripts.count == 1, let script = scripts.first else { return [] }
        var seen = Set<String>()
        var found: [Conversion] = []
        for source in layouts where source.script == script && source.types(text) {
            for target in layouts where target.script != nil && target.script != script {
                let converted = source.retyped(text, in: target)
                guard converted != text, seen.insert(converted).inserted else { continue }
                found.append(Conversion(text: converted, from: source, to: target))
            }
        }
        return found
    }

    // MARK: Switching

    /// The keyboard layout you're typing with, by its input source ID.
    @MainActor static func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return property(source, kTISPropertyInputSourceID)
    }

    /// Switches the Mac to the layout with this ID, as choosing it in the menu bar does: only one that's turned on,
    /// and never in a test run, which mustn't change the Mac's layout under the person using it.
    @MainActor static func select(_ id: String) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first else { return }
        TISSelectInputSource(source)
    }

    // MARK: Scripts

    /// The script a letter is written in, by its Unicode block: "Latn", "Cyrl", "Grek" and the others keyboards
    /// type. Nil for anything that isn't a letter, and for letters every script shares (the Ukrainian apostrophe ʼ).
    static func script(of character: Character) -> String? {
        guard character.isLetter, let scalar = character.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFF21...0xFF5A: return "Latn"
        case 0x370...0x3FF, 0x1F00...0x1FFF: return "Grek"
        case 0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F: return "Cyrl"
        case 0x530...0x58F: return "Armn"
        case 0x590...0x5FF: return "Hebr"
        case 0x600...0x6FF, 0x750...0x77F, 0x8A0...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return "Arab"
        case 0x900...0x97F: return "Deva"
        case 0xE00...0xE7F: return "Thai"
        case 0x10A0...0x10FF, 0x1C90...0x1CBF: return "Geor"
        case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return "Hang"
        case 0x2B0...0x2FF: return nil
        default: return "Zyyy"
        }
    }
}

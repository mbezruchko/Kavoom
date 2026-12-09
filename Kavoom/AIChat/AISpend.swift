import Foundation

/// What one reply used, as its provider counted it.
nonisolated struct AIUsage: Sendable, Equatable {
    /// Input tokens that weren't read from or written to the provider's cache.
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0
    /// Searches Anthropic ran on its side, each charged on top of the tokens.
    var webSearches = 0

    var isEmpty: Bool { self == AIUsage() }
    /// Every input token of the request, cached or not.
    var promptTokens: Int { input + cacheWrite + cacheRead }
}

/// Dollars per million tokens.
nonisolated struct AIPrice: Sendable, Equatable {
    var input: Double
    var output: Double
    var cacheWrite: Double
    var cacheRead: Double

    init(input: Double, output: Double, cacheWrite: Double? = nil, cacheRead: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheWrite = cacheWrite ?? input
        self.cacheRead = cacheRead ?? input
    }

    func cost(of usage: AIUsage) -> Double {
        (Double(usage.input) * input + Double(usage.output) * output
            + Double(usage.cacheWrite) * cacheWrite + Double(usage.cacheRead) * cacheRead) / 1_000_000
    }
}

/// Settings › AI Features › AI Connection › Monthly spending limit: what the AI has cost on each service's key this
/// month, counted from the tokens its replies report and the service's prices, and the limit after which Kavoom sends
/// nothing more (`AIClient.stream`) until the next month or a higher limit. An estimate: the service's own bill is the
/// one that counts, and a reply cut off midway may be counted short.
@MainActor
enum AISpend {
    /// Anthropic's prices (platform.claude.com/docs/en/about-claude/pricing): base input, output, 5-minute cache write,
    /// cache read. Chats and translation write the 5-minute cache. A model's id matches the first prefix it starts
    /// with, so a longer one stands before the shorter it begins with.
    nonisolated private static let anthropic: [(prefix: String, price: AIPrice)] = [
        ("claude-fable-5-2", AIPrice(input: 8, output: 40, cacheWrite: 10, cacheRead: 0.20)),
        ("claude-mythos-5-2", AIPrice(input: 8, output: 40, cacheWrite: 10, cacheRead: 0.20)),
        ("claude-fable-5-1", AIPrice(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 0.25)),
        ("claude-mythos-5-1", AIPrice(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 0.25)),
        ("claude-fable-5", AIPrice(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)),
        ("claude-mythos-5", AIPrice(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)),
        ("claude-opus-5-5", AIPrice(input: 4, output: 20, cacheWrite: 5, cacheRead: 0.20)),
        ("claude-opus-5", AIPrice(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("claude-opus-4-8", AIPrice(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("claude-opus-4-7", AIPrice(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("claude-opus-4-6", AIPrice(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("claude-opus-4-5", AIPrice(input: 5, output: 25, cacheWrite: 6.25, cacheRead: 0.5)),
        ("claude-opus-4", AIPrice(input: 15, output: 75, cacheWrite: 18.75, cacheRead: 1.5)),
        ("claude-sonnet-5-5", AIPrice(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.10)),
        ("claude-sonnet-5", AIPrice(input: 2, output: 10, cacheWrite: 2.5, cacheRead: 0.2)),
        ("claude-sonnet-4", AIPrice(input: 3, output: 15, cacheWrite: 3.75, cacheRead: 0.3)),
        ("claude-haiku-5-5", AIPrice(input: 0.10, output: 0.50, cacheWrite: 0.125, cacheRead: 0.01)),
        ("claude-haiku-4", AIPrice(input: 1, output: 5, cacheWrite: 1.25, cacheRead: 0.1)),
    ]
    /// Haiku 5.5's prices for a prompt over 100,000 tokens.
    nonisolated private static let haikuLong = AIPrice(input: 0.50, output: 2.50, cacheWrite: 0.625, cacheRead: 0.05)
    nonisolated private static let haikuLongPrompt = 100_000
    /// A model not in the table: priced as the dearest, so a limit errs toward stopping early rather than late.
    nonisolated private static let unknown = AIPrice(input: 10, output: 50, cacheWrite: 12.5, cacheRead: 1)
    /// A web search on Anthropic's side.
    nonisolated static let searchPrice = 0.01

    /// What `usage` of an Anthropic model cost, in dollars.
    nonisolated static func anthropicCost(of usage: AIUsage, model: String) -> Double {
        let id = model.lowercased()
        var price = anthropic.first { id.hasPrefix($0.prefix) }?.price ?? unknown
        if id.hasPrefix("claude-haiku-5-5"), usage.promptTokens > haikuLongPrompt { price = haikuLong }
        return price.cost(of: usage) + Double(usage.webSearches) * searchPrice
    }

    // MARK: Settings

    /// Counting the spending changed (a reply was counted, a limit or price set, the count cleared).
    static let changed = Signal<Void>()

    private static var defaults: UserDefaults { AIChat.defaults }
    private static func limitKey(_ provider: AIChat.Provider) -> String { "AISpendLimit.\(provider.rawValue)" }
    private static func spentKey(_ provider: AIChat.Provider) -> String { "AISpent.\(provider.rawValue)" }
    private static func monthKey(_ provider: AIChat.Provider) -> String { "AISpentMonth.\(provider.rawValue)" }
    private static let priceInKey = "AISpendPriceIn"
    private static let priceOutKey = "AISpendPriceOut"

    /// The month a count belongs to, as "2026-12".
    nonisolated static func month(of date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// The most to spend a month on the provider's key, in dollars; nil for no limit.
    static func limit(for provider: AIChat.Provider) -> Double? {
        guard let value = defaults.object(forKey: limitKey(provider)) as? Double, value > 0 else { return nil }
        return value
    }

    static func setLimit(_ limit: Double?, for provider: AIChat.Provider) {
        if let limit, limit > 0 { defaults.set(limit, forKey: limitKey(provider)) } else { defaults.removeObject(forKey: limitKey(provider)) }
        changed.send()
    }

    /// What was spent this month on the provider's key, in dollars; a new month starts again from nothing.
    static func spent(for provider: AIChat.Provider, now: Date = Date()) -> Double {
        guard defaults.string(forKey: monthKey(provider)) == month(of: now) else { return 0 }
        return defaults.double(forKey: spentKey(provider))
    }

    /// Counts the spending from nothing again, as after topping the key up.
    static func resetSpent(for provider: AIChat.Provider) {
        defaults.removeObject(forKey: spentKey(provider))
        defaults.removeObject(forKey: monthKey(provider))
        changed.send()
    }

    /// An OpenAI-compatible service's prices per million tokens, which no table holds: set by the person, in dollars.
    /// Left empty, a server on this Mac, nothing is charged.
    static var customPrice: AIPrice? {
        let input = defaults.object(forKey: priceInKey) as? Double ?? 0
        let output = defaults.object(forKey: priceOutKey) as? Double ?? 0
        return input > 0 || output > 0 ? AIPrice(input: input, output: output) : nil
    }

    static func setCustomPrice(input: Double?, output: Double?) {
        for (key, value) in [(priceInKey, input), (priceOutKey, output)] {
            if let value, value > 0 { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        changed.send()
    }

    /// Whether replies on the provider's key are counted at all: Anthropic's always are; an OpenAI-compatible service's
    /// once it has a price, which is also when the server is asked to report what each reply used.
    static func counts(_ provider: AIChat.Provider) -> Bool {
        provider == .anthropic || customPrice != nil
    }

    // MARK: Counting

    /// What `usage` cost on the provider's key.
    static func cost(of usage: AIUsage, provider: AIChat.Provider, model: String) -> Double {
        switch provider {
        case .anthropic: anthropicCost(of: usage, model: model)
        case .openAICompatible: customPrice?.cost(of: usage) ?? 0
        }
    }

    /// A reply's usage, added to this month's spending.
    static func record(_ usage: AIUsage, provider: AIChat.Provider, model: String, now: Date = Date()) {
        guard !usage.isEmpty else { return }
        let cost = cost(of: usage, provider: provider, model: model)
        guard cost > 0 else { return }
        defaults.set(spent(for: provider, now: now) + cost, forKey: spentKey(provider))
        defaults.set(month(of: now), forKey: monthKey(provider))
        changed.send()
    }

    /// Whether this month's spending has reached the limit.
    static func isOver(_ provider: AIChat.Provider, now: Date = Date()) -> Bool {
        guard let limit = limit(for: provider) else { return false }
        return spent(for: provider, now: now) >= limit
    }

    /// Before a request goes out: throws once the limit is reached.
    static func checkLimit(_ provider: AIChat.Provider) throws {
        guard isOver(provider) else { return }
        throw AIChatError(.limitReached)
    }

    /// Dollars as the person's language writes them.
    static func format(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// A limit or price as typed: a number with a period or comma, a dollar sign allowed; nil when it isn't one.
    nonisolated static func parse(_ text: String) -> Double? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// A limit or price as it's written back into its field.
    nonisolated static func field(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }
}

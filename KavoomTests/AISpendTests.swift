import Foundation
import Testing
@testable import Kavoom

/// Settings › AI Features › AI Connection › Monthly spending limit: what a reply costs, the month's count, and the stop
/// at the limit.
@MainActor
struct AISpendTests {
    init() {
        AIChat.defaults = UserDefaults(suiteName: "AISpendTests-\(UUID().uuidString)")!
        AIChat.keys = AIChatMemoryKeys()
    }

    private func date(_ year: Int, _ month: Int, _ day: Int = 15) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func anthropicRepliesAreCostedByTheirModelsPrices() {
        // Opus 5.5: $4 in, $20 out, $5 to write the cache, $0.20 to read it.
        let usage = AIUsage(input: 1_000_000, output: 100_000, cacheWrite: 200_000, cacheRead: 5_000_000)
        #expect(abs(AISpend.anthropicCost(of: usage, model: "claude-opus-5-5") - (4 + 2 + 1 + 1)) < 1e-9)
        // A longer id wins over the shorter one it begins with: Sonnet 5.5 is not Sonnet 5, Opus 5.5 is not Opus 5.
        let output = AIUsage(output: 1_000_000)
        #expect(AISpend.anthropicCost(of: output, model: "claude-sonnet-5-5") == 10)
        #expect(AISpend.anthropicCost(of: output, model: "claude-opus-5") == 25)
        #expect(AISpend.anthropicCost(of: output, model: "claude-opus-5-5") == 20)
        #expect(AISpend.anthropicCost(of: output, model: "claude-fable-5-2") == 40)
        #expect(AISpend.anthropicCost(of: output, model: "claude-opus-4-1-20250805") == 75)
        // A dated id still finds its price.
        #expect(AISpend.anthropicCost(of: output, model: "claude-haiku-4-5-20251001") == 5)
    }

    @Test func aModelOutOfTheTableIsPricedAsTheDearest() {
        let output = AIUsage(output: 1_000_000)
        #expect(AISpend.anthropicCost(of: output, model: "claude-something-new") == 50)
    }

    @Test func haikuFiveFivePaysMoreForALongPrompt() {
        let short = AIUsage(input: 100_000, output: 1_000_000)
        #expect(abs(AISpend.anthropicCost(of: short, model: "claude-haiku-5-5") - (0.01 + 0.5)) < 1e-9)
        // Over 100,000 tokens of prompt, cached ones counted: the higher prices, for the whole request.
        let long = AIUsage(input: 50_000, output: 1_000_000, cacheRead: 60_000)
        #expect(abs(AISpend.anthropicCost(of: long, model: "claude-haiku-5-5") - (0.025 + 0.003 + 2.5)) < 1e-9)
    }

    @Test func webSearchesAreChargedOnTopOfTheTokens() {
        let usage = AIUsage(webSearches: 3)
        #expect(abs(AISpend.anthropicCost(of: usage, model: "claude-opus-5-5") - 0.03) < 1e-9)
    }

    @Test func aMonthIsCountedAndTheNextStartsFromNothing() {
        AISpend.record(AIUsage(output: 1_000_000), provider: .anthropic, model: "claude-opus-5-5", now: date(2026, 12))
        AISpend.record(AIUsage(output: 500_000), provider: .anthropic, model: "claude-opus-5-5", now: date(2026, 12, 20))
        #expect(AISpend.spent(for: .anthropic, now: date(2026, 12, 28)) == 30)
        #expect(AISpend.spent(for: .anthropic, now: date(2027, 1, 1)) == 0)
        // The first reply of the new month replaces the old count rather than adding to it.
        AISpend.record(AIUsage(output: 100_000), provider: .anthropic, model: "claude-opus-5-5", now: date(2027, 1, 2))
        #expect(AISpend.spent(for: .anthropic, now: date(2027, 1, 3)) == 2)
        // Each service has its own count.
        #expect(AISpend.spent(for: .openAICompatible, now: date(2027, 1, 3)) == 0)
    }

    @Test func theLimitStopsRequestsOnceReachedAndOnlyOnItsOwnKey() throws {
        #expect(AISpend.limit(for: .anthropic) == nil)
        try AISpend.checkLimit(.anthropic)
        AISpend.setLimit(10, for: .anthropic)
        AISpend.record(AIUsage(output: 400_000), provider: .anthropic, model: "claude-opus-5-5")
        #expect(!AISpend.isOver(.anthropic))
        try AISpend.checkLimit(.anthropic)
        AISpend.record(AIUsage(output: 100_000), provider: .anthropic, model: "claude-opus-5-5")
        #expect(AISpend.isOver(.anthropic))
        #expect(throws: AIChatError(.limitReached)) { try AISpend.checkLimit(.anthropic) }
        try AISpend.checkLimit(.openAICompatible)
        // Raised, it sends again; cleared, it's no limit; counted again from nothing, it's under.
        AISpend.setLimit(100, for: .anthropic)
        try AISpend.checkLimit(.anthropic)
        AISpend.setLimit(5, for: .anthropic)
        #expect(AISpend.isOver(.anthropic))
        AISpend.resetSpent(for: .anthropic)
        #expect(!AISpend.isOver(.anthropic))
        AISpend.setLimit(0, for: .anthropic)
        #expect(AISpend.limit(for: .anthropic) == nil)
    }

    @Test func anOpenAICompatibleServiceCountsByThePricesGiven() {
        #expect(!AISpend.counts(.openAICompatible))
        #expect(AISpend.counts(.anthropic))
        // No price: a server on this Mac, nothing is charged.
        AISpend.record(AIUsage(input: 1_000_000, output: 1_000_000), provider: .openAICompatible, model: "llama3")
        #expect(AISpend.spent(for: .openAICompatible) == 0)
        AISpend.setCustomPrice(input: 0.5, output: 1.5)
        #expect(AISpend.counts(.openAICompatible))
        AISpend.record(AIUsage(input: 2_000_000, output: 1_000_000), provider: .openAICompatible, model: "gpt-x")
        #expect(abs(AISpend.spent(for: .openAICompatible) - 2.5) < 1e-9)
        AISpend.setCustomPrice(input: nil, output: nil)
        #expect(AISpend.customPrice == nil)
    }

    @Test func limitsAndPricesAreReadAsTyped() {
        #expect(AISpend.parse("5") == 5)
        #expect(AISpend.parse(" $12,50 ") == 12.5)
        #expect(AISpend.parse("0.25") == 0.25)
        #expect(AISpend.parse("") == nil)
        #expect(AISpend.parse("abc") == nil)
        #expect(AISpend.parse("-3") == nil)
        #expect(AISpend.field(5) == "5")
        #expect(AISpend.field(0.25) == "0.25")
    }

    @Test func theAIIsConnectedWithTheChatOffAndTranslationUsesIt() {
        #expect(!AIChat.isOn)
        #expect(!AIChat.isConnected)
        AIChat.setKey("k", for: .anthropic)
        #expect(AIChat.isConnected)
        // The chat itself waits for its switch; translation doesn't.
        #expect(!AIChat.isReady)
        #expect(PageTranslator.engine(chosen: .ai, aiReady: AIChat.isConnected(model: AIChat.translationModel)) == .ai)
        AIChat.isOn = true
        #expect(AIChat.isReady)
        AIChat.setKey("", for: .anthropic)
        #expect(!AIChat.isConnected)
        #expect(PageTranslator.engine(chosen: .ai, aiReady: AIChat.isConnected(model: AIChat.translationModel)) == .apple)
    }

    @Test func theServerIsAskedForItsUsageOnlyOnceThereIsAPriceToCountBy() throws {
        func body(_ countsUsage: Bool) throws -> [String: Any] {
            let request = AIChatRequest(system: "s", messages: [AIMessage(role: .user, text: "hi")])
            let made = try OpenAICompatibleClient(server: "https://x.ai/v1", key: nil, model: "m", countsUsage: countsUsage).chatRequest(request)
            let data = try #require(made.httpBody)
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        #expect(try body(false)["stream_options"] == nil)
        #expect((try body(true)["stream_options"] as? [String: Any])?["include_usage"] as? Bool == true)
        AIChat.provider = .openAICompatible
        #expect(!AIChat.connection(model: "m").countsUsage)
        AISpend.setCustomPrice(input: 1, output: 2)
        #expect(AIChat.connection(model: "m").countsUsage)
    }
}

/// What each provider's stream says a reply used.
struct AIUsageStreamTests {
    private func feed(_ decoder: any AIStreamDecoder, _ lines: [String]) throws {
        for line in lines { _ = try decoder.feed(line) }
    }

    @Test func anthropicUsageGrowsFromTheStartToTheEnd() throws {
        let decoder = AnthropicDecoder()
        try feed(decoder, [
            #"data: {"type":"message_start","message":{"id":"m","content":[],"usage":{"input_tokens":120,"cache_creation_input_tokens":3000,"cache_read_input_tokens":40000,"output_tokens":1}}}"#,
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":850,"server_tool_use":{"web_search_requests":2}}}"#,
        ])
        #expect(decoder.usage == AIUsage(input: 120, output: 850, cacheWrite: 3000, cacheRead: 40000, webSearches: 2))
    }

    @Test func aStreamCutOffAfterItsStartStillSaysWhatWasUsed() throws {
        let decoder = AnthropicDecoder()
        try feed(decoder, [#"data: {"type":"message_start","message":{"usage":{"input_tokens":500,"output_tokens":1}}}"#])
        #expect(decoder.usage.input == 500)
        #expect(throws: AIChatError(.cutOff)) { try decoder.finish() }
    }

    @Test func openAIUsageComesInAChunkOfItsOwn() throws {
        let decoder = OpenAIDecoder()
        try feed(decoder, [
            #"data: {"choices":[{"delta":{"content":"Hi"}}]}"#,
            #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#,
            #"data: {"choices":[],"usage":{"prompt_tokens":321,"completion_tokens":45,"total_tokens":366}}"#,
            "data: [DONE]",
        ])
        #expect(decoder.usage == AIUsage(input: 321, output: 45))
    }

    @Test func aServerThatReportsNothingCountsNothing() throws {
        let decoder = OpenAIDecoder()
        try feed(decoder, [#"data: {"choices":[{"delta":{"content":"Hi"},"finish_reason":"stop"}]}"#, "data: [DONE]"])
        #expect(decoder.usage.isEmpty)
    }
}

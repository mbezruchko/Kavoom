import Foundation

/// One turn of a conversation, as it's sent.
nonisolated struct AIMessage: Sendable, Equatable {
    enum Role: String, Sendable {
        case user, assistant
        /// OpenAI's: what a tool answered.
        case tool
    }
    var role: Role
    var text: String
    /// Pictures that go with a question, as JPEG.
    var images: [Data] = []
    /// The turn in its provider's own form, sent back as it came: an Anthropic reply's content blocks (its thinking
    /// with the signature, the text, the tools it used, a fallback's mark) or a tool's answers; an OpenAI reply that
    /// asked for tools, or a tool's answer, whole. JSON.
    var replay: Data? = nil
}

/// What the model may do beyond answering: tools Kavoom runs, and the provider's own.
nonisolated struct AITools: Sendable, Equatable {
    /// Look for pictures (`AIPictureSearch`), shown above the reply.
    var findPictures = false
    /// Anthropic's web search and web fetch, run on Anthropic's side.
    var webSearch = false
    static let none = AITools()
    var isEmpty: Bool { !findPictures && !webSearch }
}

nonisolated struct AIChatRequest: Sendable {
    /// What the model is told it is and how to treat the page: the same on every request, so it's cached.
    var system: String
    var messages: [AIMessage]
    var tools: AITools = .none
}

/// A tool the model asked Kavoom to run: its name, and its input as JSON.
nonisolated struct AIToolCall: Sendable, Equatable {
    let id: String
    let name: String
    let input: Data
}

/// What the model is busy with between words, for the chat to say.
nonisolated enum AIActivity: Sendable, Equatable {
    case searchingWeb(String?)
    case readingPage(String?)
    case findingPictures(String?)
}

/// What a reply's stream brings.
nonisolated enum AIChatEvent: Sendable, Equatable {
    case text(String)
    /// The reply in its provider's own form, to send back with the history (`AIMessage.replay`).
    case replay(Data)
    case activity(AIActivity)
    /// Tools the model asked for, to run before it goes on.
    case toolCalls([AIToolCall])
    case finished(AIStopReason)
}

nonisolated enum AIStopReason: Sendable, Equatable {
    case done
    /// The reply reached its length limit.
    case maxTokens
    /// The model declined to answer.
    case refusal
    /// It asked for tools (`toolCalls`): their answers go back, and it goes on.
    case toolUse
    /// Anthropic's own tools ran long: asked again, it goes on where it stopped.
    case pauseTurn
}

/// Why a request failed, in words for the chat.
nonisolated struct AIChatError: Error, LocalizedError, Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case noKey, badKey, rateLimited, busy, notFound, badRequest, network, badResponse, cutOff, noServer, limitReached
    }
    let kind: Kind
    /// What the service said, when it said something.
    var detail: String?

    init(_ kind: Kind, detail: String? = nil) {
        self.kind = kind
        let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.detail = trimmed?.isEmpty == false ? String(trimmed!.prefix(300)) : nil
    }

    var errorDescription: String? { message }

    var message: String {
        let base = switch kind {
        case .noKey: String(localized: "Add an API key in Settings › AI Features.", comment: "In the chat beside the page: no API key was given for the AI service.")
        case .badKey: String(localized: "The API key wasn’t accepted. Check it in Settings › AI Features.", comment: "In the chat beside the page: the AI service refused the key.")
        case .rateLimited: String(localized: "Too many requests for now. Try again in a moment.", comment: "In the chat beside the page: the AI service's rate limit was reached.")
        case .busy: String(localized: "The service is busy. Try again in a moment.", comment: "In the chat beside the page: the AI service is overloaded or had an error of its own.")
        case .notFound: String(localized: "The server doesn’t know that model or address. Check Settings › AI Features.", comment: "In the chat beside the page: the AI service answered “not found”.")
        case .badRequest: String(localized: "The service refused the request.", comment: "In the chat beside the page: the AI service turned the request down; what it said may follow.")
        case .network: String(localized: "Couldn’t reach the server.", comment: "In the chat beside the page: no connection to the AI service.")
        case .badResponse: String(localized: "The server’s answer couldn’t be read.", comment: "In the chat beside the page: the AI service's answer wasn't in the expected form.")
        case .cutOff: String(localized: "The answer stopped partway. Try again.", comment: "In the chat beside the page: the connection ended before the answer was finished.")
        case .noServer: String(localized: "Enter the server’s address in Settings › AI Features.", comment: "In the chat beside the page: the OpenAI-compatible server's address is missing or not an address.")
        case .limitReached: String(localized: "This month’s spending limit is reached. Raise it in Settings › AI Features.", comment: "In the chat beside the page, or on a translation: the monthly spending limit set for the AI's API key is used up, so nothing is sent.")
        }
        guard let detail, kind != .noKey, kind != .noServer, kind != .limitReached else { return base }
        return Words.sentences(base, String(localized: "It said: “\(detail)”", comment: "In the chat beside the page, after an error: what the AI service itself said, quoted. The placeholder is its message, usually in English."))
    }

    /// The error for an HTTP status, with what the body says.
    static func status(_ code: Int, body: Data) -> AIChatError {
        let detail = message(in: body)
        switch code {
        case 401, 403: return AIChatError(.badKey, detail: detail)
        case 404: return AIChatError(.notFound, detail: detail)
        case 429: return AIChatError(.rateLimited)
        case 500..<600: return AIChatError(.busy)
        default: return AIChatError(.badRequest, detail: detail ?? "HTTP \(code)")
        }
    }

    /// The message in an error body: `{"error": {"message": …}}` (Anthropic, OpenAI) or `{"error": "…"}` (Ollama).
    static func message(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            let text = String(decoding: body.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty || text.hasPrefix("<") ? nil : text
        }
        if let error = object["error"] as? [String: Any] { return error["message"] as? String }
        if let error = object["error"] as? String { return error }
        return object["message"] as? String
    }

    /// The error an Anthropic stream's `error` event carries.
    static func anthropicStream(_ error: [String: Any]?) -> AIChatError {
        let message = error?["message"] as? String
        switch error?["type"] as? String {
        case "overloaded_error", "api_error": return AIChatError(.busy)
        case "rate_limit_error": return AIChatError(.rateLimited)
        case "authentication_error", "permission_error": return AIChatError(.badKey, detail: message)
        case "not_found_error": return AIChatError(.notFound, detail: message)
        default: return AIChatError(.badRequest, detail: message)
        }
    }
}

/// A provider's side of a chat: how to ask, and how to read the answer.
nonisolated protocol AIProviderClient: Sendable {
    var provider: AIChat.Provider { get }
    var model: String { get }
    func chatRequest(_ request: AIChatRequest) throws -> URLRequest
    /// Tools' answers as the turns that carry them back.
    func toolResults(_ results: [AIToolResult]) -> [AIMessage]
    func modelsRequest() throws -> URLRequest
    /// The model ids in the answer to `modelsRequest`, in the order to offer them.
    func models(from data: Data) -> [String]
    func makeDecoder() -> any AIStreamDecoder
}

/// What a tool Kavoom ran answered.
nonisolated struct AIToolResult: Sendable {
    let call: AIToolCall
    let text: String
    var isError = false
}

/// What Kavoom's own tools look like to the model.
nonisolated enum AIToolSpec {
    static let findPictures = "find_pictures"
    static let findPicturesDescription = "Finds pictures of something on Wikimedia Commons (freely licensed photos and drawings). "
        + "Use it when the person asks what something looks like, or for pictures of it. Write the query in English, as few "
        + "words as name the thing. The pictures found are shown to the person above your reply, so describe or compare "
        + "them rather than repeating them."
    static var findPicturesSchema: [String: Any] { [
        "type": "object",
        "properties": [
            "query": ["type": "string", "description": "What the pictures should show, in English."],
            "count": ["type": "integer", "description": "How many pictures, 1 to 8; 6 if unsure."],
        ],
        "required": ["query"],
        "additionalProperties": false,
    ] }

    /// A call's input as an object (an empty one when it isn't one).
    static func input(_ call: AIToolCall) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: call.input) as? [String: Any]) ?? [:]
    }
}

/// Reads a reply's event stream line by line.
nonisolated protocol AIStreamDecoder: AnyObject {
    /// One line of the stream; the events it brings. Throws the error the stream reports.
    func feed(_ line: String) throws -> [AIChatEvent]
    /// The stream ended: what's left, or the error if the reply never finished.
    func finish() throws -> [AIChatEvent]
    /// What the reply used, as far as the stream has said.
    var usage: AIUsage { get }
}

/// Sends requests and streams the replies, whichever the provider.
nonisolated enum AIClient {
    /// A request's wait between bytes: long, since a model may think a while before it writes.
    static let timeout: TimeInterval = 600

    static func stream(_ client: any AIProviderClient, _ request: AIChatRequest, session: URLSession = .cookieless) -> AsyncThrowingStream<AIChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let decoder = client.makeDecoder()
                let provider = client.provider, model = client.model
                /// What the reply used is counted as spending, finished, failed or stopped partway: the service charged for it.
                func settle() async {
                    let usage = decoder.usage
                    await MainActor.run { AISpend.record(usage, provider: provider, model: model) }
                }
                do {
                    // Past the month's limit nothing goes out.
                    try await MainActor.run { try AISpend.checkLimit(provider) }
                    let (bytes, response) = try await session.bytes(for: try client.chatRequest(request))
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = Data()
                        for try await byte in bytes {
                            body.append(byte)
                            if body.count >= 65_536 { break }
                        }
                        throw AIChatError.status(http.statusCode, body: body)
                    }
                    for try await line in bytes.lines {
                        for event in try decoder.feed(line) { continuation.yield(event) }
                    }
                    for event in try decoder.finish() { continuation.yield(event) }
                    await settle()
                    continuation.finish()
                } catch {
                    await settle()
                    continuation.finish(throwing: wrapped(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The models the server offers.
    static func models(_ client: any AIProviderClient, session: URLSession = .cookieless) async throws -> [String] {
        do {
            let (data, response) = try await session.data(for: try client.modelsRequest())
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw AIChatError.status(http.statusCode, body: data)
            }
            return client.models(from: data)
        } catch {
            throw wrapped(error)
        }
    }

    /// Cancelling stays cancelling; anything from the network becomes a chat error.
    static func wrapped(_ error: Error) -> Error {
        if error is AIChatError || error is CancellationError { return error }
        if let url = error as? URLError {
            return url.code == .cancelled ? CancellationError() : AIChatError(.network, detail: url.localizedDescription)
        }
        return AIChatError(.badResponse)
    }

    /// A stream line's data (`data: …`), nil for an event name, a comment or a blank line.
    static func data(of line: String) -> Substring? {
        guard line.hasPrefix("data:") else { return nil }
        let rest = line.dropFirst(5)
        return rest.first == " " ? rest.dropFirst() : rest
    }

    static func json(_ data: Substring) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any]
    }
}

// MARK: - Anthropic

/// Anthropic's Messages API.
nonisolated struct AnthropicClient: AIProviderClient {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/")!
    static let version = "2026-10-21"
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    /// The models that take `fallbacks: "default"`: a reply one declines is finished by another model, on the
    /// same stream.
    static let fallbackModels: Set<String> = ["claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5"]
    static let maxTokens = 64_000

    let key: SecretString?
    let model: String
    var provider: AIChat.Provider { .anthropic }

    private func authorized(_ url: URL) throws -> URLRequest {
        guard let key, !key.isEmpty else { throw AIChatError(.noKey) }
        var request = URLRequest(url: url, timeoutInterval: AIClient.timeout)
        key.withUnsafeString { request.setValue($0, forHTTPHeaderField: "x-api-key") }
        request.setValue(Self.version, forHTTPHeaderField: "anthropic-version")
        return request
    }

    func chatRequest(_ chat: AIChatRequest) throws -> URLRequest {
        var request = try authorized(Self.endpoint.appending(path: "messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        var body: [String: Any] = [
            "model": model,
            "max_tokens": Self.maxTokens,
            "stream": true,
            "system": chat.system,
            "messages": chat.messages.compactMap(Self.message),
            // Caches the conversation up to its last turn: the page's text is read once, not with every question.
            "cache_control": ["type": "ephemeral"],
        ]
        if Self.fallbackModels.contains(model) {
            request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
            body["fallbacks"] = "default"
        }
        let tools = tools(for: chat.tools)
        if !tools.isEmpty { body["tools"] = tools }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return request
    }

    /// The models that take the web tools with dynamic filtering; the rest take the first web search.
    static let currentWebToolModels: Set<String> = ["claude-fable-5-2", "claude-fable-5-1", "claude-fable-5", "claude-mythos-5-2",
                                                     "claude-mythos-5-1", "claude-mythos-5", "claude-opus-5-5", "claude-opus-5",
                                                     "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6", "claude-sonnet-5-5",
                                                     "claude-sonnet-5", "claude-sonnet-4-6"]

    func tools(for tools: AITools) -> [[String: Any]] {
        var out: [[String: Any]] = []
        if tools.findPictures {
            out.append(["name": AIToolSpec.findPictures, "description": AIToolSpec.findPicturesDescription,
                        "input_schema": AIToolSpec.findPicturesSchema])
        }
        if tools.webSearch {
            if Self.currentWebToolModels.contains(model) {
                out.append(["type": "web_search_20260209", "name": "web_search"])
                out.append(["type": "web_fetch_20260209", "name": "web_fetch"])
            } else {
                out.append(["type": "web_search_20250305", "name": "web_search"])
            }
        }
        return out
    }

    /// A turn as the API takes it: one with its own blocks as they came; a question with its pictures first; nothing
    /// for an empty one.
    static func message(_ message: AIMessage) -> [String: Any]? {
        let role = message.role == .assistant ? "assistant" : "user"
        if let replay = message.replay, let blocks = try? JSONSerialization.jsonObject(with: replay) as? [[String: Any]], !blocks.isEmpty {
            return ["role": role, "content": blocks]
        }
        var content: [[String: Any]] = message.images.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]]
        }
        if !message.text.isEmpty { content.append(["type": "text", "text": message.text]) }
        guard !content.isEmpty else { return nil }
        return ["role": role, "content": content]
    }

    func toolResults(_ results: [AIToolResult]) -> [AIMessage] {
        let blocks: [[String: Any]] = results.map { result in
            var block: [String: Any] = ["type": "tool_result", "tool_use_id": result.call.id, "content": result.text]
            if result.isError { block["is_error"] = true }
            return block
        }
        guard let data = try? JSONSerialization.data(withJSONObject: blocks, options: [.sortedKeys]) else { return [] }
        return [AIMessage(role: .user, text: "", replay: data)]
    }

    func modelsRequest() throws -> URLRequest {
        var components = URLComponents(url: Self.endpoint.appending(path: "models"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "limit", value: "1000")]
        return try authorized(components.url!)
    }

    func models(from data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["data"] as? [[String: Any]] else { return [] }
        // Newest first, as the API lists them.
        return list.compactMap { $0["id"] as? String }
    }

    func makeDecoder() -> any AIStreamDecoder { AnthropicDecoder() }
}

/// Reads a Messages API stream: the text as it comes, then the reply's blocks to send back.
nonisolated final class AnthropicDecoder: AIStreamDecoder {
    private var blocks: [Int: [String: Any]] = [:]
    /// A tool's input as it comes, by block, until the block ends.
    private var inputs: [Int: String] = [:]
    private var stopReason: String?
    private var finished = false
    private(set) var usage = AIUsage()

    /// A usage object, from the stream's start or its end: each count only grows as the stream goes on.
    private func read(_ object: [String: Any]?) {
        guard let object else { return }
        if let value = object["input_tokens"] as? Int { usage.input = max(usage.input, value) }
        if let value = object["output_tokens"] as? Int { usage.output = max(usage.output, value) }
        if let value = object["cache_creation_input_tokens"] as? Int { usage.cacheWrite = max(usage.cacheWrite, value) }
        if let value = object["cache_read_input_tokens"] as? Int { usage.cacheRead = max(usage.cacheRead, value) }
        if let value = (object["server_tool_use"] as? [String: Any])?["web_search_requests"] as? Int { usage.webSearches = max(usage.webSearches, value) }
    }

    func feed(_ line: String) throws -> [AIChatEvent] {
        guard let data = AIClient.data(of: line), let event = AIClient.json(data) else { return [] }
        switch event["type"] as? String {
        case "message_start":
            read((event["message"] as? [String: Any])?["usage"] as? [String: Any])
        case "content_block_start":
            guard let index = event["index"] as? Int, let block = event["content_block"] as? [String: Any] else { return [] }
            blocks[index] = block
            let type = block["type"] as? String
            if type == "tool_use" || type == "server_tool_use" {
                inputs[index] = ""
                return Self.activity(block["name"] as? String, input: [:]).map { [AIChatEvent.activity($0)] } ?? []
            }
            if let text = block["text"] as? String, !text.isEmpty { return [.text(text)] }
        case "content_block_delta":
            guard let index = event["index"] as? Int, let delta = event["delta"] as? [String: Any] else { return [] }
            var block = blocks[index] ?? [:]
            defer { blocks[index] = block }
            switch delta["type"] as? String {
            case "text_delta":
                let text = delta["text"] as? String ?? ""
                block["text"] = (block["text"] as? String ?? "") + text
                return text.isEmpty ? [] : [.text(text)]
            case "thinking_delta":
                block["thinking"] = (block["thinking"] as? String ?? "") + (delta["thinking"] as? String ?? "")
            case "signature_delta":
                block["signature"] = delta["signature"] as? String
            case "input_json_delta":
                inputs[index, default: ""] += delta["partial_json"] as? String ?? ""
            default:
                break
            }
        case "content_block_stop":
            // A tool's input whole: an object at last, and what it's busy with in words.
            guard let index = event["index"] as? Int, let json = inputs.removeValue(forKey: index), var block = blocks[index] else { return [] }
            let input = (try? JSONSerialization.jsonObject(with: Data((json.isEmpty ? "{}" : json).utf8)) as? [String: Any]) ?? [:]
            block["input"] = input
            blocks[index] = block
            return Self.activity(block["name"] as? String, input: input).map { [AIChatEvent.activity($0)] } ?? []
        case "message_delta":
            read(event["usage"] as? [String: Any])
            if let delta = event["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String { stopReason = reason }
        case "message_stop":
            finished = true
            var events: [AIChatEvent] = []
            if stopReason != "refusal", let replay = replay() { events.append(.replay(replay)) }
            if reason == .toolUse {
                let calls = blocks.keys.sorted().compactMap { blocks[$0] }.filter { $0["type"] as? String == "tool_use" }.compactMap { block -> AIToolCall? in
                    guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
                    let input = (try? JSONSerialization.data(withJSONObject: block["input"] ?? [:])) ?? Data("{}".utf8)
                    return AIToolCall(id: id, name: name, input: input)
                }
                events.append(.toolCalls(calls))
            }
            events.append(.finished(reason))
            return events
        case "error":
            throw AIChatError.anthropicStream(event["error"] as? [String: Any])
        default:
            break
        }
        return []
    }

    func finish() throws -> [AIChatEvent] {
        guard finished else { throw AIChatError(.cutOff) }
        return []
    }

    private var reason: AIStopReason {
        switch stopReason {
        case "max_tokens": .maxTokens
        case "refusal": .refusal
        case "tool_use": .toolUse
        case "pause_turn": .pauseTurn
        default: .done
        }
    }

    /// A tool at work, in the chat's words: what it searches for, or reads.
    static func activity(_ name: String?, input: [String: Any]) -> AIActivity? {
        switch name {
        case "web_search": .searchingWeb(input["query"] as? String)
        case "web_fetch": .readingPage((input["url"] as? String).flatMap { URL(string: $0)?.host() })
        case AIToolSpec.findPictures: .findingPictures(input["query"] as? String)
        default: nil
        }
    }

    /// The blocks to send back: as the API gave them, less what can't go back. A thinking block that never got its
    /// signature, and an empty text. After a fallback, the model-internal blocks before its mark (the API asks for
    /// that: they belong to the model that declined).
    func replay() -> Data? {
        var ordered = blocks.keys.sorted().compactMap { blocks[$0] }
        if let lastFallback = ordered.lastIndex(where: { $0["type"] as? String == "fallback" }) {
            let modelInternal: Set<String> = ["thinking", "redacted_thinking", "tool_use", "server_tool_use"]
            ordered = ordered.enumerated().filter { index, block in
                index >= lastFallback || !modelInternal.contains(block["type"] as? String ?? "")
            }.map(\.element)
        }
        ordered = ordered.filter { block in
            switch block["type"] as? String {
            case "thinking": return (block["signature"] as? String)?.isEmpty == false
            case "text": return (block["text"] as? String)?.isEmpty == false
            default: return true
            }
        }
        guard !ordered.isEmpty else { return nil }
        return try? JSONSerialization.data(withJSONObject: ordered, options: [.sortedKeys])
    }
}

// MARK: - OpenAI-compatible

/// OpenAI's Chat Completions, as OpenAI, OpenRouter, Groq, Mistral, Ollama and LM Studio serve it.
nonisolated struct OpenAICompatibleClient: AIProviderClient {
    let server: String
    let key: SecretString?
    let model: String
    /// Asks the stream to end with what the reply used (`stream_options`): only when there's a price to count it by,
    /// since a server that doesn't know the option may turn the request down.
    var countsUsage = false
    var provider: AIChat.Provider { .openAICompatible }

    /// The server's address up to the version, from what was typed: without a trailing slash, and without the
    /// endpoint if the whole of it was pasted.
    static func base(_ server: String) -> String? {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["/chat/completions", "/models"] where text.lowercased().hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return text
    }

    private func request(_ path: String) throws -> URLRequest {
        guard let base = Self.base(server), let url = URL(string: base + path) else { throw AIChatError(.noServer) }
        var request = URLRequest(url: url, timeoutInterval: AIClient.timeout)
        // A server on this Mac (Ollama, LM Studio) takes no key: none is sent.
        if let key, !key.isEmpty { key.withUnsafeString { request.setValue("Bearer \($0)", forHTTPHeaderField: "Authorization") } }
        return request
    }

    func chatRequest(_ chat: AIChatRequest) throws -> URLRequest {
        guard !model.isEmpty else { throw AIChatError(.notFound) }
        var request = try request("/chat/completions")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var messages: [[String: Any]] = [["role": "system", "content": chat.system]]
        messages += chat.messages.compactMap(Self.message)
        var body: [String: Any] = ["model": model, "stream": true, "messages": messages]
        if countsUsage { body["stream_options"] = ["include_usage": true] }
        if chat.tools.findPictures {
            body["tools"] = [["type": "function", "function": ["name": AIToolSpec.findPictures, "description": AIToolSpec.findPicturesDescription,
                                                               "parameters": AIToolSpec.findPicturesSchema]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return request
    }

    /// A turn as Chat Completions takes it: one in its own form as it came (a reply asking for tools, a tool's answer);
    /// a question with its pictures as parts after its words; nothing for an empty one.
    static func message(_ message: AIMessage) -> [String: Any]? {
        if let replay = message.replay, let object = try? JSONSerialization.jsonObject(with: replay) as? [String: Any] { return object }
        guard !message.images.isEmpty, message.role == .user else {
            return message.text.isEmpty ? nil : ["role": message.role.rawValue, "content": message.text]
        }
        var parts: [[String: Any]] = message.text.isEmpty ? [] : [["type": "text", "text": message.text]]
        parts += message.images.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] }
        return ["role": "user", "content": parts]
    }

    func toolResults(_ results: [AIToolResult]) -> [AIMessage] {
        results.compactMap { result in
            let object: [String: Any] = ["role": "tool", "tool_call_id": result.call.id, "content": result.text]
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { AIMessage(role: .tool, text: "", replay: $0) }
        }
    }

    func modelsRequest() throws -> URLRequest { try request("/models") }

    /// Words in the ids of models that don't chat (OpenAI's list has them all).
    private static let notForChat = ["embed", "whisper", "tts", "dall-e", "moderation", "transcribe", "realtime", "audio", "image", "search"]

    func models(from data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["data"] as? [[String: Any]] else { return [] }
        let ids = list.compactMap { $0["id"] as? String }
        let chat = ids.filter { id in !Self.notForChat.contains { id.lowercased().contains($0) } }
        return (chat.isEmpty ? ids : chat).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func makeDecoder() -> any AIStreamDecoder { OpenAIDecoder() }
}

/// Reads a Chat Completions stream: each chunk's text, until `[DONE]`.
nonisolated final class OpenAIDecoder: AIStreamDecoder {
    private var finishReason: String?
    private var finished = false
    private(set) var usage = AIUsage()
    /// The words so far, for a reply that asks for tools to carry back.
    private var text = ""
    /// The tools asked for as they come, by their place: id, name, and input so far.
    private var calls: [Int: (id: String, name: String, arguments: String)] = [:]

    func feed(_ line: String) throws -> [AIChatEvent] {
        guard !finished, let data = AIClient.data(of: line) else { return [] }
        if data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
            finished = true
            return ending()
        }
        guard let chunk = AIClient.json(data) else { return [] }
        if chunk["error"] != nil {
            let body = (try? JSONSerialization.data(withJSONObject: chunk)) ?? Data()
            throw AIChatError(.badRequest, detail: AIChatError.message(in: body))
        }
        // What the reply used comes in a last chunk of its own, with no choices, when the server was asked for it.
        if let used = chunk["usage"] as? [String: Any] {
            usage.input = max(usage.input, used["prompt_tokens"] as? Int ?? 0)
            usage.output = max(usage.output, used["completion_tokens"] as? Int ?? 0)
        }
        guard let choice = (chunk["choices"] as? [[String: Any]])?.first else { return [] }
        if let reason = choice["finish_reason"] as? String { finishReason = reason }
        guard let delta = choice["delta"] as? [String: Any] else { return [] }
        var events: [AIChatEvent] = []
        for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
            let index = call["index"] as? Int ?? 0
            var known = calls[index] ?? ("", "", "")
            if let id = call["id"] as? String, !id.isEmpty { known.id = id }
            let function = call["function"] as? [String: Any]
            if let name = function?["name"] as? String, !name.isEmpty {
                known.name = name
                if let activity = AnthropicDecoder.activity(name, input: [:]) { events.append(.activity(activity)) }
            }
            known.arguments += function?["arguments"] as? String ?? ""
            calls[index] = known
        }
        if let words = delta["content"] as? String, !words.isEmpty {
            text += words
            events.append(.text(words))
        }
        return events
    }

    func finish() throws -> [AIChatEvent] {
        if finished { return [] }
        // Some servers end without `[DONE]` once they've said why they stopped.
        guard finishReason != nil else { throw AIChatError(.cutOff) }
        finished = true
        return ending()
    }

    /// How the reply ends: asking for tools (with the turn that carries the asking back), or done.
    private func ending() -> [AIChatEvent] {
        let asked = calls.keys.sorted().compactMap { calls[$0] }.filter { !$0.name.isEmpty }
        guard !asked.isEmpty else { return [.finished(reason)] }
        let toolCalls = asked.enumerated().map { index, call in
            AIToolCall(id: call.id.isEmpty ? "call_\(index)" : call.id, name: call.name, input: Data((call.arguments.isEmpty ? "{}" : call.arguments).utf8))
        }
        let message: [String: Any] = [
            "role": "assistant",
            "content": text.isEmpty ? NSNull() as Any : text as Any,
            "tool_calls": toolCalls.map { ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": String(decoding: $0.input, as: UTF8.self)]] },
        ]
        var events: [AIChatEvent] = []
        if let data = try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]) { events.append(.replay(data)) }
        let activities = toolCalls.compactMap { AnthropicDecoder.activity($0.name, input: AIToolSpec.input($0)) }.map(AIChatEvent.activity)
        return events + activities + [.toolCalls(toolCalls), .finished(.toolUse)]
    }

    private var reason: AIStopReason {
        switch finishReason {
        case "length": .maxTokens
        case "content_filter": .refusal
        case "tool_calls": .toolUse
        default: .done
        }
    }
}

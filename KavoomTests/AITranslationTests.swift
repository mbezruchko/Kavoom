import Foundation
import Synchronization
import Testing
@testable import Kavoom

/// Translation by the AI service connected for the chat (`AITranslator`): what it's asked, how its answer is read,
/// and the whole of it end to end against a stand-in for the service.
@MainActor
struct AITranslationTests {
    private static let german = Locale.Language(identifier: "de")
    private static let russian = Locale.Language(identifier: "ru")

    // MARK: Asking

    @Test func aSelectionIsAskedForAsPlainText() {
        let request = AITranslator.textRequest("Guten Morgen", from: Self.german, to: Self.russian)
        #expect(request.system.contains("German (de)"))
        #expect(request.system.contains("Russian (ru)"))
        #expect(request.messages == [AIMessage(role: .user, text: "Guten Morgen")])
        #expect(request.tools == .none)
    }

    /// A page's pieces go as one object, in page order: "2" before "10", which a sorted JSON object would turn round.
    @Test func aPagesPiecesGoInPageOrder() throws {
        let request = AITranslator.piecesRequest([10: "Garten", 2: "Haus \"alt\"", 7: "a/b"], from: Self.german, to: Self.russian)
        let text = try #require(request.messages.first?.text)
        let two = try #require(text.range(of: "\"2\""))
        let ten = try #require(text.range(of: "\"10\""))
        #expect(two.lowerBound < ten.lowerBound)
        let object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String])
        #expect(object == ["2": "Haus \"alt\"", "7": "a/b", "10": "Garten"])
    }

    // MARK: Reading the answer

    @Test func theAnswersPiecesAreReadByTheirPlaces() {
        let asked: Set<Int> = [2, 7, 10]
        #expect(AITranslator.pieces(in: #"{"2": "Дом", "10": " Сад "}"#, asked: asked) == [2: "Дом", 10: "Сад"])
        // In a code fence, or after a sentence: the object inside.
        #expect(AITranslator.pieces(in: "```json\n{\"7\": \"а/б\"}\n```", asked: asked) == [7: "а/б"])
        #expect(AITranslator.pieces(in: "Here it is: {\"2\": \"Дом\"}", asked: asked) == [2: "Дом"])
        // Places it wasn't asked about, and empty answers, are left out.
        #expect(AITranslator.pieces(in: #"{"2": "", "3": "Лишнее", "x": "?"}"#, asked: asked) == [:])
        #expect(AITranslator.pieces(in: "Sorry, I can't.", asked: asked) == nil)
    }

    @Test func whatWentWrongIsSaidAsTheChatSaysIt() {
        #expect(AITranslator.message(for: AIChatError(.rateLimited)) == AIChatError(.rateLimited).message)
        #expect(AITranslator.message(for: AITranslator.Declined()) != nil)
        #expect(AITranslator.message(for: URLError(.timedOut)) == nil)
    }

    // MARK: End to end

    private func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TranslationServer.self]
        return URLSession(configuration: configuration)
    }

    /// An OpenAI-compatible service at an address of its own, which answers with `body`.
    private func openAI(_ body: String, status: Int = 200) -> AIConnection {
        let host = "translate-\(UUID().uuidString.prefix(8).lowercased()).example"
        TranslationServer.replies.withLock { $0[host] = (status, body) }
        return AIConnection(provider: .openAICompatible, server: "https://\(host)/v1", key: SecretString("sk-test"), model: "mock-model")
    }

    @Test func aSelectionComesAsItsWritten() async throws {
        let connection = openAI("""
            data: {"choices":[{"delta":{"content":"Доброе "}}]}

            data: {"choices":[{"delta":{"content":"утро"},"finish_reason":"stop"}]}

            data: [DONE]

            """)
        var seen: [String] = []
        let text = try await AITranslator.translate("Guten Morgen", from: Self.german, to: Self.russian, over: connection,
                                                    session: session()) { seen.append($0) }
        #expect(text == "Доброе утро")
        #expect(seen == ["Доброе ", "Доброе утро"])
        // Asked of the chat's model, with the words and nothing else.
        let host = try #require(URL(string: connection.server)?.host())
        let asked = try #require(TranslationServer.asked.withLock { $0[host] })
        let body = try #require(JSONSerialization.jsonObject(with: asked) as? [String: Any])
        #expect(body["model"] as? String == "mock-model")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["system", "user"])
        #expect(messages.last?["content"] as? String == "Guten Morgen")
    }

    @Test func aPagesPiecesComeBackByTheirPlaces() async throws {
        let connection = openAI("""
            data: {"choices":[{"delta":{"content":"{\\"2\\": \\"Дом\\", "}}]}

            data: {"choices":[{"delta":{"content":"\\"10\\": \\"Сад\\"}"},"finish_reason":"stop"}]}

            data: [DONE]

            """)
        let found = try await AITranslator.translate([2: "Haus", 10: "Garten"], from: Self.german, to: Self.russian, over: connection,
                                                     session: session())
        #expect(found == [2: "Дом", 10: "Сад"])
    }

    @Test func anAnswerWithoutThePiecesIsAnError() async {
        let connection = openAI("""
            data: {"choices":[{"delta":{"content":"I can't help with that."},"finish_reason":"stop"}]}

            data: [DONE]

            """)
        await #expect(throws: AIChatError(.badResponse)) {
            _ = try await AITranslator.translate([2: "Haus"], from: Self.german, to: Self.russian, over: connection, session: self.session())
        }
    }

    @Test func aRefusedKeyIsSaid() async {
        let connection = openAI(#"{"error": {"message": "Incorrect API key"}}"#, status: 401)
        do {
            _ = try await AITranslator.translate("Haus", from: Self.german, to: Self.russian, over: connection, session: session())
            Issue.record("It should have failed")
        } catch let error as AIChatError {
            #expect(error.kind == .badKey)
            #expect(error.detail == "Incorrect API key")
        } catch {
            Issue.record("Unexpected \(error)")
        }
    }

    @Test func aDeclinedTranslationIsntTakenForOne() async {
        let connection = openAI("""
            data: {"choices":[{"delta":{"content":"Nope"},"finish_reason":"content_filter"}]}

            data: [DONE]

            """)
        await #expect(throws: AITranslator.Declined.self) {
            _ = try await AITranslator.translate("Haus", from: Self.german, to: Self.russian, over: connection, session: self.session())
        }
    }
}

/// Answers every request to a host with what's set for it, and keeps the body it was sent.
nonisolated final class TranslationServer: URLProtocol, @unchecked Sendable {
    static let replies = Mutex<[String: (status: Int, body: String)]>([:])
    static let asked = Mutex<[String: Data]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host(), let reply = Self.replies.withLock({ $0[host] }),
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": reply.status == 200 ? "text/event-stream" : "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        Self.asked.withLock { $0[host] = Self.body(of: request) }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// A request's body, which reaches a URLProtocol as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

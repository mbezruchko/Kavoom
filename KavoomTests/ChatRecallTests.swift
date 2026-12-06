import Testing
@testable import Kavoom

/// Your own questions called back into the chat's field with ↑ and ↓ (`ChatRecall`).
struct ChatRecallTests {
    let asked = ["first", "second", "third"]

    /// ↑ goes back from the newest, ↓ forward again, and past the newest what you were typing comes back.
    @Test func upAndDownWalkTheQuestions() {
        var recall = ChatRecall()
        #expect(recall.step(-1, past: asked, current: "half typed") == "third")
        #expect(recall.step(-1, past: asked, current: "third") == "second")
        #expect(recall.step(-1, past: asked, current: "second") == "first")
        // Nothing before the first: the key does what it would.
        #expect(recall.step(-1, past: asked, current: "first") == nil)
        #expect(recall.step(1, past: asked, current: "first") == "second")
        #expect(recall.step(1, past: asked, current: "second") == "third")
        #expect(recall.step(1, past: asked, current: "third") == "half typed")
        // Back to your own text: ↓ has nowhere to go.
        #expect(recall.step(1, past: asked, current: "half typed") == nil)
    }

    /// Typed into, a question called back is yours: the next ↑ starts from the newest again.
    @Test func typingStartsAgainFromTheNewest() {
        var recall = ChatRecall()
        _ = recall.step(-1, past: asked, current: "")
        _ = recall.step(-1, past: asked, current: "third")
        recall.reset()
        #expect(recall.step(-1, past: asked, current: "second, edited") == "third")
        #expect(recall.step(1, past: asked, current: "third") == "second, edited")
    }

    @Test func noQuestionsNoRecall() {
        var recall = ChatRecall()
        #expect(recall.step(-1, past: [], current: "x") == nil)
        #expect(ChatRecall.distinct(["a", "a", "b", "a"]) == ["a", "b", "a"])
    }
}

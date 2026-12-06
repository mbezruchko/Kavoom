import Foundation

/// One tab's chat: what was asked and answered, and the reply on its way. In memory only: it goes with its tab, or
/// when Kavoom quits, and is never written anywhere.
@MainActor
final class AIConversation {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        var role: AIMessage.Role
        /// What's shown: the question as typed, or the reply so far.
        var text: String
        /// A question as it was sent, with the page and the selection it carried; sent the same on every later
        /// request so the conversation stays cached.
        var sent: String?
        /// The pages a question carried, shown above it: the page, or in a split or tile group those beside it too,
        /// the one you were in first.
        var pages: [AIPageContext.Page] = []
        /// What was selected on the page when it was asked.
        var quote: String?
        /// The pictures you gave with a question (dropped or pasted), shown with it and sent before the page's.
        var pictures: [AIAttachedPicture] = []
        /// The pictures a question carried, as sent: yours, then the page's, for the model to look at.
        var sentImages: [Data] = []
        /// A reply's own turns as they go back with the history: each step of it as it came (its words, the tools
        /// it asked for) and the tools' answers.
        var turns: [AIMessage] = []
        /// Pictures a tool found, shown above the reply.
        var images: [AIImageRef] = []
        /// What the model is busy with while the reply comes: searching, reading, looking for pictures.
        var activity: AIActivity?
        /// A quiet word under the reply: pictures or tools left out for a model that turned them down.
        var note: String?
        /// How a reply ended: nil while it's coming or if it failed.
        var stop: AIStopReason?
        /// Stopped by you before it was done.
        var stopped = false
        var error: AIChatError?
    }

    enum State: Equatable {
        case idle
        /// Reading the page, or waiting for the reply's first words.
        case waiting
        case streaming
    }

    private(set) var entries: [Entry] = []
    private(set) var state = State.idle
    /// The page goes with the next question, and in a split or tile group the pages beside it (unless they already
    /// went and haven't changed since).
    var attachesPage = true { didSet { if attachesPage != oldValue { changed.send() } } }
    /// Pictures waiting to go with the next question, as you dropped or pasted them.
    private(set) var attached: [AIAttachedPicture] = []
    /// How many more pictures the next question takes.
    var roomForPictures: Int { max(0, AIPictureInput.maxPerQuestion - attached.count) }
    /// The picture addresses the model was given: the pages' pictures sent with questions, and what `find_pictures`
    /// found. A reply shows only these as pictures (`AIReplyText.attributed`).
    var givenPictures: Set<String> {
        Set(entries.flatMap { entry in entry.pages.flatMap { $0.images.map(\.url) } + entry.images.map(\.url) }.map(\.absoluteString))
    }
    /// Entries were added, removed or finished, or the state changed.
    let changed = Signal<Void>()
    /// The reply on its way got more words.
    let streamed = Signal<Void>()

    /// The pages whose text the conversation carries already, by address (`pageKey`): one isn't sent again until its
    /// tab is somewhere else. Those of the last question that carried pages, and of the panes still open beside them.
    private var sentPages: Set<String> = []
    /// What this chat may use, fixed when it starts (`AIChat.tools`): its history is sent as it was, tools and all.
    private var tools: AITools?
    /// The model turned down pictures or tools: this chat asks plainly from then on.
    private var plain = false
    /// The most rounds of tools a reply may go through before it has to answer.
    private static let maxRounds = 6
    /// How many of the page's pictures go with a question for the model to look at.
    static let picturesToSee = 4

    /// The model this chat talks to when one was chosen in its header, for the service it was chosen from; otherwise
    /// the default from Settings.
    private var chosenModel: (provider: AIChat.Provider, id: String)?

    /// The model this chat talks to: its own choice, or the default (also after the service changed in Settings).
    var model: String {
        if let chosenModel, chosenModel.provider == AIChat.provider { return chosenModel.id }
        return AIChat.model
    }

    /// Talks to `model` from now on, this chat alone.
    func choose(model: String) {
        chosenModel = model == AIChat.model ? nil : (AIChat.provider, model)
        changed.send()
    }
    private var task: Task<Void, Never>?

    var isBusy: Bool { state != .idle }

    /// Pictures go with the next question, as many as it has room for.
    func attach(_ pictures: [AIAttachedPicture]) {
        let added = pictures.prefix(roomForPictures)
        guard !added.isEmpty else { return }
        attached += added
        changed.send()
    }

    /// The picture stays out of the next question.
    func detach(_ id: UUID) {
        guard attached.contains(where: { $0.id == id }) else { return }
        attached.removeAll { $0.id == id }
        changed.send()
    }

    /// Asks `question` about the tab's page, with the pictures waiting: either may be all there is. `beside`: the other
    /// pages of the tab's split or tile group, in its order, which go too, after the tab's own.
    func send(_ question: String, tab: Tab?, beside: [Tab] = [], quote: String? = nil) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = attached
        guard !question.isEmpty || !pictures.isEmpty, !isBusy else { return }
        attached = []
        entries.append(Entry(role: .user, text: question, quote: quote, pictures: pictures))
        let index = entries.count - 1
        state = .waiting
        changed.send()
        let panes = ([tab].compactMap { $0 } + beside.filter { $0 !== tab }).map { Pane(tab: $0) }
        let hasFocus = tab != nil
        task = Task { [weak self] in
            guard let self else { return }
            let (pages, open, sentFirst) = await self.read(panes)
            guard !Task.isCancelled, index < self.entries.count else { return }
            if !pages.isEmpty { self.sentPages = self.sentPages.intersection(open).union(pages.map { Self.pageKey($0.url) }) }
            self.entries[index].pages = pages
            self.entries[index].sent = AIPageContext.message(question: question, pages: pages, panes: max(open.count, 1),
                                                             focusedFirst: hasFocus && sentFirst, quote: quote)
            // Yours first, whatever the setting for the page's: you gave them to be looked at.
            self.entries[index].sentImages = pictures.map(\.jpeg)
            // The pages' first pictures, for the model to look at, read here first and sent as plain JPEG.
            if pages.contains(where: { !$0.images.isEmpty }), AIChat.seesPictures, !self.plain, !AIChat.isPlain(self.model) {
                let urls = AIPageContext.picturesToSee(in: pages, count: Self.picturesToSee)
                var pagePictures: [Data] = []
                for url in urls { if let jpeg = await AIImages.jpeg(for: url) { pagePictures.append(jpeg) } }
                guard !Task.isCancelled, index < self.entries.count else { return }
                self.entries[index].sentImages += pagePictures
            }
            await self.reply()
        }
    }

    /// A pane whose page goes with a question, held weakly while the question is on its way: a tab closed meanwhile
    /// isn't kept for it.
    private struct Pane {
        weak var tab: Tab?
    }

    /// What the panes' pages give a question: the pages not in the conversation already, read now (none while the
    /// page is kept out), the address of every pane's page there is to read, and whether the first page read is the
    /// first pane's, the one you're in.
    private func read(_ panes: [Pane]) async -> (pages: [AIPageContext.Page], open: [String], firstIsFirstPane: Bool) {
        let open = panes.compactMap { pane in
            pane.tab.flatMap { tab in AIPageContext.canRead(tab) ? tab.url.map { (tab: tab, key: Self.pageKey($0)) } : nil }
        }
        guard attachesPage else { return ([], open.map(\.key), false) }
        let fresh = open.filter { !sentPages.contains($0.key) }
        let pages = await AIPageContext.capture(fresh.map(\.tab))
        let firstIsFirstPane = fresh.first?.tab === panes.first?.tab && pages.first.map { Self.pageKey($0.url) } == fresh.first?.key
        return (pages, open.map(\.key), firstIsFirstPane)
    }

    /// Stops the reply on its way, keeping what came.
    func stop() {
        guard isBusy else { return }
        task?.cancel()
        task = nil
        if let last = entries.indices.last, entries[last].role == .assistant, entries[last].stop == nil, entries[last].error == nil {
            entries[last].stopped = true
        }
        state = .idle
        changed.send()
    }

    /// Asks again after a reply failed or was declined.
    func retry() {
        guard !isBusy, let last = entries.last, last.role == .assistant, last.error != nil || last.stop == .refusal || last.stopped else { return }
        entries.removeLast()
        state = .waiting
        changed.send()
        task = Task { [weak self] in await self?.reply() }
    }

    /// Starts over: a new chat for the tab.
    func clear() {
        task?.cancel()
        task = nil
        entries = []
        attached = []
        sentPages = []
        tools = nil
        plain = false
        // A new chat starts with the default model.
        chosenModel = nil
        attachesPage = true
        state = .idle
        changed.send()
    }

    /// The question at the end gets its answer, streamed into a reply: in rounds while the model uses tools (it asks,
    /// Kavoom runs them, their answers go back and it goes on), as one reply.
    private func reply() async {
        entries.append(Entry(role: .assistant, text: ""))
        let index = entries.count - 1
        changed.send()
        let model = self.model
        let tools = self.tools ?? AIChat.tools
        self.tools = tools
        var turns: [AIMessage] = []
        do {
            if !AIChat.isReady(model: model) {
                throw AIChatError(AIChat.provider == .anthropic ? .noKey : .noServer)
            }
            var rounds = 0
            while true {
                rounds += 1
                let plainNow = plain || AIChat.isPlain(model)
                let messages = history(before: index, plain: plainNow) + turns
                let request = AIChatRequest(system: AIPageContext.system, messages: messages, tools: plainNow ? .none : tools)
                let client = AIChat.connection(model: model).client
                var stop = AIStopReason.done, replay: Data?, calls: [AIToolCall] = [], words = ""
                do {
                    for try await event in AIClient.stream(client, request) {
                        guard !Task.isCancelled, index < entries.count else { return }
                        switch event {
                        case .text(let text):
                            // A round after tools starts a paragraph of its own.
                            if words.isEmpty, !entries[index].text.isEmpty, !entries[index].text.hasSuffix("\n\n") { entries[index].text += "\n\n" }
                            words += text
                            entries[index].text += text
                            if entries[index].activity != nil { entries[index].activity = nil; changed.send() }
                            if state != .streaming {
                                state = .streaming
                                changed.send()
                            }
                            streamed.send()
                        case .activity(let activity):
                            entries[index].activity = activity
                            changed.send()
                        case .replay(let data):
                            replay = data
                        case .toolCalls(let asked):
                            calls = asked
                        case .finished(let reason):
                            stop = reason
                        }
                    }
                } catch let error as AIChatError where !plainNow && turns.isEmpty && words.isEmpty
                            && [.badRequest, .notFound].contains(error.kind) && (!request.tools.isEmpty || messages.contains { !$0.images.isEmpty }) {
                    // Turned down, most likely for the pictures or the tools: once more without them, and said so.
                    plain = true
                    AIChat.markPlain(model)
                    entries[index].note = Self.leftOut
                    continue
                }
                guard !Task.isCancelled, index < entries.count else { return }
                turns.append(AIMessage(role: .assistant, text: words, replay: replay))
                if stop == .toolUse, !calls.isEmpty, rounds < Self.maxRounds {
                    let results = await run(calls, for: index)
                    guard !Task.isCancelled, index < entries.count else { return }
                    turns += client.toolResults(results)
                    continue
                }
                if stop == .pauseTurn, rounds < Self.maxRounds { continue }
                entries[index].stop = stop == .toolUse || stop == .pauseTurn ? .done : stop
                // Your pictures didn't go to a model known not to take them: said so.
                if plainNow, entries[index].note == nil, index > 0, !entries[index - 1].pictures.isEmpty { entries[index].note = Self.leftOut }
                break
            }
            entries[index].turns = turns
            entries[index].activity = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, index < entries.count else { return }
            entries[index].error = error as? AIChatError ?? AIChatError(.badResponse)
            entries[index].activity = nil
        }
        task = nil
        state = .idle
        changed.send()
    }

    /// Runs the tools the model asked for: what each found, for the model, and pictures for the chat.
    private func run(_ calls: [AIToolCall], for index: Int) async -> [AIToolResult] {
        var results: [AIToolResult] = []
        for call in calls {
            guard call.name == AIToolSpec.findPictures else {
                results.append(AIToolResult(call: call, text: "There's no tool called \(call.name).", isError: true))
                continue
            }
            let input = AIToolSpec.input(call)
            let query = (input["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let count = min(max(input["count"] as? Int ?? 6, 1), 8)
            if index < entries.count {
                entries[index].activity = .findingPictures(query)
                changed.send()
            }
            do {
                let found = try await AIPictureSearch.find(query, count: count)
                if index < entries.count, !found.isEmpty {
                    entries[index].images += found
                    changed.send()
                }
                results.append(AIToolResult(call: call, text: AIPictureSearch.describe(found, query: query)))
            } catch {
                results.append(AIToolResult(call: call, text: "The picture search didn't answer. Say so, and offer to describe instead.", isError: true))
            }
        }
        return results
    }

    private static var leftOut: String {
        String(localized: "This model doesn’t take pictures or tools, so they were left out.",
               comment: "Quietly under a reply in the chat beside the page, when the AI service turned down the page's pictures or the tools and the question was asked again without them.")
    }

    /// The turns to send: each question as it was sent, each reply that came back (whole, or as far as it got before
    /// you stopped it). Failed and declined replies stay out.
    var history: [AIMessage] { history(before: entries.count, plain: false) }

    /// The turns before entry `end`; `plain`: without pictures.
    private func history(before end: Int, plain: Bool) -> [AIMessage] {
        entries.prefix(end).flatMap { entry -> [AIMessage] in
            switch entry.role {
            case .user:
                var text = entry.sent ?? entry.text
                // Only pictures, to a model that doesn't take them: it hears that there were some.
                if plain, text.isEmpty, !entry.sentImages.isEmpty { text = "[picture]" }
                return [AIMessage(role: .user, text: text, images: plain ? [] : entry.sentImages)]
            case .assistant, .tool:
                guard entry.error == nil, entry.stop != .refusal, !entry.text.isEmpty || !entry.turns.isEmpty,
                      entry.stop != nil || entry.stopped else { return [] }
                if entry.stopped || entry.turns.isEmpty { return entry.text.isEmpty ? [] : [AIMessage(role: .assistant, text: entry.text)] }
                return entry.turns
            }
        }
    }

    #if DEBUG
    /// For checking a long chat: `pairs` questions, each with a finished reply about `length` characters long, in
    /// Markdown (paragraphs, a list, a table, code).
    func debugFill(pairs: Int, length: Int) {
        let unit = "A paragraph with **bold** words, `code` and a [link](https://example.com), long enough to wrap a few times in the chat. "
        for i in 0..<pairs {
            entries.append(Entry(role: .user, text: "Question \(i + 1): what does this part say?"))
            var reply = "## Part \(i + 1)\n\n"
            while reply.count < length {
                reply += String(repeating: unit, count: 3) + "\n\n- one point\n- another point\n\n| A | B |\n|---|---|\n| x | y |\n\n```\nlet x = \(i)\n```\n\n"
            }
            var entry = Entry(role: .assistant, text: reply)
            entry.stop = .done
            entries.append(entry)
        }
        changed.send()
    }

    /// For checking a reply on its way: words added to the last reply, as the stream does.
    func debugStream(_ text: String) {
        guard let last = entries.indices.last, entries[last].role == .assistant else { return }
        entries[last].text += text
        streamed.send()
    }
    #endif

    /// A page by its address without the part that only scrolls it.
    private static func pageKey(_ url: URL) -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.string ?? url.absoluteString
    }
}

/// Every tab's conversation, and whether its chat is open, while Kavoom runs.
@MainActor
enum AIChatStore {
    private static var conversations: [UUID: AIConversation] = [:]
    /// The tabs whose chat is open: ⌘E opens and closes it for the page you're on, and going back to a tab finds it
    /// as you left it.
    private static var openTabs: Set<UUID> = []

    static func isOpen(_ tab: UUID) -> Bool { openTabs.contains(tab) }

    static func setOpen(_ open: Bool, for tab: UUID) {
        if open { openTabs.insert(tab) } else { openTabs.remove(tab) }
    }

    static func conversation(for tab: UUID) -> AIConversation {
        if let conversation = conversations[tab] { return conversation }
        let conversation = AIConversation()
        conversations[tab] = conversation
        return conversation
    }

    static func existing(for tab: UUID) -> AIConversation? { conversations[tab] }

    /// The tab closed: its chat goes with it.
    static func remove(_ tab: UUID) {
        openTabs.remove(tab)
        conversations.removeValue(forKey: tab)?.stop()
    }

    /// The chat was turned off: every conversation goes.
    static func removeAll() {
        for conversation in conversations.values { conversation.stop() }
        conversations = [:]
        openTabs = []
    }
}

import AppKit
import UniformTypeIdentifiers

/// The chat beside the page (⌘E): docked on the side away from the sidebar, a second pane like an extension's side
/// panel. It shows the chat of the tab you're on (`AIChatStore`), and goes with you from tab to tab. Its header names
/// it and the model; then the conversation; then the field, with the page that goes with the next question: in a
/// split or tile group, every page of it, the one you're in first.
final class AIChatPanelView: NSView, NSTextViewDelegate, TakesPasteboard {
    var onClose: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// A link in a reply: opened in a tab beside this one.
    var onOpenLink: ((URL) -> Void)?
    /// Esc in the field: typing goes back to the page.
    var onReturnToPage: (() -> Void)?
    /// Its header's button: dock it beside the page, or let it float tucked away at the edge.
    var onToggleFloat: (() -> Void)?
    /// The pages on screen with a tab, its split's or tile group's in their order (`TabManager.panes(of:)`): all of
    /// them go with the next question. Only the tab itself when nothing says otherwise.
    var panesOf: ((Tab) -> [Tab])?

    /// Floating over the page (`BrowserRootView.setChatFloats`): a shadow under it, and its button says Dock.
    var floats = false {
        didSet {
            guard floats != oldValue else { return }
            refreshFloatButton()
            refreshShadow()
        }
    }

    static let headerHeight: CGFloat = Space.x10
    /// The header's height: its own, or reaching up beside the bar above the page, the bar's row, so its title sits on
    /// the address's line.
    var topRowHeight: CGFloat = headerHeight { didSet { if topRowHeight != oldValue { needsLayout = true } } }
    /// Room at the header's leading end for the window's traffic lights, while they sit over the chat.
    var leadingRoom: CGFloat = 0 { didSet { if leadingRoom != oldValue { needsLayout = true } } }

    private typealias Space = Tokens.Space
    private let header = NSView()
    private let titleLabel = Label(String(localized: "Chat", comment: "Title of the chat beside the page (⌘E), where you talk with the AI you connected."),
                                   font: Tokens.Font.body(.semibold))
    /// The model the chat talks to, chosen here as in Settings: the service's models, listed once per connection.
    private let modelPicker: DropdownButton = {
        // A capsule in the composer's row (its corners set as it's laid out), its fill that of the buttons beside it.
        let picker = DropdownButton()
        picker.setAccessibilityLabel(String(localized: "Model", comment: "A setting in Settings › AI Features: which of the AI service's models the chat uses."))
        return picker
    }()
    private var modelChoices: [String] = []
    private var modelsTask: Task<Void, Never>?
    private let newChatButton = IconButton(symbol: "square.and.pencil", size: .compact,
                                           toolTip: String(localized: "New Chat", comment: "Tooltip of the button in the chat beside the page that starts its conversation over."))
    private let floatButton = IconButton(symbol: "sidebar.right", size: .compact)
    private let closeButton = IconButton(symbol: "xmark", size: .compact,
                                         toolTip: String(localized: "Close Chat", comment: "Tooltip of the close button on the chat beside the page."))

    private let scroll = OverlayScrollView()
    private let transcript = FlippedView()
    private var rows: [UUID: ChatRow] = [:]
    private var order: [ChatRow] = []
    /// "Reading the page…" while a question waits for its page and its reply to start.
    private let pending = Label("", font: Tokens.Font.body(), color: Tokens.Color.textTertiary)

    /// No messages yet: one quiet line, and a few things to ask.
    private let emptyLine = WrappingLabel(String(localized: "Ask about this page, or about anything else.", comment: "The one line in the chat beside the page before anything was asked."))
    private let suggestions: [(PillButton, String)] = [
        (PillButton(title: String(localized: "Summarize", comment: "A suggestion in the empty chat beside the page: asks for a summary of the page."), style: .quiet),
         String(localized: "Summarize this page.", comment: "What the chat beside the page sends for the Summarize suggestion. The reply comes in this language.")),
        (PillButton(title: String(localized: "Key Points", comment: "A suggestion in the empty chat beside the page: asks for the page's key points."), style: .quiet),
         String(localized: "What are the key points of this page?", comment: "What the chat beside the page sends for the Key Points suggestion. The reply comes in this language.")),
        (PillButton(title: String(localized: "Explain Simply", comment: "A suggestion in the empty chat beside the page: asks to explain the page in simple words."), style: .quiet),
         String(localized: "Explain this page in simple words.", comment: "What the chat beside the page sends for the Explain Simply suggestion. The reply comes in this language.")),
    ]

    /// Not connected yet: what to do, and the way there.
    private let setupLine = WrappingLabel(String(localized: "Connect your AI with its API key in Settings › AI Features, then ask about any page.",
                                                 comment: "In the chat beside the page while no AI is connected."))
    private let setupButton = PillButton(title: String(localized: "Open Settings", comment: "Button in the chat beside the page while no AI is connected: opens Settings › AI Features."))

    // The field and what goes with it.
    private let quoteLabel = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let dropQuoteButton = IconButton(symbol: "xmark", size: .compact,
                                             toolTip: String(localized: "Don’t Send Selection", comment: "Tooltip of the button that takes the quoted selection off the next question in the chat beside the page."))
    private let pageIcon = NSImageView()
    private let pageLabel = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let detachPageButton = IconButton(symbol: "xmark", size: .compact,
                                              toolTip: String(localized: "Don’t Send Page", comment: "Tooltip of the button that keeps the page's text out of the next question in the chat beside the page."))
    private let attachPageButton = PillButton(title: String(localized: "Add Page", comment: "Button in the chat beside the page that sends the page's text with the next question again."),
                                              symbol: "doc.text", style: .quiet)
    /// The composer's back, a card of Liquid Glass (a quiet filled field where there's none); the field lies over all of
    /// it, its text in the upper part, and under the text a row: + and the model, the microphone and send.
    private let composer = ComposerCard()
    private let field = MultilineField(text: "")
    /// Adding to the message: pictures from a file, the page back in or out.
    private let addButton = PillButton(symbol: "plus", style: .plain)
    /// Pictures dropped or pasted, waiting above the field to go with the next question.
    private let pendingPictures = PendingPicturesView()
    /// "Let go here", around the chat while pictures are dragged over it.
    private let dropRing = CALayer()
    /// The drag over the chat now is pictures it takes; other drags (a link, a file) go on to what's under it.
    private var takingDrop = false
    /// Glass like the card it's on (the card's own call: `ComposerCard.usesGlassNow`), the accent's solid fill otherwise.
    private let sendButton = PillButton(symbol: "arrow.up", style: ComposerCard.usesGlassNow ? .glass : .prominent)
    /// Speaking the message instead of typing it, as on the iPhone's keyboard: the Mac's own dictation, typing into
    /// the field as you speak. Again, it stops.
    private let micButton = PillButton(symbol: "mic", style: .plain)
    private var isDictating = false { didSet { if isDictating != oldValue { refreshMic() } } }
    private let stopButton = PillButton(symbol: "stop.fill", style: .plain)

    private weak var tab: Tab?
    /// Whose conversation shows: the tab's id, or the space's with no page open.
    private var owner: UUID?
    private var conversation: AIConversation?
    private var conversationTokens: [SignalToken] = []
    private var settingsToken: SignalToken?
    private var themeToken: SignalToken?
    /// The tab's and the pages' beside it: a title or address changed shows on the line over the field.
    private var paneTokens: [SignalToken] = []
    /// What was selected on the page when the chat was opened, sent as a quote with the next question.
    private var quote: String?
    private var streamRenderPending = false
    /// How often a reply that's coming is drawn again: often enough to read as typing, seldom enough not to be work.
    private static let streamRefresh: TimeInterval = 1.0 / 30

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Tokens.Radius.card
        layer?.cornerCurve = .continuous
        // Nothing in it reaches its rounded corners; unclipped, it can cast a shadow while it floats.
        layer?.masksToBounds = false
        layer?.borderWidth = 1

        header.wantsLayer = true
        [titleLabel, newChatButton, floatButton, closeButton].forEach { header.addSubview($0) }
        floatButton.onClick = { [weak self] _ in self?.onToggleFloat?() }
        refreshFloatButton()
        // This chat's model alone; Settings › AI Features sets the default new chats start with.
        modelPicker.onSelect = { [weak self] index in
            guard let self, self.modelChoices.indices.contains(index) else { return }
            self.conversation?.choose(model: self.modelChoices[index])
        }
        addSubview(header)
        newChatButton.onClick = { [weak self] _ in self?.startOver() }
        closeButton.onClick = { [weak self] _ in self?.onClose?() }

        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.useSlimScroller()
        scroll.documentView = transcript
        // Scrolled, the messages coming near what's shown join the transcript and those gone far leave it.
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        // Scrolled by hand: the transcript stops following a reply down.
        NotificationCenter.default.addObserver(self, selector: #selector(scrolledByHand), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        addSubview(scroll)
        transcript.addSubview(pending)
        pending.isHidden = true

        // The empty chat's line and the setup's sit centered over the buttons under them.
        [emptyLine, setupLine].forEach { $0.alignment = .center }
        transcript.addSubview(emptyLine)
        for (button, prompt) in suggestions {
            button.onClick = { [weak self] _ in self?.send(prompt) }
            transcript.addSubview(button)
        }
        [setupLine, setupButton].forEach { transcript.addSubview($0) }
        setupButton.onClick = { [weak self] _ in self?.onOpenSettings?() }

        [quoteLabel, dropQuoteButton, pageIcon, pageLabel, detachPageButton, attachPageButton, pendingPictures, composer, field,
         addButton, modelPicker, micButton, sendButton, stopButton].forEach { addSubview($0) }
        field.isBare = true
        addButton.setAccessibilityLabel(Self.addTitle)
        addButton.toolTip = Self.addTitle
        addButton.onClick = { [weak self] _ in self?.showAddMenu() }
        pendingPictures.onRemove = { [weak self] id in self?.conversation?.detach(id) }
        // Pictures dropped anywhere on the chat, or dropped or pasted into its field, go with the next question.
        field.takesPasteboard = self
        registerForDraggedTypes(AIPictureInput.draggedTypes)
        dropRing.isHidden = true
        dropRing.borderWidth = 2
        dropRing.cornerCurve = .continuous
        dropRing.zPosition = 50
        layer?.addSublayer(dropRing)
        micButton.onClick = { [weak self] _ in self?.toggleDictation() }
        refreshMic()
        pageIcon.image = Tokens.Symbol.image("doc.text", size: Tokens.Symbol.inline)
        pageIcon.imageScaling = .scaleNone
        pageIcon.contentTintColor = Tokens.Color.textTertiary
        dropQuoteButton.onClick = { [weak self] _ in self?.setQuote(nil) }
        detachPageButton.onClick = { [weak self] _ in self?.conversation?.attachesPage = false }
        attachPageButton.onClick = { [weak self] _ in self?.conversation?.attachesPage = true }
        field.placeholder = String(localized: "Ask about this page", comment: "Placeholder of the field in the chat beside the page.")
        field.setAccessibilityLabel(String(localized: "Message", comment: "What VoiceOver calls the field in the chat beside the page."))
        field.onChange = { [weak self] _ in self?.typedInField() }
        field.onCommand = { [weak self] selector in self?.command(selector) ?? false }
        // Light runs round it a moment as typing comes to it; what's typed is checked and corrected as anywhere else.
        field.glowsOnFocus = true
        field.isProse = true
        // A word put right comes in lit, as the replies do.
        field.lightsCorrections = true
        sendButton.setAccessibilityLabel(String(localized: "Send", comment: "What VoiceOver calls the send button in the chat beside the page."))
        sendButton.toolTip = String(localized: "Send", comment: "What VoiceOver calls the send button in the chat beside the page.")
        sendButton.onClick = { [weak self] _ in self?.sendTyped() }
        stopButton.setAccessibilityLabel(String(localized: "Stop", comment: "The button in the chat beside the page that stops a reply on its way."))
        stopButton.toolTip = String(localized: "Stop", comment: "The button in the chat beside the page that stops a reply on its way.")
        stopButton.onClick = { [weak self] _ in self?.conversation?.stop() }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(titleLabel.stringValue)
        settingsToken = AIChat.changed.observe { [weak self] in self?.settingsChanged() }
        themeToken = Brand.themeChanged.observe { [weak self] in self?.renderAll() }
        refreshColors()
        settingsChanged()
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    // MARK: The tab

    /// Shows the chat of `tab` (nil: none), its own, kept while Kavoom runs.
    /// Shows the chat of `owner`: `tab`'s, or with no page open, the space's own.
    func show(_ tab: Tab?, owner: UUID?) {
        refreshModelPicker(fetch: true)
        guard owner != self.owner || conversation == nil else { panesChanged(); return }
        self.tab = tab
        self.owner = owner
        watchPanes()
        conversation = owner.map { AIChatStore.conversation(for: $0) }
        conversationTokens = conversation.map { conversation in
            [conversation.changed.observe { [weak self] in self?.conversationChanged() },
             conversation.streamed.observe { [weak self] in self?.scheduleStreamRender() }]
        } ?? []
        quote = nil
        isDictating = false
        rows.values.forEach { $0.removeFromSuperview() }
        rows = [:]
        order = []
        conversationChanged()
        scrollToEnd()
    }

    /// The tab's split or tile group changed (a page came or went): the line over the field names what goes now.
    func panesChanged() {
        watchPanes()
        refreshComposer()
    }

    /// The pages on screen with the tab, the tab's own first, then the others in their group's order.
    private var panes: [Tab] {
        guard let tab else { return [] }
        let all = panesOf?(tab) ?? [tab]
        return [tab] + all.filter { $0 !== tab }
    }

    /// Those of them the chat can read: what the next question carries.
    private var readablePanes: [Tab] { panes.filter(AIPageContext.canRead) }

    private func watchPanes() {
        paneTokens = panes.map { $0.changed.observe { [weak self] _ in self?.refreshComposer() } }
    }

    /// Typing goes to the field; what's selected on the page goes with the next question.
    func focus(quoting selection: String?) {
        if let selection { setQuote(selection) }
        field.focus()
    }

    var isTyping: Bool { field.isFocused }

    // MARK: Sending

    private func command(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            sendTyped()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            isDictating = false
            onReturnToPage?()
            return true
        // Your own questions back, as a shell's history: ↑ on the first line the one before, ↓ on the last the one
        // after, and past the newest what you were typing.
        case #selector(NSResponder.moveUp(_:)) where field.caretOnFirstLine:
            return recall(-1)
        case #selector(NSResponder.moveDown(_:)) where field.caretOnLastLine:
            return recall(1)
        default:
            return false
        }
    }

    private var recalled = ChatRecall()

    /// One of your questions in this chat called back into the field, `step` from the one shown; false when there's
    /// none that way, and the key does what it would.
    private func recall(_ step: Int) -> Bool {
        let asked = conversation?.entries.filter { $0.role == .user && !$0.text.isEmpty }.map(\.text) ?? []
        guard let text = recalled.step(step, past: ChatRecall.distinct(asked), current: field.text) else { return false }
        field.recall(text)
        fieldChanged()
        return true
    }

    private func sendTyped() {
        let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || conversation?.attached.isEmpty == false, conversation?.isBusy == false else { return }
        if isDictating { toggleDictation() }
        field.text = ""
        recalled.reset()
        send(text)
    }

    private func send(_ text: String) {
        guard let conversation, AIChat.isReady else { return }
        let quote = self.quote
        setQuote(nil)
        conversation.send(text, tab: tab, beside: readablePanes.filter { $0 !== tab }, quote: quote)
        scrollToEnd()
    }

    // MARK: Dictation

    private static let startDictation = NSSelectorFromString("startDictation:")
    private static let stopDictation = NSSelectorFromString("stopDictation:")

    /// Starts the Mac's dictation in the field, or stops it. Dictation turned off in System Settings, macOS offers to
    /// turn it on.
    private func toggleDictation() {
        if isDictating {
            NSApp.sendAction(Self.stopDictation, to: NSApp, from: self)
            isDictating = false
            return
        }
        field.focus()
        // Once the field has taken the typing, so what's said goes into it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.field.isFocused else { return }
            self.isDictating = NSApp.sendAction(Self.startDictation, to: NSApp, from: self)
        }
    }

    private func refreshMic() {
        let title = isDictating ? String(localized: "Stop Dictation", comment: "Tooltip of the microphone button in the chat beside the page while you dictate.")
            : String(localized: "Dictate", comment: "Tooltip of the microphone button in the chat beside the page: speak the message instead of typing it.")
        micButton.toolTip = title
        micButton.setAccessibilityLabel(title)
        // Listening: the microphone in the space's accent.
        micButton.customInk = isDictating ? Brand.Theme.for(self).accent : nil
    }

    private func startOver() {
        conversation?.clear()
        setQuote(nil)
        field.text = ""
        fieldChanged()
        field.focus()
    }

    private func setQuote(_ text: String?) {
        quote = text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let flat = quote?.replacingOccurrences(of: "\n", with: " ") ?? ""
        quoteLabel.stringValue = flat.isEmpty ? "" : "“" + flat + "”"
        refreshComposer()
    }

    /// Typed into: a question called back is yours now, and ↑ starts again from the newest.
    private func typedInField() {
        recalled.reset()
        fieldChanged()
    }

    private func fieldChanged() {
        sendButton.isEnabled = !field.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || conversation?.attached.isEmpty == false
        needsLayout = true
    }

    // MARK: Adding

    private static let addTitle = String(localized: "Add to Message", comment: "Tooltip and VoiceOver name of the + button on the card where you write in the chat beside the page: opens a menu to add a picture or the page to the message.")

    /// What + offers: a picture from a file, and the page (or the pages of a split) going with the question or not.
    private func showAddMenu() {
        guard let conversation else { return }
        var entries: [MenuPanel.Entry] = [
            .item(MenuPanel.Item(title: String(localized: "Add Picture…", comment: "Item of the + menu in the chat beside the page: opens the open panel to choose pictures that go with the next question."),
                                 symbol: "photo", isEnabled: takesPictures) { [weak self] in self?.choosePictures() }),
        ]
        let panes = readablePanes
        if !panes.isEmpty {
            let attaches = conversation.attachesPage
            let title = switch (attaches, panes.count > 1) {
            case (true, false): String(localized: "Don’t Send Page", comment: "Tooltip of the button that keeps the page's text out of the next question in the chat beside the page.")
            case (true, true): String(localized: "Don’t Send Pages", comment: "Tooltip of the button that keeps the text of the pages of a split or tile group out of the next question in the chat beside the page.")
            case (false, false): String(localized: "Add Page", comment: "Button in the chat beside the page that sends the page's text with the next question again.")
            case (false, true): String(localized: "Add Pages", comment: "Button in the chat beside the page, when the tab is in a split or tile group: sends the text of all its pages with the next question again.")
            }
            entries.append(.item(MenuPanel.Item(title: title, symbol: "doc.text") { [weak conversation] in conversation?.attachesPage = !attaches }))
        }
        // Below it where there's room, else above, from the button's start: it's at the card's leading end.
        _ = MenuPanel.show(entries, from: addButton, placement: .below, minWidth: 200) { [weak self] in self?.addButton.isSelected = false }
        addButton.isSelected = true
    }

    /// The open panel for pictures: as many as the next question has room for, read off the main thread.
    private func choosePictures() {
        guard let conversation, let window, conversation.roomForPictures > 0 else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        let room = conversation.roomForPictures
        panel.beginSheetModal(for: window) { [weak conversation] response in
            guard response == .OK else { return }
            let urls = Array(panel.urls.prefix(room))
            // To the chat it was chosen for, even if another tab's shows by the time they're read.
            Task {
                let pictures = await Task.detached(priority: .userInitiated) { urls.compactMap { AIPictureInput.picture(fromFile: $0) } }.value
                conversation?.attach(pictures)
            }
        }
    }

    // MARK: Pictures

    /// Pictures are taken while the chat can ask, and while the next question has room for more.
    private var takesPictures: Bool { AIChat.isReady && (conversation?.roomForPictures ?? 0) > 0 }

    func takes(_ pasteboard: NSPasteboard) -> Bool { takesPictures && AIPictureInput.holdsPictures(pasteboard) }

    func take(_ pasteboard: NSPasteboard) {
        guard let conversation, let reading = AIPictureInput.take(pasteboard, limit: conversation.roomForPictures) else { return }
        // To the chat they were dropped on, even if another tab's shows by the time they're read.
        Task { [weak conversation] in conversation?.attach(await reading.value) }
    }

    func dragHovers(_ hovers: Bool) {
        SidebarContainer.showDropRing(dropRing, hovers, around: bounds.insetBy(dx: 4, dy: 4), in: self)
    }

    /// What takes the drops under the chat (links and files open as tabs there), for a drag that isn't pictures.
    private var dropsBelow: NSDraggingDestination? {
        sequence(first: superview, next: { $0?.superview }).first { !($0?.registeredDraggedTypes.isEmpty ?? true) } ?? nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        takingDrop = takes(sender.draggingPasteboard)
        guard takingDrop else { return dropsBelow?.draggingEntered?(sender) ?? [] }
        dragHovers(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        takingDrop ? .copy : dropsBelow?.draggingUpdated?(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        guard takingDrop else { dropsBelow?.draggingExited?(sender); return }
        takingDrop = false
        dragHovers(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        takingDrop || dropsBelow?.prepareForDragOperation?(sender) ?? true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard takingDrop else { return dropsBelow?.performDragOperation?(sender) ?? false }
        takingDrop = false
        dragHovers(false)
        take(sender.draggingPasteboard)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if !takingDrop { dropsBelow?.concludeDragOperation?(sender) }
    }

    // MARK: State

    private func settingsChanged() {
        refreshModelPicker()
        conversationChanged()
    }

    /// The model menu: the service's models with this chat's checked (first, if the service doesn't list it).
    /// Asked for once per connection, the first time the chat shows without them (`fetch`), never by a chat that's
    /// out of sight.
    private func refreshModelPicker(fetch: Bool = false) {
        modelPicker.isHidden = !AIChat.isReady
        guard AIChat.isReady else { return }
        let model = conversation?.model ?? AIChat.model
        var choices = AIChat.knownModels
        if !model.isEmpty, !choices.contains(model) { choices.insert(model, at: 0) }
        modelChoices = choices
        modelPicker.options = choices.map { DropdownButton.Option(title: $0) }
        modelPicker.selectedIndex = choices.firstIndex(of: model) ?? 0
        needsLayout = true
        guard AIChat.knownModels.isEmpty, modelsTask == nil, window != nil, fetch || !isHidden else { return }
        modelsTask = Task { [weak self] in
            _ = try? await AIChat.listModels()
            guard let self else { return }
            self.modelsTask = nil
            if !AIChat.knownModels.isEmpty { self.refreshModelPicker() }
        }
    }

    private func conversationChanged() {
        refreshModelPicker()
        let ready = AIChat.isReady
        let entries = ready ? conversation?.entries ?? [] : []
        let accent = Brand.Theme.for(self).accent
        let given = conversation?.givenPictures ?? []
        var kept: [ChatRow] = []
        for entry in entries {
            let row = rows[entry.id] ?? {
                let row = entry.role == .user ? ChatRow.question(delegate: self) : ChatRow.reply(delegate: self)
                row.onRetry = { [weak self] in self?.conversation?.retry() }
                // In the transcript only while near what's shown (`attachRowsNearView`).
                rows[entry.id] = row
                return row
            }()
            row.update(entry, accent: accent, given: given)
            kept.append(row)
        }
        let ids = Set(entries.map(\.id))
        for (id, row) in rows where !ids.contains(id) {
            row.removeFromSuperview()
            rows[id] = nil
        }
        order = kept
        let busy = conversation?.isBusy ?? false
        pending.stringValue = readablePanes.count > 1 && conversation?.attachesPage != false
            ? String(localized: "Reading the pages…", comment: "In the chat beside the page, when the tab is in a split or tile group, while its pages are read before the question goes.")
            : String(localized: "Reading the page…", comment: "In the chat beside the page while the page is read before the question goes.")
        pending.isHidden = !(ready && busy && entries.last?.role == .user)
        emptyLine.isHidden = !ready || !entries.isEmpty
        let canSuggest = AIPageContext.canRead(tab)
        suggestions.forEach { $0.0.isHidden = emptyLine.isHidden || !canSuggest }
        setupLine.isHidden = ready
        setupButton.isHidden = ready
        sendButton.isHidden = busy
        stopButton.isHidden = !busy
        fieldChanged()
        refreshComposer()
        layoutTranscript()
        if busy { scrollToEnd() }
    }

    private func refreshComposer() {
        let ready = AIChat.isReady
        let panes = readablePanes
        let readable = !panes.isEmpty
        let attaches = conversation?.attachesPage ?? true
        [field, sendButton].forEach { $0.isHidden = !ready || ($0 === sendButton && conversation?.isBusy == true) }
        composer.isHidden = !ready
        addButton.isHidden = !ready
        micButton.isHidden = !ready
        if !ready { stopButton.isHidden = true }
        let showsPage = ready && readable && attaches
        pageIcon.isHidden = !showsPage
        pageLabel.isHidden = !showsPage
        detachPageButton.isHidden = !showsPage
        attachPageButton.isHidden = !(ready && readable && !attaches)
        // The page that goes; in a split or tile group, all of its pages, on the one line: one × keeps them all out,
        // and one button brings them all back.
        if panes.count > 1 {
            let titles = Words.list(AIPageContext.shortTitles(of: panes.map { ($0.displayTitle, $0.url) }))
            pageLabel.stringValue = String(localized: "\(panes.count) pages: \(titles)",
                                           comment: "Over the field in the chat beside the page, when the tab is in a split or tile group: how many of its pages go with the next question (always 2 to 4), then their titles.")
            detachPageButton.toolTip = String(localized: "Don’t Send Pages", comment: "Tooltip of the button that keeps the text of the pages of a split or tile group out of the next question in the chat beside the page.")
            attachPageButton.title = String(localized: "Add Pages", comment: "Button in the chat beside the page, when the tab is in a split or tile group: sends the text of all its pages with the next question again.")
        } else {
            pageLabel.stringValue = panes.first?.displayTitle ?? ""
            detachPageButton.toolTip = String(localized: "Don’t Send Page", comment: "Tooltip of the button that keeps the page's text out of the next question in the chat beside the page.")
            attachPageButton.title = String(localized: "Add Page", comment: "Button in the chat beside the page that sends the page's text with the next question again.")
        }
        pageLabel.toolTip = panes.compactMap { $0.url?.absoluteString }.joined(separator: "\n").nilIfEmpty
        let showsQuote = ready && quote != nil
        quoteLabel.isHidden = !showsQuote
        dropQuoteButton.isHidden = !showsQuote
        let pictures = ready ? conversation?.attached ?? [] : []
        pendingPictures.show(pictures)
        pendingPictures.isHidden = pictures.isEmpty
        needsLayout = true
    }

    private func scheduleStreamRender() {
        guard !streamRenderPending else { return }
        streamRenderPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.streamRefresh) { [weak self] in
            guard let self else { return }
            self.streamRenderPending = false
            self.renderStreamTick()
        }
    }

    /// The reply on its way drawn again with what's come.
    private func renderStreamTick() {
        guard let entry = conversation?.entries.last, let row = rows[entry.id] else { return }
        let following = follower != nil || isAtEnd
        row.update(entry, accent: Brand.Theme.for(self).accent, given: conversation?.givenPictures ?? [])
        layoutTranscript()
        if following { glideToEnd() }
    }

    // MARK: Following a reply down

    /// While a reply comes in past the bottom, the transcript glides after it a little behind, rather than jumping a
    /// line or a paragraph at a time as each piece is laid out. Scrolling by hand stops it; with Reduce Motion it jumps.
    private var follower: CADisplayLink?
    private var followedAt: CFTimeInterval = 0
    /// How quickly it closes the gap: most of it in this many seconds.
    private static let followLag: CFTimeInterval = 0.1

    private func glideToEnd() {
        guard !Tokens.Motion.reduceMotion, window != nil else { return scrollToEnd() }
        guard follower == nil else { return }
        let link = displayLink(target: self, selector: #selector(followStep(_:)))
        link.add(to: .main, forMode: .common)
        follower = link
        followedAt = CACurrentMediaTime()
    }

    @objc private func followStep(_ link: CADisplayLink) {
        let now = CACurrentMediaTime(), elapsed = min(0.05, now - followedAt)
        followedAt = now
        let end = max(0, transcript.frame.height - scroll.contentSize.height)
        let at = scroll.contentView.bounds.origin.y
        let gap = end - at
        guard abs(gap) > 0.5 else {
            stopFollowing()
            if gap != 0 { scrollTo(end) }
            return
        }
        // Eased toward the end, the further behind the faster, so it never falls far behind a fast reply.
        scrollTo(at + gap * (1 - exp(-elapsed / (Self.followLag * Tokens.Motion.debugSlowdown))))
    }

    private func scrollTo(_ y: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func stopFollowing() {
        follower?.invalidate()
        follower = nil
    }

    @objc private func scrolledByHand() { stopFollowing() }

    #if DEBUG
    /// The field's ring or light again (`aichat infront`).
    func debugRefreshField() { field.refreshAccent() }

    var debugFieldState: String { field.debugGlowState }
    func debugInsert(_ text: String) { field.debugInsert(text) }
    func debugClear() {
        field.text = ""
        needsLayout = true
    }
    func debugArrow(up: Bool) { field.debugCommand(up ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:))) }
    func debugCheck() { field.debugCheck() }

    /// For checking a long chat: scrolled `fraction` of the way down (0 the top, 1 the end).
    func debugScroll(to fraction: CGFloat) {
        let end = max(0, transcript.frame.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: end * min(max(fraction, 0), 1)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// For checking a long chat: how long a whole layout and one step of a reply coming take, in milliseconds.
    func debugBench() -> String {
        func time(_ work: () -> Void) -> Double {
            let start = CACurrentMediaTime()
            work()
            return (CACurrentMediaTime() - start) * 1000
        }
        let layout = time { layoutTranscript() }
        var ticks: [Double] = []
        for _ in 0..<10 {
            conversation?.debugStream(" More words arrive as the reply streams in, a few at a time.")
            ticks.append(time { renderStreamTick() })
        }
        let rowsShown = order.count
        let chars = conversation?.entries.reduce(0) { $0 + $1.text.count } ?? 0
        return String(format: "rows=%d chars=%d layout=%.1fms tick(avg)=%.1fms tick(max)=%.1fms", rowsShown, chars, layout,
                      ticks.reduce(0, +) / Double(max(ticks.count, 1)), ticks.max() ?? 0)
    }
    #endif

    private func renderAll() {
        refreshColors()
        refreshMic()
        // The space's accent on the field's ring and caret and on send, whichever space the window shows now.
        field.refreshAccent()
        sendButton.stateDidChange(animated: false)
        stopButton.stateDidChange(animated: false)
        // The links in the replies take the accent: drawn again only when it changed, and then only the messages in
        // the transcript now; the rest when they come near (`attachRowsNearView`). Light or dark needs nothing: the
        // text's colors follow on their own.
        let accent = Brand.Theme.for(self).accent
        guard accent != drawnAccent else { return }
        drawnAccent = accent
        for row in order {
            if row.superview != nil { row.redraw(accent: accent) } else { row.accentIsStale = true }
        }
        layoutTranscript()
    }

    /// The accent the replies' links were drawn in.
    private var drawnAccent: NSColor?

    // MARK: Layout

    private var isAtEnd: Bool {
        scroll.documentVisibleRect.maxY >= transcript.frame.height - Space.x8
    }

    private func scrollToEnd() {
        stopFollowing()
        layoutSubtreeIfNeeded()
        let end = max(0, transcript.frame.height - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// The composer's card: its corners, the room round its row of buttons, and the air above and below the text.
    /// As round as the reference's card for its height (about a third of it); the glass draws circular corners whatever
    /// its layer's `cornerCurve` says.
    private static let composerRadius: CGFloat = Tokens.Radius.search
    private static let composerInner = Space.x2
    private static let textAir: CGFloat = 10

    /// The text's height in the card: one line to start, growing with what's typed to `chatFieldMaxLines`, then it
    /// scrolls.
    private var textHeight: CGFloat {
        let line = field.lineHeight
        let least = line + Self.textAir * 2 + 3
        let most = line * Tokens.Metric.chatFieldMaxLines + Self.textAir * 2 + 3
        return min(most, max(least, field.contentHeight))
    }

    override func layout() {
        super.layout()
        let pad = Space.x3, height = topRowHeight
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        let side = IconButton.Size.compact.side
        closeButton.frame = NSRect(x: bounds.width - pad - side + Space.x1, y: (height - side) / 2, width: side, height: side)
        floatButton.frame = NSRect(x: closeButton.frame.minX - side, y: (height - side) / 2, width: side, height: side)
        newChatButton.frame = NSRect(x: floatButton.frame.minX - side, y: (height - side) / 2, width: side, height: side)
        newChatButton.isHidden = (conversation?.entries.isEmpty ?? true)
        let titleHeight = titleLabel.lineHeight
        titleLabel.frame = NSRect(x: max(pad, leadingRoom) - Label.inset, y: (height - titleHeight) / 2, width: titleLabel.textWidth, height: titleHeight)

        // The composer, from the bottom up: a card of glass with the text in its upper part and a row under it, + and the
        // model at its start, the microphone and send at its end, as the card in a chat app has them.
        var y = bounds.height - pad
        if AIChat.isReady {
            // The words a comfortable way in from the card's edge and clear of its top.
            let insets = NSSize(width: Space.x3, height: Self.textAir)
            if field.textInsets != insets { field.textInsets = insets }
            let side = Tokens.Page.controlHeight, inner = Self.composerInner
            let reserve = inner + side + Space.x1
            let cardHeight = textHeight + reserve
            let card = NSRect(x: pad, y: y - cardHeight, width: max(0, bounds.width - pad * 2), height: cardHeight)
            composer.frame = card
            composer.radius = Self.composerRadius
            field.frame = card
            field.cornerRadius = Self.composerRadius
            field.bottomReserve = reserve
            let rowY = card.maxY - inner - side
            sendButton.frame = NSRect(x: card.maxX - inner - side, y: rowY, width: side, height: side)
            micButton.frame = NSRect(x: sendButton.frame.minX - Space.x1 - side, y: rowY, width: side, height: side)
            stopButton.frame = sendButton.frame
            addButton.frame = NSRect(x: card.minX + inner, y: rowY, width: side, height: side)
            // The model after +, a capsule as tall as the buttons, as wide as its name and the room allow.
            let pickerX = addButton.frame.maxX + Space.x2
            let room = micButton.frame.minX - Space.x2 - pickerX
            modelPicker.isHidden = room < 56 || !AIChat.isReady
            modelPicker.frame = NSRect(x: pickerX, y: rowY, width: max(0, min(modelPicker.naturalWidth, room)), height: side)
            modelPicker.layer?.cornerRadius = side / 2
            y = card.minY - Space.x2
            if !pendingPictures.isHidden {
                let side = PendingPicturesView.height
                pendingPictures.frame = NSRect(x: pad, y: y - side, width: max(0, bounds.width - pad * 2), height: side)
                y = pendingPictures.frame.minY - Space.x2
            }
            let rowHeight = IconButton.Size.compact.side
            if !pageLabel.isHidden || !attachPageButton.isHidden {
                if !attachPageButton.isHidden {
                    let width = ceil(attachPageButton.intrinsicContentSize.width)
                    attachPageButton.frame = NSRect(x: pad - Space.x1, y: y - Tokens.Page.controlHeight, width: width, height: Tokens.Page.controlHeight)
                    y = attachPageButton.frame.minY - Space.x1
                } else {
                    detachPageButton.frame = NSRect(x: bounds.width - pad - rowHeight + Space.x1, y: y - rowHeight, width: rowHeight, height: rowHeight)
                    pageIcon.frame = NSRect(x: pad, y: y - rowHeight, width: Tokens.Metric.favicon - 4, height: rowHeight)
                    let labelHeight = ceil(pageLabel.intrinsicContentSize.height)
                    pageLabel.frame = NSRect(x: pageIcon.frame.maxX + Space.x1, y: y - (rowHeight + labelHeight) / 2,
                                             width: max(0, detachPageButton.frame.minX - pageIcon.frame.maxX - Space.x2), height: labelHeight)
                    y -= rowHeight + Space.x1
                }
            }
            if !quoteLabel.isHidden {
                dropQuoteButton.frame = NSRect(x: bounds.width - pad - rowHeight + Space.x1, y: y - rowHeight, width: rowHeight, height: rowHeight)
                let labelHeight = ceil(quoteLabel.intrinsicContentSize.height)
                quoteLabel.frame = NSRect(x: pad, y: y - (rowHeight + labelHeight) / 2, width: max(0, dropQuoteButton.frame.minX - pad - Space.x1), height: labelHeight)
                y -= rowHeight + Space.x1
            }
        }
        scroll.frame = NSRect(x: 0, y: height, width: bounds.width, height: max(0, y - height))
        layoutTranscript()
    }

    private func layoutTranscript() {
        let width = scroll.contentSize.width
        guard width > 0 else { return }
        let pad = Space.x3, inner = max(0, width - pad * 2)
        var y = pad
        if !setupLine.isHidden {
            y = layoutCentered([setupLine, setupButton], width: width, inner: inner)
        } else if !emptyLine.isHidden {
            y = layoutCentered([emptyLine] + suggestions.map(\.0).filter { !$0.isHidden }, width: width, inner: inner)
        } else {
            for row in order {
                let height = row.layout(width: inner)
                row.frame = NSRect(x: pad, y: y, width: inner, height: height)
                y += height + Space.x4
            }
            if !pending.isHidden {
                let height = ceil(pending.intrinsicContentSize.height)
                pending.frame = NSRect(x: pad, y: y, width: inner, height: height)
                y += height + Space.x4
            }
        }
        transcript.frame = NSRect(x: 0, y: 0, width: width, height: max(y, scroll.contentSize.height))
        attachRowsNearView()
    }

    @objc private func scrolled() { attachRowsNearView() }

    /// Only the messages near what's shown (a screen's height above and below it) are in the transcript: in a long
    /// chat the rest hold no views drawn or layers kept, only their text and the height it takes, so scrolling and a
    /// reply coming stay quick however long it gets.
    private func attachRowsNearView() {
        let near = scroll.documentVisibleRect.insetBy(dx: 0, dy: -max(scroll.contentSize.height, Space.x16))
        for row in order {
            let wanted = row.frame.intersects(near)
            if wanted, row.superview !== transcript {
                if row.accentIsStale { row.redraw(accent: drawnAccent ?? Brand.Theme.for(self).accent) }
                transcript.addSubview(row)
            } else if !wanted, row.superview != nil {
                row.removeFromSuperview()
            }
        }
    }

    /// A few lines and buttons, one under the other, centered in the panel's upper part.
    private func layoutCentered(_ views: [NSView], width: CGFloat, inner: CGFloat) -> CGFloat {
        let sizes: [NSSize] = views.map { view in
            if let label = view as? WrappingLabel { return NSSize(width: inner, height: label.height(forWidth: inner)) }
            return NSSize(width: ceil(view.intrinsicContentSize.width), height: Tokens.Page.controlHeight)
        }
        let total = sizes.reduce(0) { $0 + $1.height } + Space.x2 * CGFloat(max(0, views.count - 1))
        var y = max(Space.x6, (scroll.contentSize.height - total) * 0.4)
        for (view, size) in zip(views, sizes) {
            view.frame = NSRect(x: (width - size.width) / 2, y: y, width: size.width, height: size.height)
            y += size.height + Space.x2
        }
        return y
    }

    // MARK: Colors

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        renderAll()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Out of a window, the clock that follows a reply down would never tick again, nor let go.
        if window == nil { stopFollowing() }
        renderAll()
        refreshModelPicker()
    }

    private func refreshFloatButton() {
        let title = floats ? String(localized: "Dock Chat", comment: "Tooltip of the button in the chat's header that docks it beside the page again.")
            : String(localized: "Float Chat", comment: "Tooltip of the button in the chat's header that tucks it away at the window's edge, sliding out over the page when the pointer comes for it, as the hidden sidebar does.")
        floatButton.toolTip = title
        floatButton.setAccessibilityLabel(title)
        floatButton.symbol = floats ? "pin" : "sidebar.right"
    }

    /// Floating, a panel's soft shadow falls under it; docked, none, as a page pane has none.
    private func refreshShadow() {
        guard let layer else { return }
        Tokens.Motion.withoutAnimation {
            layer.shadowColor = cgColor(Tokens.Color.panelShadow)
            layer.shadowOpacity = floats ? 1 : 0
            layer.shadowRadius = Tokens.Shadow.panelRadius
            layer.shadowOffset = Tokens.Shadow.panelOffset(flipped: isFlipped)
        }
    }

    private func refreshColors() {
        refreshShadow()
        layer?.backgroundColor = cgColor(Tokens.Color.cardBackground)
        layer?.borderColor = cgColor(Tokens.Color.panelEdge)
    }

    /// The corner radius, with the corners on the window's edge squared where the window rounds them itself.
    func setShape(radius: CGFloat) {
        Tokens.Motion.withoutAnimation {
            layer?.cornerRadius = radius
            layer?.borderWidth = radius == 0 ? 0 : 1
        }
    }

    // MARK: Links

    /// A picture in a reply: its page (or the picture itself) in a tab beside this one.
    func textView(_ textView: NSTextView, clickedOn cell: any NSTextAttachmentCellProtocol, in cellFrame: NSRect, at charIndex: Int) {
        guard let picture = cell as? AIImageCell, let url = picture.ref.link ?? Optional(picture.ref.url), AIImages.isWeb(url) else { return }
        onOpenLink?(url)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:)), WhatsNew.isWebLink(url) else { return true }
        onOpenLink?(url)
        return true
    }
}

// MARK: - Rows

/// One message in the chat: a question (on a soft fill, with the page and the quote it carried) or a reply (plain
/// text across the panel, with how it ended under it).
private final class ChatRow: NSView {
    enum Kind { case question, reply }
    let kind: Kind
    var onRetry: (() -> Void)?

    private let text = ChatTextView()
    /// A question's pictures, yours, over its words at the trailing side.
    private var pictureTiles: [PictureTile] = []
    private var shownPictures: [AIAttachedPicture] = []
    /// The pictures a tool found, above the reply's words.
    private let gallery = ChatTextView()
    private var shownImages: [AIImageRef] = []
    private let bubble = NSView()
    private let pageLine = Label("", font: Tokens.Font.small(), color: Tokens.Color.textTertiary)
    private let quoteLine = Label("", font: Tokens.Font.small(), color: Tokens.Color.textSecondary)
    private let status = WrappingLabel("", color: Tokens.Color.textTertiary)
    private let retryButton = PillButton(title: String(localized: "Try Again", comment: "Button under a reply that failed or was declined in the chat beside the page."))
    private var shown: AIConversation.Entry?
    /// The height at the width it was last laid out at: a row that hasn't changed isn't measured again.
    private var measured: (width: CGFloat, height: CGFloat)?
    /// A reply's start as drawn (`AIReplyText.split`): its Markdown, and how much of the text it takes. A reply coming
    /// has only what follows it drawn again, and only that part of the text laid out again.
    private var drawnStart: (source: String, length: Int)?
    /// The picture addresses the model was given, the only ones a reply shows as pictures.
    private var given: Set<String> = []

    static func question(delegate: NSTextViewDelegate) -> ChatRow { ChatRow(.question, delegate: delegate) }
    static func reply(delegate: NSTextViewDelegate) -> ChatRow { ChatRow(.reply, delegate: delegate) }

    private init(_ kind: Kind, delegate: NSTextViewDelegate) {
        self.kind = kind
        super.init(frame: .zero)
        text.delegate = delegate
        if kind == .question {
            bubble.wantsLayer = true
            bubble.layer?.cornerRadius = Tokens.Radius.row
            bubble.layer?.cornerCurve = .continuous
            addSubview(bubble)
            [pageLine, quoteLine].forEach { addSubview($0) }
        }
        addSubview(text)
        if kind == .reply {
            gallery.delegate = delegate
            gallery.isHidden = true
            addSubview(gallery)
            // A reply's words light up as they come in.
            text.glowing?.isOn = true
        }
        [status, retryButton].forEach { addSubview($0) }
        retryButton.onClick = { [weak self] _ in self?.onRetry?() }
    }

    required init?(coder: NSCoder) { fatalError() }
    nonisolated override var isFlipped: Bool { true }

    func update(_ entry: AIConversation.Entry, accent: NSColor, given: Set<String>? = nil, force: Bool = false) {
        // A picture the model found since is drawn as one: the reply is drawn again.
        let givenChanged = given.map { $0 != self.given } ?? false
        if let given { self.given = given }
        guard force || givenChanged || entry != shown else { return }
        let textChanged = force || givenChanged || entry.text != shown?.text
        // More of a reply this row was already showing: what's new lights up. A reply drawn the first time (another
        // tab's chat coming back) is just there.
        let arriving = shown?.id == entry.id && entry.text.count > (shown?.text.count ?? 0)
        shown = entry
        measured = nil
        if textChanged, let storage = text.textStorage {
            if kind == .reply {
                draw(entry.text, accent: accent, in: storage, again: force || givenChanged, lights: arriving)
            } else {
                storage.setAttributedString(NSAttributedString(string: entry.text, attributes: [.font: Tokens.Font.body(), .foregroundColor: Tokens.Color.textPrimary]))
            }
        }
        if kind == .question {
            // The page that went along, or the pages of a split or tile group, by their titles.
            let titles = AIPageContext.shortTitles(of: entry.pages.map { ($0.title, $0.url) })
            pageLine.stringValue = titles.isEmpty ? "" : "↳ " + (titles.count == 1 ? titles[0] : Words.list(titles))
            pageLine.toolTip = entry.pages.isEmpty ? nil : entry.pages.map(\.url.absoluteString).joined(separator: "\n")
            pageLine.isHidden = entry.pages.isEmpty
            quoteLine.stringValue = entry.quote.map { "“" + $0.replacingOccurrences(of: "\n", with: " ") + "”" } ?? ""
            quoteLine.isHidden = entry.quote == nil
            if entry.pictures != shownPictures {
                shownPictures = entry.pictures
                pictureTiles.forEach { $0.removeFromSuperview() }
                pictureTiles = entry.pictures.map { PictureTile($0.image) }
                pictureTiles.forEach { addSubview($0) }
            }
            // Only pictures asked about: no bubble of words under them.
            bubble.isHidden = entry.text.isEmpty
            text.isHidden = entry.text.isEmpty
            bubble.layer?.backgroundColor = cgColor(Tokens.Color.fieldFill)
            status.isHidden = true
            retryButton.isHidden = true
            return
        }
        if entry.images != shownImages {
            shownImages = entry.images
            gallery.textStorage?.setAttributedString(AIReplyText.gallery(entry.images))
            gallery.isHidden = entry.images.isEmpty
        }
        let note: String? = if let error = entry.error {
            error.message
        } else if entry.stopped {
            String(localized: "Stopped.", comment: "Under a reply in the chat beside the page that you stopped before it was done.")
        } else if entry.stop == .maxTokens {
            String(localized: "The answer reached its length limit.", comment: "Under a reply in the chat beside the page that was cut at the model's length limit.")
        } else if entry.stop == .refusal {
            String(localized: "The model declined to answer this.", comment: "Under a reply in the chat beside the page that the AI declined to give.")
        } else if entry.stop == nil, let activity = entry.activity {
            Self.words(for: activity)
        } else if entry.stop == nil && entry.text.isEmpty {
            String(localized: "Thinking…", comment: "In the chat beside the page while the AI hasn't started its reply yet.")
        } else {
            entry.note
        }
        status.stringValue = note ?? ""
        status.isHidden = note == nil
        text.isHidden = entry.text.isEmpty
        retryButton.isHidden = !(entry.error != nil || entry.stop == .refusal)
    }

    /// What the model is busy with, in the chat's words.
    static func words(for activity: AIActivity) -> String {
        switch activity {
        case .searchingWeb(let query?) where !query.isEmpty:
            String(localized: "Searching the web for “\(query)”…", comment: "In the chat beside the page while the AI searches the web. The placeholder is what it searches for.")
        case .searchingWeb:
            String(localized: "Searching the web…", comment: "In the chat beside the page while the AI searches the web.")
        case .readingPage(let site?) where !site.isEmpty:
            String(localized: "Reading \(site)…", comment: "In the chat beside the page while the AI reads a web page. The placeholder is the site, like en.wikipedia.org.")
        case .readingPage:
            String(localized: "Reading a page…", comment: "In the chat beside the page while the AI reads a web page.")
        case .findingPictures(let query?) where !query.isEmpty:
            String(localized: "Looking for pictures of “\(query)”…", comment: "In the chat beside the page while the AI looks for pictures. The placeholder is what they should show, usually in English.")
        case .findingPictures:
            String(localized: "Looking for pictures…", comment: "In the chat beside the page while the AI looks for pictures.")
        }
    }

    /// Drawn in an accent that's no longer the space's: drawn again when it comes into the transcript.
    var accentIsStale = false

    /// Drawn again in `accent` (its links take it).
    func redraw(accent: NSColor) {
        accentIsStale = false
        guard let shown else { return }
        update(shown, accent: accent, force: true)
    }

    /// A reply's Markdown into the text: what follows its settled start only, when that start is drawn already. Only
    /// what changed goes in, so what's new can light up as it arrives (`lights`).
    private func draw(_ markdown: String, accent: NSColor, in storage: NSTextStorage, again: Bool, lights: Bool) {
        let (start, rest) = AIReplyText.split(markdown)
        let restDrawn = AIReplyText.attributed(rest, accent: accent, given: given)
        let piece = NSMutableAttributedString()
        if !start.isEmpty, restDrawn.length > 0 { piece.append(NSAttributedString(string: "\n", attributes: [.font: Tokens.Font.body()])) }
        piece.append(restDrawn)
        if !again, let drawn = drawnStart, drawn.source == start, drawn.length <= storage.length {
            replace(from: drawn.length, with: piece, in: storage, lights: lights)
            return
        }
        let whole = NSMutableAttributedString(attributedString: AIReplyText.attributed(start, accent: accent, given: given))
        let startLength = whole.length
        whole.append(piece)
        if again { storage.setAttributedString(whole) } else { replace(from: 0, with: whole, in: storage, lights: lights) }
        drawnStart = (start, startLength)
    }

    /// The text from `location` on becomes `new`. What it shares with what's there stays, its looks brought up to date,
    /// and only the rest is put in, so the characters still lighting up keep their light. What it grew by, at its end,
    /// is what arrived (`lights`): it lights up.
    private func replace(from location: Int, with new: NSAttributedString, in storage: NSTextStorage, lights: Bool) {
        let oldTail = (storage.string as NSString).substring(from: location)
        let newString = new.string as NSString
        let tail = (oldTail as NSString).length
        var same = min(oldTail.commonPrefix(with: new.string, options: .literal).utf16.count, tail, newString.length)
        // Never through the middle of a character (an emoji, a letter and its accent).
        if same > 0, same < newString.length { same = newString.rangeOfComposedCharacterSequence(at: same).location }
        if same > 0 {
            // Only looks that changed (a word turned bold as its closing marks came): set again, the whole tail would be
            // laid out and drawn again on every piece of a reply.
            var changed: [(NSRange, [NSAttributedString.Key: Any])] = []
            new.enumerateAttributes(in: NSRange(location: 0, length: same)) { attributes, range, _ in
                var held = NSRange()
                let now = storage.attributes(at: location + range.location, longestEffectiveRange: &held,
                                             in: NSRange(location: location + range.location, length: range.length))
                if held.length < range.length || !NSDictionary(dictionary: now).isEqual(to: attributes) {
                    changed.append((NSRange(location: location + range.location, length: range.length), attributes))
                }
            }
            if !changed.isEmpty {
                storage.beginEditing()
                changed.forEach { storage.setAttributes($0.1, range: $0.0) }
                storage.endEditing()
            }
        }
        if same < tail || same < newString.length {
            storage.replaceCharacters(in: NSRange(location: location + same, length: tail - same),
                                      with: new.attributedSubstring(from: NSRange(location: same, length: newString.length - same)))
        }
        let grew = min(newString.length - tail, newString.length - same)
        if lights, grew > 0 { text.glowing?.light(NSRange(location: storage.length - grew, length: grew)) }
    }

    /// Lays out at `width`; the height it takes. Unchanged since, at the same width, it's what it was.
    func layout(width: CGFloat) -> CGFloat {
        if let measured, measured.width == width { return measured.height }
        let height = measure(width: width)
        measured = (width, height)
        return height
    }

    private func measure(width: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        if kind == .question {
            let lineHeight = ceil(pageLine.intrinsicContentSize.height)
            for line in [quoteLine, pageLine] where !line.isHidden {
                line.frame = NSRect(x: 0, y: y, width: width, height: lineHeight)
                y += lineHeight + Tokens.Space.x1
            }
            if !pictureTiles.isEmpty {
                y = layoutPictures(at: y, width: width)
                if text.isHidden { return y }
                y += Tokens.Space.x2
            }
            // The question sits at the trailing side, as wide as its words need.
            let pad = Tokens.Space.x3, padY = Tokens.Space.x2
            let most = width * 0.85 - pad * 2
            let needed = min(most, text.naturalWidth)
            let height = text.fit(width: needed)
            let bubbleWidth = needed + pad * 2
            let x = userInterfaceLayoutDirection == .rightToLeft ? 0 : width - bubbleWidth
            bubble.frame = NSRect(x: x, y: y, width: bubbleWidth, height: height + padY * 2)
            text.frame.origin = NSPoint(x: x + pad, y: y + padY)
            return bubble.frame.maxY
        }
        if !gallery.isHidden {
            let height = gallery.fit(width: width)
            gallery.frame.origin = NSPoint(x: 0, y: 0)
            y = height + Tokens.Space.x2
        }
        if !text.isHidden {
            let height = text.fit(width: width)
            text.frame.origin = NSPoint(x: 0, y: y)
            y += height
        }
        if !status.isHidden {
            if y > 0 { y += Tokens.Space.x2 }
            let height = status.height(forWidth: width)
            status.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        if !retryButton.isHidden {
            y += Tokens.Space.x2
            retryButton.frame = NSRect(x: -Tokens.Space.x1, y: y, width: ceil(retryButton.intrinsicContentSize.width), height: Tokens.Page.controlHeight)
            y += Tokens.Page.controlHeight
        }
        return y
    }

    /// A question's pictures at the trailing side from `top`: one as it's shaped, up to `PictureTile.single` across;
    /// more as square tiles, in rows. Where they end.
    private func layoutPictures(at top: CGFloat, width: CGFloat) -> CGFloat {
        let trailing = userInterfaceLayoutDirection != .rightToLeft
        if pictureTiles.count == 1, let tile = pictureTiles.first {
            let size = tile.fittedSize(in: NSSize(width: min(width * 0.85, PictureTile.single), height: PictureTile.single))
            tile.frame = NSRect(x: trailing ? width - size.width : 0, y: top, width: size.width, height: size.height)
            return tile.frame.maxY
        }
        let side = PictureTile.square, gap = Tokens.Space.x1
        let perRow = max(1, Int((width * 0.85 + gap) / (side + gap)))
        var y = top
        for start in stride(from: 0, to: pictureTiles.count, by: perRow) {
            let row = pictureTiles[start..<min(start + perRow, pictureTiles.count)]
            let rowWidth = CGFloat(row.count) * side + CGFloat(row.count - 1) * gap
            var x = trailing ? width - rowWidth : 0
            for tile in row {
                tile.frame = NSRect(x: x, y: y, width: side, height: side)
                x += side + gap
            }
            y += side + gap
        }
        return y - gap
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        bubble.layer?.backgroundColor = cgColor(Tokens.Color.fieldFill)
    }
}

// MARK: - Pictures

/// A picture of yours in the chat: rounded, filling its place, cut to it from the middle.
private final class PictureTile: NSView {
    /// The most a question's one picture takes either way, and a tile's side when it has more.
    static let single: CGFloat = 220
    static let square: CGFloat = 96
    private let image: CGImage

    init(_ image: CGImage, radius: CGFloat = Tokens.Radius.tile) {
        self.image = image
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resizeAspectFill
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        refreshBorder()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Picture", comment: "What VoiceOver calls a picture you gave the chat beside the page, shown with your question."))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Its shape at the screen's size (pixels to points, as a screenshot of a Retina screen), smaller to fit `box`,
    /// never under a fingertip's size.
    func fittedSize(in box: NSSize) -> NSSize {
        let scale = window?.backingScaleFactor ?? 2
        let natural = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, box.width / max(natural.width, 1), box.height / max(natural.height, 1))
        return NSSize(width: max(40, (natural.width * fit).rounded()), height: max(40, (natural.height * fit).rounded()))
    }

    /// A hairline round it, so a white picture keeps its edge on a light chat.
    private func refreshBorder() { layer?.borderColor = cgColor(Tokens.Color.separator) }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBorder()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The pictures waiting to go with the next question, in a row above the field.
private final class PendingPicturesView: NSView {
    static let height: CGFloat = 52
    var onRemove: ((UUID) -> Void)?
    private var tiles: [PendingPictureTile] = []

    nonisolated override var isFlipped: Bool { true }

    func show(_ pictures: [AIAttachedPicture]) {
        guard pictures.map(\.id) != tiles.map(\.id) else { return }
        let kept = Dictionary(uniqueKeysWithValues: tiles.map { ($0.id, $0) })
        let wanted = Set(pictures.map(\.id))
        for tile in tiles where !wanted.contains(tile.id) { tile.removeFromSuperview() }
        tiles = pictures.map { picture in
            kept[picture.id] ?? {
                let tile = PendingPictureTile(picture)
                tile.onRemove = { [weak self] id in self?.onRemove?(id) }
                addSubview(tile)
                return tile
            }()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let side = Self.height, gap = Tokens.Space.x2
        let rtl = userInterfaceLayoutDirection == .rightToLeft
        for (i, tile) in tiles.enumerated() {
            let offset = CGFloat(i) * (side + gap)
            tile.frame = NSRect(x: rtl ? bounds.width - offset - side : offset, y: 0, width: side, height: side)
        }
    }
}

/// One picture waiting: the pointer on it shows, over its corner, the way to leave it out.
private final class PendingPictureTile: InteractiveView {
    let id: UUID
    var onRemove: ((UUID) -> Void)?
    private let picture: PictureTile
    private let remove = PictureRemoveBadge()

    init(_ attached: AIAttachedPicture) {
        id = attached.id
        picture = PictureTile(attached.image, radius: Tokens.Radius.field)
        super.init(frame: .zero)
        addSubview(picture)
        addSubview(remove)
        remove.alphaValue = 0
        remove.onClick = { [weak self] _ in
            guard let self else { return }
            self.onRemove?(self.id)
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        picture.frame = bounds
        let side = PictureRemoveBadge.side
        remove.frame = NSRect(x: bounds.width - side - 3, y: 3, width: side, height: side)
    }

    // Shows at once and goes at once, as every hover does.
    override func stateDidChange(animated: Bool) { remove.alphaValue = isHovered ? 1 : 0 }
}

/// A small round × over a picture's corner, dark under a white mark so it reads on any picture.
private final class PictureRemoveBadge: InteractiveView {
    static let side: CGFloat = 18
    private let mark = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.cornerRadius = Self.side / 2
        mark.image = Tokens.Symbol.image("xmark", size: 8)
        mark.imageScaling = .scaleNone
        mark.contentTintColor = .white
        addSubview(mark)
        let words = String(localized: "Don’t Send Picture", comment: "Tooltip of the × on a picture waiting to go with the next question in the chat beside the page: leaves it out.")
        toolTip = words
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(words)
        stateDidChange(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        mark.frame = bounds
    }

    override func stateDidChange(animated: Bool) {
        layer?.backgroundColor = NSColor.black.withAlphaComponent(isPressed ? 0.85 : isHovered ? 0.72 : 0.55).cgColor
    }
}

/// Selectable, wrapping text that knows its height at a width.
private final class ChatTextView: NSTextView {
    /// Lights a reply's text as it arrives (`GlowingTextLayout`).
    var glowing: GlowingTextLayout? { layoutManager as? GlowingTextLayout }

    init() {
        let storage = NSTextStorage()
        let layout = GlowingTextLayout()
        storage.addLayoutManager(layout)
        storage.delegate = layout
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isRichText = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        // Links keep the color their run gives them, with no underline: the accent says they're links.
        linkTextAttributes = [.cursor: NSCursor.pointingHand]
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Copied without the soft hyphens a table's long words carry for breaking (`AIReplyText.softHyphenate`).
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard super.writeSelection(to: pboard, types: types) else { return false }
        if let text = pboard.string(forType: .string), text.contains("\u{AD}") {
            pboard.setString(text.replacingOccurrences(of: "\u{AD}", with: ""), forType: .string)
        }
        return true
    }

    /// Sized to show all of it at `width`; its height.
    func fit(width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        frame.size = NSSize(width: width, height: height)
        return height
    }

    /// The width its longest line takes, unwrapped.
    var naturalWidth: CGFloat {
        guard let storage = textStorage else { return 0 }
        return ceil(storage.boundingRect(with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading]).width) + 1
    }
}

/// A quiet line of text that wraps, centered or leading.
private final class WrappingLabel: NSTextField {
    init(_ text: String, color: NSColor = Tokens.Color.textSecondary) {
        super.init(frame: .zero)
        stringValue = text
        font = Tokens.Font.body()
        textColor = color
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        cell?.wraps = true
        alignment = .natural
    }

    required init?(coder: NSCoder) { fatalError() }

    func height(forWidth width: CGFloat) -> CGFloat {
        ceil(cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: CGFloat.greatestFiniteMagnitude)).height ?? 0)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Your own questions called back into the chat's field with ↑ and ↓, as a shell's history: ↑ the one before the one
/// shown, ↓ the one after, and past the newest what you were typing before you began.
struct ChatRecall {
    /// Which of the questions is shown; nil while it's your own text.
    private(set) var shown: Int?
    private var draft = ""

    /// The text one step back (`-1`) or forward (`1`) from what's in the field (`current`), among `past` (oldest
    /// first); nil when there's nowhere to go that way.
    mutating func step(_ step: Int, past: [String], current: String) -> String? {
        guard !past.isEmpty else { return nil }
        guard let shown else {
            guard step < 0 else { return nil }
            draft = current
            self.shown = past.count - 1
            return past[past.count - 1]
        }
        let next = shown + step
        guard next >= 0 else { return nil }
        if next >= past.count {
            self.shown = nil
            return draft
        }
        self.shown = next
        return past[next]
    }

    /// Typed into, or sent: the next ↑ starts from the newest again.
    mutating func reset() { shown = nil }

    /// The same question asked twice running is one step back, not two.
    static func distinct(_ asked: [String]) -> [String] {
        asked.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
}

/// The back of the chat's composer: Liquid Glass of the clear kind, untinted: no body of its own, only the glass's edge
/// round the card (macOS 26, unless Reduce Transparency is on); a quiet filled field with a hairline edge where there
/// is none. It only shows.
final class ComposerCard: NSView {
    var radius: CGFloat = 24 { didSet { if radius != oldValue { needsLayout = true } } }
    private var glass: NSView?
    /// Tests have no glass: a plain field to measure.
    private static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Whether the composer and what's on it are glass now: macOS 26, and neither Reduce Transparency nor Increase
    /// Contrast.
    /// The card itself is the address capsule's fill and edge (the user's call, 2026-12-08), not glass; its send button
    /// is still a glass lens.
    static let cardIsGlass = false

    static var usesGlassNow: Bool { !isTestHost && PillButton.glassIsAvailable }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        // Glass whatever the space's own (panels' glass choice, `SpaceInfo.glassPanels`, is for what floats over the page):
        // this is the card the chat is written in, a small one that is always in sight, as the user asked for it.
        if #available(macOS 26.0, *), Self.cardIsGlass, Self.usesGlassNow {
            let view = NSGlassEffectView()
            // The glass's body takes the color of what it lies on (`refreshColors`), so only its own edge and lensing
            // show round the card, as the reference has it.
            view.style = .regular
            addSubview(view)
            glass = view
        } else {
            layer?.borderWidth = Tokens.Metric.hairline
        }
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Whether glass is what it's made of.
    var usesGlass: Bool { glass != nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let corner = min(radius, bounds.height / 2)
        layer?.cornerRadius = corner
        glass?.frame = bounds
        if #available(macOS 26.0, *) { (glass as? NSGlassEffectView)?.cornerRadius = corner }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        if #available(macOS 26.0, *), let glass = glass as? NSGlassEffectView {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                glass.tintColor = Tokens.Color.cardBackground.usingColorSpace(.sRGB) ?? Tokens.Color.cardBackground
            }
            return
        }
        guard glass == nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Tokens.Color.chromeFill.cgColor
            layer?.borderColor = Tokens.Color.chromeEdge.cgColor
        }
    }
}

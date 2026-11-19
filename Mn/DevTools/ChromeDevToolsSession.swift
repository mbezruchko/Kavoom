import AppKit
import os
import UniformTypeIdentifiers
import WebKit

/// One page's Chrome DevTools, for as long as it's open, wherever it's shown. The frontend runs in its web view from
/// `mn-devtools://`, with Mn's host and the translator in front of it (mn-devtools-host.js, translator.js); the page's
/// hidden inspector connection (`InspectorBackendChannel`) runs beside it. The session lives as long as the page has
/// DevTools open, not as long as whatever shows it: `view` goes to a window of its own or docked in the browser window
/// (`ChromeDevTools.Mode`), and while neither shows it (another tab in front), to `ChromeDevToolsParking`, where it
/// keeps running. Moving it reloads nothing and keeps the connection.
@MainActor
final class ChromeDevToolsSession: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private(set) weak var page: WKWebView?
    let pageID: ObjectIdentifier
    /// What a host places: the frontend, with the session's status over it.
    let view = ChromeDevToolsSessionView()
    private let frontendView: WKWebView
    private let channel: InspectorBackendChannel
    /// Where it's shown; a host places `view` to match (`ChromeDevTools.show`).
    var mode: ChromeDevTools.Mode
    /// The window it's in while `mode` is `.window`.
    var windowHost: ChromeDevToolsWindow?
    /// The inspected page's host name, for a window's title; `onTitleChange` when it changes.
    private(set) var pageHost = ""
    var onTitleChange: (() -> Void)?
    private var frontendReady = false
    private var waitingForFrontend: [String] = []
    private var target: String?
    private var reconnecting = false
    private var pausedTargets = PausedTargets()
    private var pauseCheckScheduled = false

    init(page: WKWebView, frontend folder: URL, mode: ChromeDevTools.Mode) {
        self.page = page
        pageID = ObjectIdentifier(page)
        self.mode = mode

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(FrontendFiles(root: folder), forURLScheme: "mn-devtools")
        // A store of its own, apart from every profile's sites: the frontend's settings, kept between launches.
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreID)
        let controller = configuration.userContentController
        let domains = (try? JSONSerialization.data(withJSONObject: ChromeDevTools.domainFlags)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        controller.addUserScript(WKUserScript(source: "window.__mnDevToolsDomains = \(domains);", injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        for name in ["translator", "mn-devtools-host"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js"), let source = try? String(contentsOf: url, encoding: .utf8) else {
                debugLog("chrome devtools: \(name).js is missing from the app")
                continue
            }
            controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        frontendView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), configuration: configuration)
        #if DEBUG
        frontendView.isInspectable = true
        #endif
        // WebKit's own frontend for the hidden connection needs a window to run in, whichever host shows this one.
        channel = InspectorBackendChannel(page: page, host: ChromeDevToolsParking.view)
        super.init()
        view.frame = frontendView.frame
        view.setFrontend(frontendView)
        frontendView.navigationDelegate = self
        updateTitle(page.url)
        ChromeDevToolsParking.park(view)

        controller.add(self, contentWorld: .page, name: "mnDevTools")
        channel.onMessages = { [weak self] batch in self?.fromBackend(batch) }
        channel.onAttached = { [weak self] target, fresh in self?.attached(target, fresh: fresh) }
        channel.open()
    }

    private static let dataStoreID = UUID(uuidString: "5C1A2F0E-6D3B-4F7A-9E21-0D7C4B8E25A1")!

    private func updateTitle(_ url: URL?) {
        pageHost = url?.host() ?? url?.absoluteString ?? ""
        onTitleChange?()
    }

    // MARK: Connection

    private func attached(_ target: String?, fresh: Bool) {
        self.target = target
        freshConnection = freshConnection || fresh
        if reconnecting {
            reconnecting = false
            showStatus(nil)
        }
        if frontendReady {
            attachTranslator()
        } else if frontendView.url == nil {
            // The frontend starts only once the page is reachable, so its first commands have somewhere to go.
            frontendView.load(URLRequest(url: URL(string: "mn-devtools://frontend/devtools_app.html")!))
        }
    }

    private var freshConnection = false

    private func attachTranslator() {
        let target = target ?? ""
        let fresh = freshConnection
        freshConnection = false
        frontendView.callAsyncJavaScript("window.__mnDevTools.attach(target || null, fresh)", arguments: ["target": target, "fresh": fresh],
                                         in: nil, in: .page, completionHandler: nil)
    }

    private func fromBackend(_ batch: [String]) {
        if pausedTargets.fromBackend(batch) { schedulePauseCheck() }
        toFrontend(batch)
    }

    private func toFrontend(_ batch: [String]) {
        guard frontendReady else {
            waitingForFrontend += batch
            return
        }
        frontendView.callAsyncJavaScript("window.__mnDevTools.fromBackend(batch)", arguments: ["batch": batch], in: nil, in: .page, completionHandler: nil)
    }

    // MARK: Paused targets

    /// The page's address for the log, without its query or fragment.
    private var pageAddress: String {
        guard let url = page?.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "none" }
        parts.query = nil
        parts.fragment = nil
        return parts.string ?? "none"
    }

    /// Every time Mn resumes a target itself, in every build: if it fires in normal use, a navigation's first network
    /// request can go unseen, so it's worth knowing.
    private static func logFailSafe(_ text: String) {
        debugLog("chrome devtools: \(text)")
        Logger.devTools.notice("\(text, privacy: .public)")
    }

    /// A target the translator hasn't resumed in time is resumed here: whatever happened to the translator or the
    /// frontend, the tab goes on.
    private func schedulePauseCheck() {
        guard !pauseCheckScheduled else { return }
        pauseCheckScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + PausedTargets.timeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pauseCheckScheduled = false
                let now = Date()
                let overdue = self.pausedTargets.overdue(at: now)
                if !overdue.isEmpty {
                    for target in overdue {
                        let waited = self.pausedTargets.paused[target].map { now.timeIntervalSince($0) } ?? PausedTargets.timeout
                        Self.logFailSafe("fail-safe resumed \(target) after \(Int(waited * 1000)) ms, the translator not having resumed it; page \(self.pageAddress)")
                    }
                    self.channel.send(self.pausedTargets.resume(overdue))
                }
                if !self.pausedTargets.paused.isEmpty { self.schedulePauseCheck() }
            }
        }
    }

    /// The translator can't be counted on (it threw, or its page crashed or is loading again): every paused target goes
    /// on, and nothing pauses until a translator turns it on again.
    private func resumeEverything(_ reason: String, then: (() -> Void)? = nil) {
        debugLog("chrome devtools: \(reason): resuming paused targets")
        channel.send(pausedTargets.resumeAll(), completion: then)
    }

    /// The page's process ended: a new connection once the page is back, and a word meanwhile.
    func pageCrashed() {
        guard !reconnecting else { return }
        startReconnecting(String(localized: "Page crashed — reconnecting…", comment: "Status in the Chrome DevTools window while its page's process restarts."))
        // Mn reloads the page in its new process at once (or when its tab is next shown); connect once that load ends.
        loadingWatch = page?.observe(\.isLoading, options: [.new]) { [weak self] page, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if page.isLoading { self.sawReload = true } else if self.sawReload { self.reconnectNow() }
            }
        }
        sawReload = page?.isLoading ?? false
    }

    private func startReconnecting(_ text: String) {
        reconnecting = true
        notResponding = false
        showStatus(text)
        // Off the dead target at once, so nothing waits on it; the new one comes with the new connection.
        target = nil
        if frontendReady { frontendView.callAsyncJavaScript("window.__mnDevTools.attach(null)", arguments: [:], in: nil, in: .page, completionHandler: nil) }
    }

    private var notResponding = false

    /// The translator's heartbeat went unanswered, with no crash reported (Mn reports those). If the page's own scripts
    /// still answer Mn, the page is fine and its inspector connection broke: a new one. If they don't either, the page
    /// is busy or hung: say so, and wait for the heartbeat to come back.
    private func pageStalled() {
        guard !reconnecting, !notResponding, let page else { return }
        debugLog("chrome devtools: heartbeat unanswered")
        var settled = false
        page.callAsyncJavaScript("return 1", arguments: [:], in: nil, in: .defaultClient) { [weak self] result in
            MainActor.assumeIsolated {
                guard !settled else { return }
                settled = true
                guard let self, !self.reconnecting, case .success = result else { return }
                self.startReconnecting(String(localized: "Reconnecting…", comment: "Status in the Chrome DevTools window while it connects to its page again."))
                self.reconnectNow()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard !settled else { return }
                settled = true
                guard let self, !self.reconnecting else { return }
                self.notResponding = true
                self.showStatus(String(localized: "Page isn’t responding", comment: "Status in the Chrome DevTools window while its page's scripts don't answer (busy or hung)."))
            }
        }
    }

    private func pageRecovered() {
        guard notResponding else { return }
        debugLog("chrome devtools: heartbeat answered again")
        notResponding = false
        if !reconnecting { showStatus(nil) }
    }

    private var loadingWatch: NSKeyValueObservation?
    private var sawReload = false

    private func reconnectNow() {
        loadingWatch = nil
        sawReload = false
        channel.reconnect()
    }

    private func showStatus(_ text: String?) {
        view.status = text
    }

    // MARK: From the frontend's page

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "ready":
            frontendReady = true
            #if DEBUG
            if ChromeDevToolsRecorder.isRecording { setRecording(true) }
            #endif
            attachTranslator()
            if !waitingForFrontend.isEmpty {
                let batch = waitingForFrontend
                waitingForFrontend = []
                toFrontend(batch)
            }
        case "backend":
            let messages = body["messages"] as? [String] ?? []
            for resume in pausedTargets.toBackend(messages) {
                let ms = Int(resume.after * 1000)
                if resume.late { Self.logFailSafe("the translator resumed \(resume.target) \(ms) ms after it was created, after the fail-safe had; page \(pageAddress)") }
                else { debugLog("chrome devtools: the translator resumed \(resume.target) in \(ms) ms") }
            }
            channel.send(messages)
        case "translatorError":
            debugLog("chrome devtools translator: \(String(String(describing: body["text"] ?? "").prefix(600)))")
            resumeEverything("the translator threw")
        case "stall": pageStalled()
        case "recover": pageRecovered()
        case "inspectedURL": updateTitle((body["url"] as? String).flatMap(URL.init(string:)))
        case "openInNewTab":
            if let url = (body["url"] as? String).flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme) {
                WindowManager.shared.openFromMn(url)
            }
        case "bringToFront": ChromeDevTools.reveal(self)
        case "error": debugLog("chrome devtools frontend: \(String(String(describing: body["text"] ?? "").prefix(600)))")
        case "close": ChromeDevTools.close(self)
        #if DEBUG
        case "record": ChromeDevToolsRecorder.write(body)
        #endif
        default: break
        }
    }

    // MARK: The end

    /// The end of this page's Chrome DevTools, whatever showed it (`ChromeDevTools.close` takes the host away): paused
    /// targets go on, then the hidden connection closes, and the frontend goes.
    func tearDown() {
        frontendView.configuration.userContentController.removeScriptMessageHandler(forName: "mnDevTools", contentWorld: .page)
        view.removeFromSuperview()
        // The connection closes once the resumes are through to WebKit, or after half a second at most.
        var closed = false
        let close = { [channel] in
            guard !closed else { return }
            closed = true
            channel.close()
        }
        resumeEverything("DevTools closed", then: close)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { close() } }
    }

    // MARK: The frontend's own page

    /// The frontend's web content process ended: its translator with it. Paused targets go on, and it starts again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === frontendView else { return }
        resumeEverything("the frontend's process ended")
        restartFrontend()
    }

    /// The frontend loading again (after its first load) leaves its translator behind.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === frontendView, frontendReady else { return }
        resumeEverything("the frontend is loading again")
        frontendReady = false
        waitingForFrontend = []
    }

    private func restartFrontend() {
        frontendReady = false
        waitingForFrontend = []
        frontendView.load(URLRequest(url: URL(string: "mn-devtools://frontend/devtools_app.html")!))
    }

    #if DEBUG
    func evaluate(_ script: String) {
        frontendView.callAsyncJavaScript("return await (\(script))", arguments: [:], in: nil, in: .page) { result in
            switch result {
            case .success(let value): debugLog("cdt js => \(String(describing: value))")
            case .failure(let error): debugLog("cdt js => error: \(error)")
            }
        }
    }

    var frontendProcessID: pid_t { EnergyWatch.processID(of: frontendView) ?? -1 }

    func setRecording(_ on: Bool) {
        frontendView.evaluateJavaScript("window.__mnDevTools && window.__mnDevTools.record(\(on))")
    }
    #endif
}

/// A session's view: the frontend filling it, and the session's status (reconnecting, not responding) over its top,
/// wherever it's placed.
final class ChromeDevToolsSessionView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.isHidden = true
        label.font = Tokens.Font.small(.medium)
        label.textColor = .white
        label.alignment = .center
        label.wantsLayer = true
        label.drawsBackground = true
        label.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        label.layer?.cornerRadius = 6
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func setFrontend(_ frontend: NSView) {
        frontend.frame = bounds
        frontend.autoresizingMask = [.width, .height]
        addSubview(frontend, positioned: .below, relativeTo: label)
    }

    var status: String? {
        didSet {
            label.isHidden = status == nil
            label.stringValue = status.map { "  \($0)  " } ?? ""
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        label.sizeToFit()
        label.frame = NSRect(x: round((bounds.width - label.frame.width) / 2), y: 12, width: label.frame.width, height: label.frame.height)
    }
}

/// Serves the frontend's files from its folder, and nothing outside it.
private final class FrontendFiles: NSObject, WKURLSchemeHandler {
    private let root: URL

    init(root: URL) { self.root = root.standardizedFileURL }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let file = root.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didFinish()
            return
        }
        let mime = ["js", "mjs"].contains(file.pathExtension) ? "text/javascript"
            : UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                        headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

#if DEBUG
/// Records Chrome DevTools sessions for the translator's tests (`mnctl cdt record <path>`): every message in each
/// direction, as JSON lines, in DevToolsAdapter/fixtures/sessions' format.
@MainActor
enum ChromeDevToolsRecorder {
    private static var file: FileHandle?
    private static let started = Date()

    static func start(_ path: String) {
        try? file?.close()
        FileManager.default.createFile(atPath: path, contents: nil)
        file = FileHandle(forWritingAtPath: path)
        for session in ChromeDevTools.allSessions { session.setRecording(file != nil) }
    }

    static func stop() {
        try? file?.close()
        file = nil
        for session in ChromeDevTools.allSessions { session.setRecording(false) }
    }

    static var isRecording: Bool { file != nil }

    static func write(_ body: [String: Any]) {
        guard let file, let direction = body["direction"] as? String, let text = body["text"] as? String else { return }
        let message = direction == "attach" ? text : (try? JSONSerialization.jsonObject(with: Data(text.utf8))) ?? text
        let line: [String: Any] = ["t": Int(Date().timeIntervalSince(started) * 1000), "kind": direction, "message": message]
        if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) { file.write(data + Data("\n".utf8)) }
    }
}
#endif

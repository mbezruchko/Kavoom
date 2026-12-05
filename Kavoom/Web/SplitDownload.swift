import Foundation

/// A large file fetched over several connections at once, each asking the server for its own part (an HTTP range),
/// as download managers do. A far server holds each connection to a share of the line (a Sydney mirror gave 57 Mbit/s
/// on one connection and 164 on eight, measured 2026-12-05), while a near one fills the line with one, and more only
/// get in each other's way. So it starts with one and adds more only while that makes it faster.
///
/// The download manager hands a download over only once Kavoom's own first request has come back as the same file
/// from its first byte (`begin`); anything else, and WebKit carries on as it would have. Parts arrive into a hidden
/// file the size of the whole, each written at its place.
///
/// Everything inside runs on one serial queue: the sessions' callbacks, the clock that decides how many connections
/// to run, and the file writes. `onEvent` is called there too, with the download it's about.
nonisolated final class SplitDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    nonisolated enum Event: Sendable {
        case progress(written: Int64, total: Int64)
        /// How many connections it's coming over now.
        case connections(Int)
        case finished
        /// `changed`: the file on the server isn't the one that was coming, so what's here can't be finished.
        case failed(Error, changed: Bool)
        /// Where it's got to, with what's arrived so far on disk: to keep, so it can go on even after Kavoom quit
        /// unexpectedly. Said once it's under way and every `Tuning.checkpoint` after.
        case checkpoint(Saved)
        /// Something worth a line in the debug log: a connection that broke off, a server that refused one.
        case noted(String)
    }

    /// What's needed to go on later: after a pause, a failure, or the next launch.
    nonisolated struct Saved: Codable, Equatable, Sendable {
        /// The address it was asked for. Going on after a pause asks it again, following its redirects anew, since
        /// the address they led to may only have been good for a while (a signed link).
        var source: URL
        /// Where the file came from last.
        var address: URL
        var plan: SplitPlan
        var validators: SplitValidators
        /// What the browser sent with the first request (its user agent, the referring page), sent with every part.
        var headers: [String: String]
        /// The partial file, the size of the whole.
        var file: URL
    }

    /// The timings, smaller in tests.
    nonisolated struct Tuning: Sendable {
        /// The smallest part worth a request of its own: below twice this, nothing is split further.
        var minimumPiece: Int64 = 4 << 20
        /// How long the first answer may take before WebKit is left to it.
        var firstAnswer: TimeInterval = 10
        /// After the count changes, how long new connections get to come up to speed before measuring.
        var settle: TimeInterval = 1.5
        /// How long each measurement is.
        var window: TimeInterval = 2
        /// How often it looks at how it's going.
        var tick: TimeInterval = 0.5
        var most = SplitGrowth.most
        /// How often where it's got to is kept (`Event.checkpoint`).
        var checkpoint: TimeInterval = 10
        /// Tries a connection gets after its transfer breaks off or the server's busy, a little later each time.
        var retries = 3
        /// The wait before the first of them; each after waits twice as long.
        var retryDelay: TimeInterval = 1
    }

    /// Only files this large are worth it.
    static let minimumSize: Int64 = 16 << 20

    private let tuning: Tuning
    private let onEvent: @Sendable (SplitDownload, Event) -> Void
    private let queue = DispatchQueue(label: "app.kavoom.split-download", qos: .utility)
    private let callbacks = OperationQueue()

    // On `queue` only.
    private var state: Saved
    private var growth: SplitGrowth
    private var connections: [Connection] = []
    private var configuration: URLSessionConfiguration?
    private var fd: Int32 = -1
    /// `begin` made the file, so it's `begin`'s to remove when WebKit keeps the download.
    private var madeFile = false
    private var running = false
    /// `begin`'s answer, until the first connection has one.
    private var firstAnswer: CheckedContinuation<Bool, Never>?
    /// Going on after a pause: the next request asks the source address again.
    private var askSourceNext = false
    private var clock: DispatchSourceTimer?
    private var countChanged = Date()
    private var measuring: (since: Date, written: Int64)?
    private var lastProgress = Date.distantPast
    private var lastCheckpoint = Date.distantPast
    private var lastError: Error?

    /// Used on `queue` only.
    nonisolated private final class Connection: @unchecked Sendable {
        let session: URLSession
        var task: URLSessionDataTask?
        /// The piece it's on (`SplitPlan.Piece.id`).
        var piece: Int?
        /// Where the bytes of its current answer start.
        var from: Int64 = 0
        var failures = 0
        init(session: URLSession) { self.session = session }
    }

    init(_ saved: Saved, tuning: Tuning = Tuning(), onEvent: @escaping @Sendable (SplitDownload, Event) -> Void) {
        state = saved
        self.tuning = tuning
        growth = SplitGrowth(most: tuning.most)
        self.onEvent = onEvent
        super.init()
        callbacks.underlyingQueue = queue
        callbacks.maxConcurrentOperationCount = 1
    }

    /// Where it's got to, to save or go on from.
    var snapshot: Saved { queue.sync { state } }

    /// Starts with one connection at `address`: true once it answers with the same file from its first byte, and the
    /// download is under way here. False, with nothing left running and no file made, for anything else.
    func begin(configuration: URLSessionConfiguration) async -> Bool {
        await withCheckedContinuation { answer in
            queue.async {
                self.firstAnswer = answer
                guard self.openFile(create: true) else { self.answerFirst(false); return }
                self.configuration = configuration
                self.running = true
                self.addConnection()
                self.queue.asyncAfter(deadline: .now() + self.tuning.firstAnswer) {
                    guard self.firstAnswer != nil else { return }
                    self.stopAll()
                    self.answerFirst(false)
                }
            }
        }
    }

    /// Goes on from where it stopped, in the file it was coming into.
    func start(configuration: URLSessionConfiguration) {
        queue.async {
            guard !self.running else { return }
            guard self.openFile(create: false) else {
                self.emit(.failed(CocoaError(.fileNoSuchFile), changed: true))
                return
            }
            self.configuration = configuration
            self.running = true
            self.askSourceNext = true
            self.growth = SplitGrowth(most: self.tuning.most)
            self.lastError = nil
            self.addConnection()
            self.startClock()
        }
    }

    /// Stops every connection; what's arrived stays, for `start` to go on from. A `begin` still waiting is answered
    /// no.
    func stop() {
        queue.sync {
            stopAll()
            answerFirst(false)
        }
    }

    // MARK: Connections

    private func addConnection() {
        guard running, let configuration else { return }
        let connection = Connection(session: URLSession(configuration: configuration, delegate: self, delegateQueue: callbacks))
        connections.append(connection)
        giveWork(to: connection)
    }

    /// The next piece for a connection that has none: one nobody's on, else the back half of the biggest. One left
    /// with nothing worth taking closes.
    private func giveWork(to connection: Connection) {
        guard running else { return }
        if state.plan.isDone { finish(); return }
        let busy = Set(connections.filter { $0 !== connection && $0.task != nil }.compactMap(\.piece))
        guard let id = state.plan.take(busy: busy, minimum: tuning.minimumPiece), let piece = state.plan.piece(id) else {
            close(connection)
            return
        }
        connection.piece = id
        connection.from = piece.next
        let url = askSourceNext ? state.source : state.address
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for (name, value) in state.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=\(piece.next)-\(piece.end - 1)", forHTTPHeaderField: "Range")
        // A file that changed comes back whole rather than in part, so it's never stitched to the old one.
        if let ifRange = state.validators.ifRange { request.setValue(ifRange, forHTTPHeaderField: "If-Range") }
        // Parts must be the file's own bytes: a compressed answer couldn't be put at its place.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = connection.session.dataTask(with: request)
        connection.task = task
        task.resume()
    }

    private func connection(for session: URLSession) -> Connection? {
        connections.first { $0.session === session }
    }

    /// A connection with nothing to do goes; when it was the last and the file isn't all here, the download fails.
    private func close(_ connection: Connection) {
        connection.task?.cancel()
        connection.task = nil
        connection.piece = nil
        connection.session.invalidateAndCancel()
        connections.removeAll { $0 === connection }
        guard running else { return }
        if connections.isEmpty {
            if state.plan.isDone { finish() } else { fail(lastError ?? URLError(.cannotConnectToHost), changed: false) }
        } else if firstAnswer == nil {
            emit(.connections(connections.count))
        }
    }

    // MARK: Answers

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard running, let connection = connection(for: session), connection.task === dataTask else {
            completionHandler(.cancel)
            return
        }
        let verdict = SplitAnswer.judge(response, from: connection.from, plan: state.plan, validators: state.validators)
        if case .part = verdict {
            completionHandler(.allow)
            if askSourceNext, let url = response.url { state.address = url }
            askSourceNext = false
            if firstAnswer != nil {
                answerFirst(true)
                startClock()
            }
            return
        }
        completionHandler(.cancel)
        connection.task = nil
        // Not a part of this file from its first byte: WebKit keeps it.
        if firstAnswer != nil {
            stopAll()
            answerFirst(false)
            return
        }
        switch verdict {
        case .part: break
        case .changed:
            fail(URLError(.resourceUnavailable), changed: true)
        case .refused(let status):
            lastError = SplitAnswer.error(for: status)
            emit(.noted("connection refused: HTTP \(status), \(connections.count) running"))
            let wait = SplitAnswer.retryAfter((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After"))
            if status == 503 || (status == 429 && connections.count == 1) {
                // Busy (a connection it still counts, just closed), or too many with this the only one: again when
                // the server says, else a little later. Busy every time, and no more than are running now.
                growth.hold()
                tryLater(connection, after: wait) { [weak self] in self?.growth.limit(to: max(1, (self?.connections.count ?? 1) - 1)) }
            } else {
                // Too many: said outright, so it's never asked again with more. Anything else won't change on asking.
                growth.limit(to: connections.count - 1)
                close(connection)
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard running, let connection = connection(for: session), connection.task === dataTask,
              let id = connection.piece, let piece = state.plan.piece(id) else { return }
        let count = Int(min(Int64(data.count), piece.remaining))
        guard write(data, count: count, at: piece.next) else {
            fail(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO), changed: false)
            return
        }
        connection.failures = 0
        let complete = state.plan.advance(id, by: Int64(count))
        report()
        if complete {
            // The rest of what it asked for is someone else's now, or there is none.
            connection.task = nil
            dataTask.cancel()
            giveWork(to: connection)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard running, let connection = connection(for: session), connection.task === task else { return }
        connection.task = nil
        if firstAnswer != nil {
            stopAll()
            answerFirst(false)
            return
        }
        // It broke off before its piece was done: again from where it got to.
        lastError = error ?? URLError(.networkConnectionLost)
        let code = (error as NSError?).map { "\($0.domain) \($0.code)" } ?? "ended early"
        emit(.noted("connection broke off: \(code), try \(connection.failures + 1), \(connections.count) running"))
        tryLater(connection)
    }

    /// Again a little later, longer each time, unless it keeps happening: then the connection goes (`givingUp` first).
    /// Its piece is free meanwhile, for a connection that's done with its own.
    private func tryLater(_ connection: Connection, after wait: TimeInterval? = nil, givingUp: (() -> Void)? = nil) {
        connection.task = nil
        connection.piece = nil
        connection.failures += 1
        guard connection.failures <= tuning.retries else {
            givingUp?()
            close(connection)
            return
        }
        let delay = wait ?? tuning.retryDelay * pow(2, Double(connection.failures - 1))
        queue.asyncAfter(deadline: .now() + delay) { [weak self, weak connection] in
            guard let self, let connection, self.running, self.connections.contains(where: { $0 === connection }) else { return }
            self.giveWork(to: connection)
        }
    }

    // MARK: How many

    private func startClock() {
        keepCheckpoint()
        countChanged = Date()
        measuring = nil
        emit(.connections(connections.count))
        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now() + tuning.tick, repeating: tuning.tick, leeway: .milliseconds(Int(tuning.tick * 200)))
        clock.setEventHandler { [weak self] in self?.tick() }
        clock.resume()
        self.clock = clock
    }

    /// Every so often: once the connections have settled, measure for a while, then add more or stop growing.
    private func tick() {
        guard running, firstAnswer == nil else { return }
        report(force: true)
        if Date().timeIntervalSince(lastCheckpoint) >= tuning.checkpoint { keepCheckpoint() }
        guard !growth.settled else { return }
        let now = Date()
        guard now.timeIntervalSince(countChanged) >= tuning.settle else { return }
        guard let measuring else {
            self.measuring = (now, state.plan.written)
            return
        }
        let elapsed = now.timeIntervalSince(measuring.since)
        guard elapsed >= tuning.window else { return }
        self.measuring = nil
        let rate = Double(state.plan.written - measuring.written) / elapsed
        let wanted = growth.measured(rate)
        countChanged = now
        if wanted > connections.count {
            for _ in connections.count..<wanted { addConnection() }
        } else if wanted < connections.count {
            // The newest go; their pieces are free for the rest.
            for connection in connections.suffix(connections.count - wanted) { close(connection) }
        }
        emit(.connections(connections.count))
    }

    private func report(force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastProgress) >= 0.25 else { return }
        lastProgress = now
        emit(.progress(written: state.plan.written, total: state.plan.total))
    }

    // MARK: Ending

    private func emit(_ event: Event) { onEvent(self, event) }

    /// What's arrived is put on disk first, so what's kept never claims more than the file has.
    private func keepCheckpoint() {
        lastCheckpoint = Date()
        if fd >= 0 { fsync(fd) }
        emit(.checkpoint(state))
    }

    private func answerFirst(_ taken: Bool) {
        guard let answer = firstAnswer else { return }
        firstAnswer = nil
        if !taken, madeFile { unlink(state.file.path) }
        answer.resume(returning: taken)
    }

    private func finish() {
        guard running else { return }
        stopAll()
        emit(.progress(written: state.plan.total, total: state.plan.total))
        emit(.finished)
    }

    private func fail(_ error: Error, changed: Bool) {
        guard running else { return }
        stopAll()
        emit(.failed(error, changed: changed))
    }

    private func stopAll() {
        running = false
        clock?.cancel()
        clock = nil
        for connection in connections {
            connection.task?.cancel()
            connection.session.invalidateAndCancel()
        }
        connections.removeAll()
        if fd >= 0 {
            fsync(fd)
            Darwin.close(fd)
            fd = -1
        }
    }

    // MARK: The file

    /// A new file is made the size of the whole (it takes no room until written); one to go on with must still be
    /// that size. Never follows a link put in its place.
    private func openFile(create: Bool) -> Bool {
        let flags = create ? (O_WRONLY | O_CREAT | O_EXCL) : O_WRONLY
        fd = open(state.file.path, flags | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return false }
        var info = stat()
        if create {
            madeFile = true
            guard ftruncate(fd, off_t(state.plan.total)) == 0 else {
                Darwin.close(fd)
                fd = -1
                return false
            }
        } else if fstat(fd, &info) != 0 || Int64(info.st_size) != state.plan.total {
            Darwin.close(fd)
            fd = -1
            return false
        }
        return true
    }

    private func write(_ data: Data, count: Int, at offset: Int64) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard var pointer = raw.baseAddress else { return count == 0 }
            var left = count
            var at = offset
            while left > 0 {
                let written = pwrite(fd, pointer, left, off_t(at))
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                left -= written
                at += Int64(written)
                pointer = pointer.advanced(by: written)
            }
            return true
        }
    }

    // MARK: Whether to

    /// Whether a download WebKit is about to save could come in parts: a plain GET of a large file, sent whole and
    /// uncompressed by a server that says it serves byte ranges.
    static func mayTake(request: URLRequest?, response: URLResponse, minimum: Int64 = minimumSize) -> Bool {
        guard let request, let http = response as? HTTPURLResponse, http.statusCode == 200,
              ["http", "https"].contains(http.url?.scheme?.lowercased() ?? ""), http.expectedContentLength >= minimum else { return false }
        let ranges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased()
        guard ranges.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "bytes" }) else { return false }
        let encoding = (http.value(forHTTPHeaderField: "Content-Encoding") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        guard encoding.isEmpty || encoding == "identity" else { return false }
        return (request.httpMethod ?? "GET").uppercased() == "GET" && request.httpBody == nil && request.httpBodyStream == nil
    }

    /// The first request's headers, to send with every part: never its cookies (the session has the profile's own),
    /// credentials, or anything about ranges, caching or the connection, which each part sets for itself.
    static func carriedHeaders(_ request: URLRequest?, userAgent: String) -> [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in request?.allHTTPHeaderFields ?? [:] where !droppedHeaders.contains(name.lowercased()) {
            headers[name] = value
        }
        if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) { headers["User-Agent"] = userAgent }
        return headers
    }

    private static let droppedHeaders: Set<String> = [
        "cookie", "cookie2", "authorization", "proxy-authorization", "range", "if-range", "if-match", "if-none-match",
        "if-modified-since", "if-unmodified-since", "accept-encoding", "host", "content-length", "content-type",
        "connection", "keep-alive", "transfer-encoding", "te", "upgrade", "expect",
    ]
}

/// What's still to come of a file, in pieces that don't overlap. A piece goes once it's all written, so what's
/// written is the whole less what's left.
nonisolated struct SplitPlan: Codable, Equatable, Sendable {
    nonisolated struct Piece: Codable, Equatable, Sendable {
        var id: Int
        /// The first byte not yet written.
        var next: Int64
        /// One past its last byte.
        var end: Int64
        var remaining: Int64 { end - next }
    }

    var total: Int64
    var pieces: [Piece]
    private var nextID = 1

    init(total: Int64) {
        self.total = total
        pieces = total > 0 ? [Piece(id: 0, next: 0, end: total)] : []
    }

    var written: Int64 { total - pieces.reduce(0) { $0 + $1.remaining } }
    var isDone: Bool { pieces.isEmpty }

    func piece(_ id: Int) -> Piece? { pieces.first { $0.id == id } }

    /// Work for a connection with none: a piece nobody's on, else the back half of the busy piece with the most
    /// left, when that's at least two `minimum`s. Nil when there's nothing worth taking.
    mutating func take(busy: Set<Int>, minimum: Int64) -> Int? {
        if let free = pieces.first(where: { !busy.contains($0.id) }) { return free.id }
        guard let index = pieces.indices.max(by: { pieces[$0].remaining < pieces[$1].remaining }),
              pieces[index].remaining >= 2 * max(minimum, 1) else { return nil }
        let middle = pieces[index].next + pieces[index].remaining / 2
        let back = Piece(id: nextID, next: middle, end: pieces[index].end)
        nextID += 1
        pieces[index].end = middle
        pieces.insert(back, at: index + 1)
        return back.id
    }

    /// `count` bytes written at the piece's `next`. True when that completes it (and it's gone).
    mutating func advance(_ id: Int, by count: Int64) -> Bool {
        guard let index = pieces.firstIndex(where: { $0.id == id }) else { return true }
        pieces[index].next += count
        guard pieces[index].next >= pieces[index].end else { return false }
        pieces.remove(at: index)
        return true
    }
}

/// How many connections to run: double them while that makes it at least a fifth faster; once it doesn't, stay, or
/// go back if more made it slower. Measured once the new ones have come up to speed.
nonisolated struct SplitGrowth: Equatable, Sendable {
    /// Eight: sixteen measured no faster than eight from Sydney, and servers count connections against you.
    static let most = 8

    private(set) var connections = 1
    private(set) var settled = false
    private var most: Int
    private var before: Double?
    private var previous = 1

    init(most: Int = SplitGrowth.most) { self.most = max(1, most) }

    /// The rate (bytes a second) measured with `connections` running: how many to run next.
    mutating func measured(_ rate: Double) -> Int {
        guard !settled else { return connections }
        // Nothing came at all (a server holding everything back): more connections wouldn't help, and would only ask
        // more of it. Measured again later.
        guard rate > 0 else { return connections }
        if let before, rate < before * 1.2 {
            if rate < before * 0.9 { connections = previous }
            settled = true
            return connections
        }
        let next = min(connections * 2, most)
        guard next > connections else {
            settled = true
            return connections
        }
        before = rate
        previous = connections
        connections = next
        return connections
    }

    /// The server's busy: no more growing, though the connections running stay.
    mutating func hold() { settled = true }

    /// The server turned a connection away: never more than `ceiling` (at least one), and no more growing.
    mutating func limit(to ceiling: Int) {
        most = max(1, min(most, ceiling))
        connections = min(connections, most)
        settled = true
    }
}

/// What identifies the file on the server, to make sure every part is of the same one.
nonisolated struct SplitValidators: Codable, Equatable, Sendable {
    var etag: String?
    var lastModified: String?

    init(etag: String? = nil, lastModified: String? = nil) {
        self.etag = etag
        self.lastModified = lastModified
    }

    init(_ response: HTTPURLResponse) {
        etag = response.value(forHTTPHeaderField: "ETag")
        lastModified = response.value(forHTTPHeaderField: "Last-Modified")
    }

    /// Whether an answer is of the same file: a tag both have must match, else a date both have. With neither, the
    /// size has to do (it's checked as well).
    func sameFile(as other: SplitValidators) -> Bool {
        if let etag, let theirs = other.etag { return Self.bare(etag) == Self.bare(theirs) }
        if let lastModified, let theirs = other.lastModified { return lastModified == theirs }
        return true
    }

    /// For If-Range: a strong tag, else the date (a weak tag isn't allowed there).
    var ifRange: String? {
        if let etag, !etag.hasPrefix("W/") { return etag }
        return lastModified
    }

    private static func bare(_ tag: String) -> String { tag.hasPrefix("W/") ? String(tag.dropFirst(2)) : tag }
}

/// Judges an answer to a part's request.
nonisolated enum SplitAnswer: Equatable {
    /// The part asked for, of the same file.
    case part
    /// Another file now: what's here can't be finished.
    case changed
    /// Not a part (no ranges after all, too many connections, refused): this connection can't help.
    case refused(Int)

    static func judge(_ response: URLResponse, from start: Int64, plan: SplitPlan, validators: SplitValidators) -> SplitAnswer {
        guard let http = response as? HTTPURLResponse else { return .refused(0) }
        let theirs = SplitValidators(http)
        switch http.statusCode {
        case 206:
            guard let range = contentRange(http.value(forHTTPHeaderField: "Content-Range")) else { return .refused(206) }
            guard range.total == plan.total, validators.sameFile(as: theirs) else { return .changed }
            let encoding = (http.value(forHTTPHeaderField: "Content-Encoding") ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            guard range.first == start, encoding.isEmpty || encoding == "identity" else { return .refused(206) }
            return .part
        case 200:
            // The whole file instead of a part: If-Range saying it changed, or a server that stopped serving parts.
            if !validators.sameFile(as: theirs) || (http.expectedContentLength >= 0 && http.expectedContentLength != plan.total) { return .changed }
            return .refused(200)
        case 412, 416:
            return .changed
        default:
            return .refused(http.statusCode)
        }
    }

    /// `bytes 100-199/1000` as (100, 199, 1000). Nil for anything else, an unknown total (`*`) included.
    static func contentRange(_ value: String?) -> (first: Int64, last: Int64, total: Int64)? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), value.lowercased().hasPrefix("bytes ") else { return nil }
        let rest = value.dropFirst("bytes ".count)
        let halves = rest.split(separator: "/", maxSplits: 1)
        guard halves.count == 2, let total = Int64(halves[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        let ends = halves[0].split(separator: "-", maxSplits: 1)
        guard ends.count == 2, let first = Int64(ends[0].trimmingCharacters(in: .whitespaces)),
              let last = Int64(ends[1].trimmingCharacters(in: .whitespaces)), first <= last, last < total else { return nil }
        return (first, last, total)
    }

    /// How long a server asks to be left alone (`Retry-After`, seconds or a date), up to a minute. Nil when it
    /// doesn't say.
    static func retryAfter(_ value: String?, now: Date = Date()) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = TimeInterval(value) { return min(max(seconds, 0), 60) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = format.date(from: value) else { return nil }
        return min(max(date.timeIntervalSince(now), 0), 60)
    }

    /// An error saying why, in the terms the downloads list explains (`DownloadManager.reason`).
    static func error(for status: Int) -> URLError {
        switch status {
        case 401, 403: URLError(.userAuthenticationRequired)
        case 404, 410: URLError(.resourceUnavailable)
        default: URLError(.badServerResponse)
        }
    }
}

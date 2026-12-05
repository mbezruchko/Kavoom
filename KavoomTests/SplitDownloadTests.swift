import Foundation
import Synchronization
import Testing
@testable import Kavoom

/// A large file fetched over several connections (`SplitDownload`): how it's cut up, how many connections it runs,
/// which answers it trusts, and the whole of it end to end against a server stand-in that serves parts slowly.
struct SplitPlanTests {
    @Test func aFreePieceComesFirst() {
        var plan = SplitPlan(total: 100)
        let taken = plan.take(busy: [], minimum: 10)
        #expect(taken == 0)
        #expect(plan.pieces.count == 1)
    }

    @Test func aBusyPieceGivesUpItsBackHalf() throws {
        var plan = SplitPlan(total: 100)
        let first = plan.take(busy: [0], minimum: 10)
        let id = try #require(first)
        #expect(plan.pieces.map(\.next) == [0, 50])
        #expect(plan.pieces.map(\.end) == [50, 100])
        #expect(plan.piece(id)?.next == 50)
        // The biggest is split, from where it's got to.
        let done = plan.advance(0, by: 30)
        #expect(!done)
        let second = plan.take(busy: [0, id], minimum: 10)
        let next = try #require(second)
        #expect(plan.piece(next)?.next == 75)
        #expect(plan.piece(id)?.end == 75)
    }

    @Test func nothingSmallIsSplit() {
        var plan = SplitPlan(total: 19)
        let taken = plan.take(busy: [0], minimum: 10)
        #expect(taken == nil)
        #expect(plan.pieces.count == 1)
    }

    @Test func aPieceGoesOnceWritten() {
        var plan = SplitPlan(total: 100)
        let partly = plan.advance(0, by: 40)
        #expect(!partly)
        #expect(plan.written == 40)
        let wholly = plan.advance(0, by: 60)
        #expect(wholly)
        #expect(plan.isDone)
        #expect(plan.written == 100)
    }

    @Test func itSurvivesBeingSaved() throws {
        var plan = SplitPlan(total: 1000)
        _ = plan.take(busy: [0], minimum: 10)
        _ = plan.advance(0, by: 100)
        let again = try JSONDecoder().decode(SplitPlan.self, from: JSONEncoder().encode(plan))
        #expect(again == plan)
        #expect(again.written == 100)
    }
}

struct SplitGrowthTests {
    /// Each rate measured in turn, and the count it led to.
    private func counts(_ rates: [Double], growth: inout SplitGrowth) -> [Int] {
        rates.map { growth.measured($0) }
    }

    /// A near server fills the line with one connection: one more is tried, and that's where it stays.
    @Test func aFullLineStaysAtTwo() {
        var growth = SplitGrowth()
        #expect(counts([50, 51], growth: &growth) == [2, 2])
        #expect(growth.settled)
    }

    /// A far server gives each connection a share: doubled while it pays, up to eight.
    @Test func aFarServerGetsEight() {
        var growth = SplitGrowth()
        #expect(counts([7, 14, 25, 40], growth: &growth) == [2, 4, 8, 8])
        #expect(growth.settled)
    }

    /// More connections made it slower (measured 0.6× from a near server): back to what it was.
    @Test func slowerGoesBack() {
        var growth = SplitGrowth()
        #expect(counts([50, 30], growth: &growth) == [2, 1])
        #expect(growth.settled)
    }

    /// Nothing arriving is no reason for more connections.
    @Test func nothingArrivingAddsNone() {
        var growth = SplitGrowth()
        #expect(counts([0, 0, 0], growth: &growth) == [1, 1, 1])
        #expect(!growth.settled)
        #expect(counts([10, 0], growth: &growth) == [2, 2])
    }

    @Test func aRefusingServerCapsIt() {
        var growth = SplitGrowth()
        _ = counts([7, 14], growth: &growth)
        growth.limit(to: 3)
        #expect(growth.connections == 3)
        #expect(counts([100], growth: &growth) == [3])
    }
}

struct SplitAnswerTests {
    private let url = URL(string: "https://files.example/big.iso")!
    private let plan = SplitPlan(total: 1000)

    private func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    @Test func readsAContentRange() {
        #expect(SplitAnswer.contentRange("bytes 100-199/1000")! == (100, 199, 1000))
        #expect(SplitAnswer.contentRange("bytes 0-0/1")! == (0, 0, 1))
        #expect(SplitAnswer.contentRange("bytes 0-99/*") == nil)
        #expect(SplitAnswer.contentRange("bytes 200-100/1000") == nil)
        #expect(SplitAnswer.contentRange("bytes 0-1000/1000") == nil)
        #expect(SplitAnswer.contentRange("items 0-9/10") == nil)
        #expect(SplitAnswer.contentRange(nil) == nil)
    }

    @Test func thePartAskedForIsTaken() {
        let tag = SplitValidators(etag: "\"a\"")
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 500-999/1000", "ETag": "\"a\""]), from: 500, plan: plan, validators: tag) == .part)
        // Another place in the file than asked for.
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 0-999/1000", "ETag": "\"a\""]), from: 500, plan: plan, validators: tag) == .refused(206))
        // Compressed: its bytes aren't the file's.
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 500-999/1000", "ETag": "\"a\"", "Content-Encoding": "gzip"]),
                                  from: 500, plan: plan, validators: tag) == .refused(206))
    }

    @Test func anotherFileIsNeverStitchedOn() {
        let tag = SplitValidators(etag: "\"a\"")
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 500-999/1000", "ETag": "\"b\""]), from: 500, plan: plan, validators: tag) == .changed)
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 500-1199/1200", "ETag": "\"a\""]), from: 500, plan: plan, validators: tag) == .changed)
        // If-Range sent the whole of a new one.
        #expect(SplitAnswer.judge(response(200, ["ETag": "\"b\"", "Content-Length": "1000"]), from: 500, plan: plan, validators: tag) == .changed)
        let dated = SplitValidators(lastModified: "Tue, 16 Jul 2024 08:53:14 GMT")
        #expect(SplitAnswer.judge(response(206, ["Content-Range": "bytes 500-999/1000", "Last-Modified": "Wed, 17 Jul 2024 08:53:14 GMT"]),
                                  from: 500, plan: plan, validators: dated) == .changed)
    }

    @Test func noPartsIsARefusal() {
        let tag = SplitValidators(etag: "\"a\"")
        #expect(SplitAnswer.judge(response(200, ["ETag": "\"a\"", "Content-Length": "1000"]), from: 500, plan: plan, validators: tag) == .refused(200))
        #expect(SplitAnswer.judge(response(503, [:]), from: 500, plan: plan, validators: tag) == .refused(503))
        #expect(SplitAnswer.judge(response(403, [:]), from: 500, plan: plan, validators: tag) == .refused(403))
    }

    @Test func aServerSaysHowLongToWait() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(SplitAnswer.retryAfter("5", now: now) == 5)
        #expect(SplitAnswer.retryAfter("3600", now: now) == 60)
        #expect(SplitAnswer.retryAfter(nil, now: now) == nil)
        #expect(SplitAnswer.retryAfter("soon", now: now) == nil)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        #expect(SplitAnswer.retryAfter(format.string(from: now.addingTimeInterval(20)), now: now) == 20)
    }

    @Test func aWeakTagStillMatchesButIsNeverAskedOn() {
        let weak = SplitValidators(etag: "W/\"a\"", lastModified: "Tue, 16 Jul 2024 08:53:14 GMT")
        #expect(weak.sameFile(as: SplitValidators(etag: "\"a\"")))
        #expect(weak.ifRange == "Tue, 16 Jul 2024 08:53:14 GMT")
        #expect(SplitValidators(etag: "\"a\"").ifRange == "\"a\"")
    }
}

struct SplitTakeoverTests {
    private let url = URL(string: "https://files.example/big.iso")!

    private func response(status: Int = 200, length: Int64 = 100 << 20, headers extra: [String: String] = ["Accept-Ranges": "bytes"]) -> HTTPURLResponse {
        var headers = extra
        headers["Content-Length"] = String(length)
        return HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    @Test func onlyALargePlainFileFromAServerThatSendsParts() {
        let get = URLRequest(url: url)
        #expect(SplitDownload.mayTake(request: get, response: response()))
        #expect(!SplitDownload.mayTake(request: get, response: response(length: 1 << 20)))
        #expect(!SplitDownload.mayTake(request: get, response: response(headers: [:])))
        #expect(!SplitDownload.mayTake(request: get, response: response(headers: ["Accept-Ranges": "none"])))
        #expect(!SplitDownload.mayTake(request: get, response: response(headers: ["Accept-Ranges": "bytes", "Content-Encoding": "gzip"])))
        #expect(!SplitDownload.mayTake(request: get, response: response(status: 206)))
        #expect(!SplitDownload.mayTake(request: nil, response: response()))
        var post = get
        post.httpMethod = "POST"
        #expect(!SplitDownload.mayTake(request: post, response: response()))
        var body = get
        body.httpBody = Data("x".utf8)
        #expect(!SplitDownload.mayTake(request: body, response: response()))
        let file = HTTPURLResponse(url: URL(string: "ftp://files.example/big.iso")!, statusCode: 200, httpVersion: nil,
                                   headerFields: ["Accept-Ranges": "bytes", "Content-Length": String(100 << 20)])!
        #expect(!SplitDownload.mayTake(request: get, response: file))
    }

    /// Each part is asked for as the browser asked for the file, but never with its cookies or credentials, which
    /// come from the profile's own jar.
    @Test func partsCarryTheBrowsersHeadersButNoSecrets() {
        var request = URLRequest(url: url)
        request.setValue("https://files.example/", forHTTPHeaderField: "Referer")
        request.setValue("a=1", forHTTPHeaderField: "Cookie")
        request.setValue("Basic eDp5", forHTTPHeaderField: "Authorization")
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("token", forHTTPHeaderField: "X-Token")
        let headers = SplitDownload.carriedHeaders(request, userAgent: "Kavoom")
        #expect(headers["Referer"] == "https://files.example/")
        #expect(headers["X-Token"] == "token")
        #expect(headers["User-Agent"] == "Kavoom")
        #expect(headers["Cookie"] == nil)
        #expect(headers["Authorization"] == nil)
        #expect(headers["Range"] == nil)
        #expect(headers["Accept-Encoding"] == nil)
        request.setValue("Theirs", forHTTPHeaderField: "User-Agent")
        #expect(SplitDownload.carriedHeaders(request, userAgent: "Kavoom")["User-Agent"] == "Theirs")
    }
}

/// End to end, against `PartServer`: each connection gets its parts slowly, as from a far server.
struct SplitDownloadEngineTests {
    private static let tuning = SplitDownload.Tuning(minimumPiece: 64 << 10, firstAnswer: 5, settle: 0.02, window: 0.06, tick: 0.01, retryDelay: 0.01)

    private func site(_ configure: (PartServer.Site) -> Void = { _ in }) -> (URL, PartServer.Site) {
        let host = "parts-\(UUID().uuidString.prefix(8).lowercased()).example"
        var data = Data(count: 3 << 20)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        let site = PartServer.Site(data: data)
        configure(site)
        PartServer.sites.withLock { $0[host] = site }
        return (URL(string: "https://\(host)/file.bin")!, site)
    }

    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PartServer.self]
        return configuration
    }

    private func saved(_ url: URL, _ site: PartServer.Site, file: URL) -> SplitDownload.Saved {
        SplitDownload.Saved(source: url, address: url, plan: SplitPlan(total: Int64(site.data.count)),
                            validators: SplitValidators(etag: site.etag), headers: ["User-Agent": "Kavoom"], file: file)
    }

    private func file() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("zz-split-\(UUID().uuidString).bin")
    }

    @Test func theWholeFileArrivesOverSeveralConnections() async throws {
        let (url, site) = site()
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let watch = Watch()
        let split = SplitDownload(saved(url, site, file: file), tuning: Self.tuning) { _, event in watch.note(event) }
        #expect(await split.begin(configuration: configuration()))
        let ending = await watch.ending()
        #expect(ending == "finished")
        #expect(try Data(contentsOf: file) == site.data)
        #expect(watch.most > 1)
    }

    @Test func connectionsThatBreakOffPickUpWhereTheyWere() async throws {
        let (url, site) = site { $0.dropEvery = 3 }
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let watch = Watch()
        let split = SplitDownload(saved(url, site, file: file), tuning: Self.tuning) { _, event in watch.note(event) }
        #expect(await split.begin(configuration: configuration()))
        #expect(await watch.ending() == "finished")
        #expect(try Data(contentsOf: file) == site.data)
    }

    @Test func aFileThatChangesOnTheServerFails() async throws {
        let (url, site) = site { $0.changeAfter = 2 }
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let watch = Watch()
        let split = SplitDownload(saved(url, site, file: file), tuning: Self.tuning) { _, event in watch.note(event) }
        #expect(await split.begin(configuration: configuration()))
        #expect(await watch.ending() == "changed")
    }

    @Test func aPausedOneGoesOnFromWhereItWas() async throws {
        let (url, site) = site { $0.delay = 20 }
        let file = file()
        defer { try? FileManager.default.removeItem(at: file) }
        let watch = Watch()
        let split = SplitDownload(saved(url, site, file: file), tuning: Self.tuning) { _, event in watch.note(event) }
        #expect(await split.begin(configuration: configuration()))
        while split.snapshot.plan.written < Int64(site.data.count) / 3 { try await Task.sleep(for: .milliseconds(5)) }
        split.stop()
        let stoppedAt = split.snapshot.plan.written
        #expect(stoppedAt < Int64(site.data.count))
        // Again, as after a relaunch: from what was saved.
        let again = SplitDownload(split.snapshot, tuning: Self.tuning) { _, event in watch.note(event) }
        let asked = site.requests
        again.start(configuration: configuration())
        #expect(await watch.ending() == "finished")
        #expect(try Data(contentsOf: file) == site.data)
        // Only what was missing was asked for again.
        #expect(site.servedSince(asked) <= Int64(site.data.count) - stoppedAt + Int64(site.chunk) * 32)
    }

    /// A server that sends the whole file to a request for part of it: WebKit keeps the download, and no file is
    /// left behind.
    @Test func noPartsLeavesItToWebKit() async throws {
        let (url, site) = site { $0.servesParts = false }
        let file = file()
        let watch = Watch()
        let split = SplitDownload(saved(url, site, file: file), tuning: Self.tuning) { _, event in watch.note(event) }
        #expect(await !split.begin(configuration: configuration()))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

/// What the engine said, for a test to wait on.
nonisolated private final class Watch: @unchecked Sendable {
    private let lock = NSLock()
    private var end: String?
    private var waiting: CheckedContinuation<String, Never>?
    private var _most = 0
    private var _written: Int64 = 0

    var most: Int { lock.withLock { _most } }
    var written: Int64 { lock.withLock { _written } }

    func note(_ event: SplitDownload.Event) {
        let ended: String? = lock.withLock {
            switch event {
            case .progress(let written, _): _written = written; return nil
            case .connections(let count): _most = max(_most, count); return nil
            case .checkpoint, .noted: return nil
            case .finished: end = "finished"
            case .failed(_, let changed): end = changed ? "changed" : "failed"
            }
            return end
        }
        if let ended, let waiting = lock.withLock({ () -> CheckedContinuation<String, Never>? in
            let waiting = self.waiting
            self.waiting = nil
            return waiting
        }) {
            waiting.resume(returning: ended)
        }
    }

    func ending() async -> String {
        await withCheckedContinuation { continuation in
            let ended: String? = lock.withLock {
                if end == nil { waiting = continuation }
                return end
            }
            if let ended { continuation.resume(returning: ended) }
        }
    }
}

/// Serves byte ranges of a file in small chunks, a little apart, as a far server gives each connection a share.
/// Can drop every so many connections partway, change the file after a few requests, or not serve parts at all.
nonisolated final class PartServer: URLProtocol, @unchecked Sendable {
    nonisolated final class Site: @unchecked Sendable {
        let lock = NSLock()
        var data: Data
        var etag = "\"one\""
        let chunk = 16 << 10
        /// Milliseconds between chunks, on each connection.
        var delay = 2
        var dropEvery = 0
        var changeAfter = 0
        var servesParts = true
        private(set) var requests = 0
        private var served: [Int64] = []

        init(data: Data) { self.data = data }

        /// Bytes sent in answer to requests after the first `count`.
        func servedSince(_ count: Int) -> Int64 { lock.withLock { served.dropFirst(count).reduce(0, +) } }

        func next() -> (number: Int, data: Data, etag: String) {
            lock.withLock {
                requests += 1
                served.append(0)
                if changeAfter > 0, requests > changeAfter, etag == "\"one\"" {
                    etag = "\"two\""
                    data = Data(data.reversed())
                }
                return (requests, data, etag)
            }
        }

        func count(_ bytes: Int, for number: Int) { lock.withLock { served[number - 1] += Int64(bytes) } }
    }

    static let sites = Mutex<[String: Site]>([:])

    private let stopped = Mutex(false)
    private let queue = DispatchQueue(label: "part-server")

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let site = Self.sites.withLock({ $0[url.host() ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let (number, data, etag) = site.next()
        let total = data.count
        var first = 0, last = total - 1, status = 200
        if site.servesParts, let range = request.value(forHTTPHeaderField: "Range"), range.hasPrefix("bytes=") {
            let ends = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            first = Int(ends[0]) ?? 0
            last = min(ends.count > 1 ? Int(ends[1]) ?? total - 1 : total - 1, total - 1)
            status = 206
            if let ifRange = request.value(forHTTPHeaderField: "If-Range"), ifRange != etag { (first, last, status) = (0, total - 1, 200) }
        }
        var headers = ["Accept-Ranges": "bytes", "ETag": etag, "Content-Length": String(last - first + 1)]
        if status == 206 { headers["Content-Range"] = "bytes \(first)-\(last)/\(total)" }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let drops = site.dropEvery > 0 && number % site.dropEvery == 0
        send(data, from: first, to: last + 1, site: site, number: number, dropAt: drops ? first + (last - first) / 2 : nil)
    }

    private func send(_ data: Data, from: Int, to end: Int, site: Site, number: Int, dropAt: Int?) {
        queue.asyncAfter(deadline: .now() + .milliseconds(site.delay)) { [self] in
            guard !stopped.withLock({ $0 }) else { return }
            if let dropAt, from >= dropAt {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
            guard from < end else {
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let upTo = min(from + site.chunk, end)
            client?.urlProtocol(self, didLoad: data.subdata(in: from..<upTo))
            site.count(upTo - from, for: number)
            send(data, from: upTo, to: end, site: site, number: number, dropAt: dropAt)
        }
    }

    override func stopLoading() { stopped.withLock { $0 = true } }
}

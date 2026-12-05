import Accelerate
import Foundation
import SQLite3

/// One profile's visited pages by meaning: each page's text in a few overlapping pieces, a vector each, in
/// Meaning.sqlite beside its History.sqlite (`MeaningSearch`). Only the vectors are kept, never the text. A query is one
/// matrix-vector product over all of them, in memory while search is in use.
///
/// Not in update backups, which copy History by name: it's made again from pages as they're visited. Pages taken out of
/// History are taken out here too (`MeaningSearch.forget`), overwritten rather than unlinked.
nonisolated final class MeaningIndex: @unchecked Sendable {
    /// EmbeddingGemma 2's vectors cut to their first 256 numbers (it's trained so a prefix is a vector too) and scaled
    /// to unit length again: a page's pieces in a few KB.
    static let dimension = 256
    /// Bumped when the model, its prompts or the pieces change: older vectors are made again as their pages come back.
    static let vectorVersion = 1

    private let queue = DispatchQueue(label: "app.mn.meaning-index", qos: .utility)
    // Only touched on `queue`.
    private var db: OpaquePointer?
    private var rows = VectorRows(dimension: MeaningIndex.dimension)
    private var loaded = false
    private var lastSearch: TimeInterval = 0

    init(path: String) {
        queue.async { self.open(path) }
    }

    deinit { sqlite3_close(db) }

    // MARK: Pages

    /// What a page's text was last read as, and by which version: the same again needn't be made again.
    func digest(of url: String) -> String? {
        queue.sync {
            var found: String?
            Self.query(db, "SELECT digest FROM pages WHERE url = ?1 AND version = ?2", bind: {
                Self.bind($0, 1, url)
                sqlite3_bind_int($0, 2, Int32(Self.vectorVersion))
            }) { found = Self.text($0, 0) }
            return found
        }
    }

    /// A page's pieces' vectors, in place of what it had.
    func store(url: String, digest: String, vectors: [[Float]]) {
        let narrow = vectors.map { Self.cut($0) }
        queue.async {
            Self.exec(self.db, "BEGIN")
            Self.run(self.db, "DELETE FROM pieces WHERE url = ?1") { Self.bind($0, 1, url) }
            for (piece, vector) in narrow.enumerated() {
                Self.run(self.db, "INSERT INTO pieces (url, piece, vector) VALUES (?1, ?2, ?3)") { statement in
                    Self.bind(statement, 1, url)
                    sqlite3_bind_int(statement, 2, Int32(piece))
                    Self.bind(statement, 3, Self.halves(vector))
                }
            }
            Self.run(self.db, """
            INSERT INTO pages (url, digest, version, indexed) VALUES (?1, ?2, ?3, ?4)
            ON CONFLICT(url) DO UPDATE SET digest = ?2, version = ?3, indexed = ?4
            """) { statement in
                Self.bind(statement, 1, url)
                Self.bind(statement, 2, digest)
                sqlite3_bind_int(statement, 3, Int32(Self.vectorVersion))
                sqlite3_bind_double(statement, 4, Date().timeIntervalSince1970)
            }
            Self.exec(self.db, "COMMIT")
            if self.loaded {
                self.rows.removeAll(of: url)
                for (piece, vector) in narrow.enumerated() { self.rows.append(url: url, piece: piece, vector) }
            }
        }
    }

    /// Takes these pages out, overwriting what they were.
    func remove(_ urls: [String]) {
        guard !urls.isEmpty else { return }
        queue.async {
            Self.exec(self.db, "BEGIN")
            for url in urls {
                Self.run(self.db, "DELETE FROM pieces WHERE url = ?1") { Self.bind($0, 1, url) }
                Self.run(self.db, "DELETE FROM pages WHERE url = ?1") { Self.bind($0, 1, url) }
                if self.loaded { self.rows.removeAll(of: url) }
            }
            Self.exec(self.db, "COMMIT")
            Self.exec(self.db, "PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    /// Takes every page out: History was cleared.
    func removeAll() {
        queue.async {
            Self.exec(self.db, "DELETE FROM pieces")
            Self.exec(self.db, "DELETE FROM pages")
            Self.exec(self.db, "PRAGMA wal_checkpoint(TRUNCATE)")
            Self.exec(self.db, "VACUUM")
            self.rows = VectorRows(dimension: Self.dimension)
        }
    }

    /// How many pages it holds now.
    func pageCount() -> Int {
        queue.sync {
            var count = 0
            Self.query(db, "SELECT COUNT(*) FROM pages WHERE version = ?1", bind: { sqlite3_bind_int($0, 1, Int32(Self.vectorVersion)) }) {
                count = Int(sqlite3_column_int64($0, 0))
            }
            return count
        }
    }

    /// Waits for what was sent before.
    func finishWriting() { queue.sync {} }

    // MARK: Search

    /// How a query's closeness is judged. Measured on 20 Wikipedia articles, half Russian, half English, with 20
    /// queries (most in the other language) and 5 with no answer: the right article came first for all 20 at 0.63–0.79,
    /// while the best for a query with none scored 0.59–0.62, so a bar of its own can't tell them apart; standing out
    /// from the middle page can (+0.09 to +0.25 for the right one, +0.08 at most for none).
    struct Gates: Sendable {
        /// Never shown below this.
        var minimum: Float = 0.6
        /// Only what's within this of the best: past it, it's another subject.
        var spread: Float = 0.05
        /// Above the middle page's score by this much: the query has to pick a page out, not lift them all.
        var aboveTypical: Float = 0.085
        /// The middle page counts only with this many to say; with fewer, `smallMinimum` stands in for it.
        var typicalMinimum = 8
        var smallMinimum: Float = 0.68
    }

    /// The pages closest in meaning to `query` (a unit-length vector, any length: it's cut as the rows are), the closest
    /// first, each with its best piece's cosine. Empty when none stands out.
    func search(_ query: [Float], limit: Int = 10, gates: Gates = Gates()) -> [(url: String, score: Float)] {
        queue.sync {
            loadIfNeeded()
            lastSearch = ProcessInfo.processInfo.systemUptime
            return Self.rank(rows.scores(Self.cut(query)), urls: rows.urls, limit: limit, gates: gates)
        }
    }

    /// Each page's best piece, then what clears the gates, the closest first.
    static func rank(_ scores: [Float], urls: [String], limit: Int, gates: Gates) -> [(url: String, score: Float)] {
        var best: [String: Float] = [:]
        for (row, score) in scores.enumerated() where score > best[urls[row]] ?? -.infinity { best[urls[row]] = score }
        guard let top = best.values.max() else { return [] }
        var gate = max(gates.minimum, top - gates.spread)
        if best.count >= gates.typicalMinimum {
            let sorted = best.values.sorted()
            gate = max(gate, sorted[sorted.count / 2] + gates.aboveTypical)
        } else {
            gate = max(gate, gates.smallMinimum)
        }
        return best.filter { $0.value >= gate }.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }

    /// Frees the vectors in memory once search hasn't been used for `after` seconds.
    func unloadIfIdle(after seconds: TimeInterval) {
        queue.async {
            guard self.loaded, ProcessInfo.processInfo.systemUptime - self.lastSearch > seconds else { return }
            self.rows = VectorRows(dimension: Self.dimension)
            self.loaded = false
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        var fresh = VectorRows(dimension: Self.dimension)
        Self.query(db, """
        SELECT pieces.url, pieces.piece, pieces.vector FROM pieces JOIN pages ON pages.url = pieces.url WHERE pages.version = ?1
        """, bind: { sqlite3_bind_int($0, 1, Int32(Self.vectorVersion)) }) { statement in
            guard let url = Self.text(statement, 0), let blob = sqlite3_column_blob(statement, 2),
                  sqlite3_column_bytes(statement, 2) == Int32(Self.dimension * 2) else { return }
            let vector = UnsafeBufferPointer(start: blob.assumingMemoryBound(to: UInt16.self), count: Self.dimension)
            fresh.append(url: url, piece: Int(sqlite3_column_int(statement, 1)), halves: vector)
        }
        rows = fresh
        loaded = true
    }

    // MARK: Vectors

    /// The first `dimension` numbers, at unit length again.
    static func cut(_ vector: [Float]) -> [Float] {
        let prefix = Array(vector.prefix(dimension))
        var squares: Float = 0
        vDSP_svesq(prefix, 1, &squares, vDSP_Length(prefix.count))
        guard squares > 0 else { return prefix }
        return prefix.map { $0 / squares.squareRoot() }
    }

    private static func halves(_ vector: [Float]) -> Data {
        VectorRows.narrow(vector).withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: Pieces

    /// A piece's length in characters, and how much the next one starts back into it, so a sentence across the cut is
    /// still whole in one of them.
    static let pieceCharacters = 1200
    static let pieceOverlap = 200
    /// The most a page gives: its start and what follows, about ten thousand characters.
    static let maxPieces = 8

    /// The page's text, its whitespace made single spaces, in overlapping pieces cut at spaces.
    static func pieces(of text: String) -> [String] {
        let characters = Array(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        guard !characters.isEmpty else { return [] }
        /// The nearest space at or before `index` (within a fifth of a piece), else `index`.
        func space(before index: Int) -> Int {
            var at = index
            while at > index - pieceCharacters / 5, at > 0, characters[at - 1] != " " { at -= 1 }
            return at == 0 || characters[at - 1] == " " ? at : index
        }
        var found: [Range<Int>] = []
        var start = 0
        let end = characters.count
        while start < end, found.count < maxPieces {
            var stop = start + pieceCharacters >= end ? end : space(before: start + pieceCharacters)
            // What's left is too short to stand alone: it joins this piece.
            if end - stop < pieceCharacters / 4 { stop = end }
            found.append(start..<stop)
            if stop == end { break }
            start = space(before: stop - pieceOverlap)
        }
        return found.map { String(characters[$0]).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: SQLite, on the queue

    private func open(_ path: String) {
        if sqlite3_open(path, &db) != SQLITE_OK || !createTables() {
            // A damaged file holds nothing that can't be made again: started afresh.
            sqlite3_close(db)
            db = nil
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + suffix) }
            if sqlite3_open(path, &db) != SQLITE_OK || !createTables() { sqlite3_close(db); db = nil }
        }
    }

    private func createTables() -> Bool {
        sqlite3_busy_timeout(db, 2000)
        Self.exec(db, "PRAGMA journal_mode=WAL")
        Self.exec(db, "PRAGMA synchronous=NORMAL")
        Self.exec(db, "PRAGMA secure_delete=ON")
        let made = sqlite3_exec(db, """
        CREATE TABLE IF NOT EXISTS pages (url TEXT PRIMARY KEY, digest TEXT NOT NULL, version INTEGER NOT NULL, indexed REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS pieces (url TEXT NOT NULL, piece INTEGER NOT NULL, vector BLOB NOT NULL, PRIMARY KEY (url, piece));
        """, nil, nil, nil)
        return made == SQLITE_OK && sqlite3_exec(db, "SELECT 1 FROM pieces LIMIT 1", nil, nil, nil) == SQLITE_OK
    }

    private static var transient: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }

    private static func exec(_ db: OpaquePointer?, _ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ text: String) {
        sqlite3_bind_text(statement, index, text, -1, transient)
    }

    private static func bind(_ statement: OpaquePointer, _ index: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient) }
    }

    private static func run(_ db: OpaquePointer?, _ sql: String, bind: (OpaquePointer) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        sqlite3_step(statement)
    }

    private static func query(_ db: OpaquePointer?, _ sql: String, bind: (OpaquePointer) -> Void, row: (OpaquePointer) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    private static func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
}

/// Vectors as rows of one float16 matrix with the page each is a piece of: a query is one matrix-vector product, a
/// block of rows widened to float32 at a time. The halves are kept as their bits (`Float16` isn't there on Intel) and
/// converted by vImage.
nonisolated struct VectorRows {
    let dimension: Int
    private(set) var urls: [String] = []
    private var pieces: [Int] = []
    private var matrix: [UInt16] = []
    private static let blockRows = 256

    init(dimension: Int) { self.dimension = dimension }

    var count: Int { urls.count }

    mutating func append(url: String, piece: Int, _ vector: [Float]) {
        precondition(vector.count == dimension)
        urls.append(url)
        pieces.append(piece)
        matrix.append(contentsOf: Self.narrow(vector))
    }

    mutating func append(url: String, piece: Int, halves: UnsafeBufferPointer<UInt16>) {
        urls.append(url)
        pieces.append(piece)
        matrix.append(contentsOf: halves)
    }

    /// Every row of `url`'s, gone; the rows after them move up.
    mutating func removeAll(of url: String) {
        guard urls.contains(url) else { return }
        var keptURLs: [String] = [], keptPieces: [Int] = [], keptMatrix: [UInt16] = []
        keptMatrix.reserveCapacity(matrix.count)
        for row in urls.indices where urls[row] != url {
            keptURLs.append(urls[row])
            keptPieces.append(pieces[row])
            keptMatrix.append(contentsOf: matrix[row * dimension..<(row + 1) * dimension])
        }
        urls = keptURLs
        pieces = keptPieces
        matrix = keptMatrix
    }

    /// Dot products with every row: cosines, as both sides are at unit length.
    func scores(_ query: [Float]) -> [Float] {
        let count = urls.count
        var out = [Float](repeating: 0, count: count)
        guard count > 0, query.count == dimension else { return out }
        var wide = [Float](repeating: 0, count: Self.blockRows * dimension)
        matrix.withUnsafeBufferPointer { matrix in
            var first = 0
            while first < count {
                let rows = min(Self.blockRows, count - first)
                wide.withUnsafeMutableBufferPointer { wide in
                    Self.widen(matrix.baseAddress! + first * dimension, into: wide.baseAddress!, count: rows * dimension)
                }
                out.withUnsafeMutableBufferPointer { out in
                    vDSP_mmul(wide, 1, query, 1, out.baseAddress! + first, 1, vDSP_Length(rows), 1, vDSP_Length(dimension))
                }
                first += rows
            }
        }
        return out
    }

    /// Float32s as float16 bits.
    static func narrow(_ values: [Float]) -> [UInt16] {
        var out = [UInt16](repeating: 0, count: values.count)
        values.withUnsafeBufferPointer { values in
            out.withUnsafeMutableBufferPointer { out in
                var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: values.baseAddress), height: 1,
                                           width: vImagePixelCount(values.count), rowBytes: values.count * 4)
                var destination = vImage_Buffer(data: out.baseAddress, height: 1, width: vImagePixelCount(values.count), rowBytes: values.count * 2)
                vImageConvert_PlanarFtoPlanar16F(&source, &destination, 0)
            }
        }
        return out
    }

    /// Float16 bits as float32s.
    static func widen(_ halves: UnsafePointer<UInt16>, into floats: UnsafeMutablePointer<Float>, count: Int) {
        var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: halves), height: 1, width: vImagePixelCount(count), rowBytes: count * 2)
        var destination = vImage_Buffer(data: floats, height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
        vImageConvert_Planar16FtoPlanarF(&source, &destination, 0)
    }
}

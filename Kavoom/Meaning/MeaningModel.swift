import CryptoKit
import Foundation

/// EmbeddingGemma 2's text model for llama.cpp, Q6_K (Q8_0's quality, 246 MB): Pastemind's file, from one pinned
/// revision of its Hugging Face repository, checked against its SHA-256. Pastemind's own copy is used where it's
/// installed and checks out (read, never written); else Kavoom downloads one into its data folder, once.
nonisolated enum MeaningModel {
    static let name = "embeddinggemma-2-Q6_K.gguf"
    static let bytes: Int64 = 245_764_320
    static let sha256 = "a7aae0a994f621421032db719cbc7f67081de72d8774650ae480b9a24e637fd2"
    static let repository = "mbezruchko/embeddinggemma-2-pastemind-GGUF"
    static let revision = "5a4ed3ddde54e71fe1491a54a600bb95fcbeb5d5"

    static var url: URL { url(at: revision) }
    /// Where it's downloaded from once the pinned revision is gone (a squashed history drops old commits): the SHA-256
    /// decides whether it's the same file.
    static var latestURL: URL { url(at: "main") }
    private static func url(at revision: String) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(name)")!
    }

    static var folder: URL { Paths.support.appendingPathComponent("Models", isDirectory: true) }
    static var installed: URL { folder.appendingPathComponent(name) }
    static var pastemindCopy: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pastemind/Models", isDirectory: true).appendingPathComponent(name)
    }

    /// The model to load: Kavoom's own, or Pastemind's once it has checked out. Reads and hashes a file the first time it's
    /// seen (about half a second), so never on the main thread.
    static func located() -> URL? {
        var candidates = [installed, pastemindCopy]
        #if DEBUG
        // KAVOOM_MEANING_OWN_MODEL=1: Kavoom's own copy only, so its download can be tried on a Mac with Pastemind.
        if ProcessInfo.processInfo.environment["KAVOOM_MEANING_OWN_MODEL"] == "1" { candidates = [installed] }
        #endif
        for candidate in candidates where checksOut(candidate) { return candidate }
        return nil
    }

    /// The file's there at the size it should be, and its SHA-256 matched when it was last looked at at this size and
    /// modification date (remembered, so it's hashed once).
    private static func checksOut(_ file: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              (attributes[.size] as? NSNumber)?.int64Value == bytes,
              let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 else { return false }
        let key = "MeaningModelChecked." + file.path
        let stamp = "\(bytes)|\(modified)"
        if UserDefaults.standard.string(forKey: key) == stamp { return true }
        guard (try? sha256(of: file)) == sha256 else { return false }
        UserDefaults.standard.set(stamp, forKey: key)
        return true
    }

    /// The SHA-256 of a file as lowercase hex, read in 8 MB pieces.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let done = try autoreleasepool { () -> Bool in
                guard let data = try handle.read(upToCount: 8 << 20), !data.isEmpty else { return true }
                hasher.update(data: data)
                return false
            }
            if done { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Downloads the model once into Kavoom's data folder, checks its SHA-256 off the main thread, and only then gives it its
/// name. Offline, it waits for the network; dropped on the way, it's tried again a while later from where it stopped.
/// Its delegate calls arrive on the main queue.
nonisolated final class MeaningModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @MainActor (Double) -> Void
    private let onFinish: @MainActor (Result<URL, Error>) -> Void
    private var session: URLSession?
    private var url = MeaningModel.url
    private var resumeData: Data?
    private var retries = 0
    private static let retryDelays: [TimeInterval] = [5, 30, 120, 600, 1800]
    private static let transient: Set<URLError.Code> = [.networkConnectionLost, .notConnectedToInternet, .timedOut,
                                                        .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed]

    init(onProgress: @escaping @MainActor (Double) -> Void, onFinish: @escaping @MainActor (Result<URL, Error>) -> Void) {
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func start() {
        let session = self.session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.waitsForConnectivity = true
            return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        }()
        self.session = session
        if let resumeData {
            session.downloadTask(withResumeData: resumeData).resume()
        } else {
            session.downloadTask(with: url).resume()
        }
        resumeData = nil
    }

    func cancel() {
        session?.invalidateAndCancel()
        session = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        retries = 0
        let fraction = Double(totalBytesWritten) / Double(max(totalBytesExpectedToWrite, MeaningModel.bytes))
        MainActor.assumeIsolated { onProgress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // An error comes as a page, downloaded like the file: by its status, not as a file that's corrupt.
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            if status >= 500 || status == 429 { return retry(after: URLError(.badServerResponse)) }
            if url == MeaningModel.url {
                url = MeaningModel.latestURL
                return start()
            }
            return finish(.failure(URLError(.fileDoesNotExist)))
        }
        // The file at `location` is gone once this returns: moved first, checked after.
        let partial = MeaningModel.folder.appendingPathComponent(MeaningModel.name + ".part")
        do {
            try FileManager.default.createDirectory(at: MeaningModel.folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = MeaningModel.folder
            try? folder.setResourceValues(values)
            try? FileManager.default.removeItem(at: partial)
            try FileManager.default.moveItem(at: location, to: partial)
        } catch {
            return finish(.failure(error))
        }
        DispatchQueue.global(qos: .utility).async {
            let result: Result<URL, Error>
            do {
                guard try MeaningModel.sha256(of: partial) == MeaningModel.sha256 else {
                    try? FileManager.default.removeItem(at: partial)
                    throw CocoaError(.fileReadCorruptFile)
                }
                try? FileManager.default.removeItem(at: MeaningModel.installed)
                try FileManager.default.moveItem(at: partial, to: MeaningModel.installed)
                result = .success(MeaningModel.installed)
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async { self.finish(result) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let dropped = error as? URLError
        resumeData = dropped?.downloadTaskResumeData
        if let code = dropped?.code, Self.transient.contains(code) { return retry(after: error) }
        if dropped?.code == .cancelled { return }
        finish(.failure(error))
    }

    private func retry(after error: Error) {
        guard retries < Self.retryDelays.count else { return finish(.failure(error)) }
        let wait = Self.retryDelays[retries]
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.start() }
    }

    /// On the main queue.
    private func finish(_ result: Result<URL, Error>) {
        session?.finishTasksAndInvalidate()
        session = nil
        MainActor.assumeIsolated { onFinish(result) }
    }
}

import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A picture you gave the chat, dropped on it or pasted into its field: shown with your question and sent with it.
nonisolated struct AIAttachedPicture: Identifiable, Equatable, @unchecked Sendable {
    let id = UUID()
    /// As shown and as sent: at most `AIPictureInput.maxSide` pixels across, on white where it was see-through.
    let image: CGImage
    /// What goes to the model.
    let jpeg: Data

    static func == (a: AIAttachedPicture, b: AIAttachedPicture) -> Bool { a.id == b.id }
}

/// Pictures dropped on the chat or pasted into its field: image files (from Finder, or promised by Photos), and a
/// picture's own pixels (one dragged off a page, a screenshot). Text that comes with pixels stays text: they're taken
/// as a picture only when at most an address comes with them, as a picture dragged off a page carries its link.
///
/// Your own files and the pixels WebKit or the Mac put on the pasteboard are read here, as a picture you choose for a
/// space's background is; bytes that could be a website's own file go through the sandboxed helper (`SafePictures`),
/// as every picture from the web does.
@MainActor
enum AIPictureInput {
    /// Larger pictures are sent smaller: about what the models look at anyway (Claude's largest recommended side).
    nonisolated static let maxSide = 1568
    /// The most pictures one question carries.
    static let maxPerQuestion = 6
    /// How long another app has to hand over the files it promised.
    static let promiseTimeout: TimeInterval = 20

    private static let legacyTIFF = NSPasteboard.PasteboardType("NeXT TIFF v4.0 pasteboard type")
    private static let jpegType = NSPasteboard.PasteboardType(UTType.jpeg.identifier)

    /// What a drop of pictures may come as.
    static var draggedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .tiff, legacyTIFF, .png, jpegType] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    /// Whether `pasteboard` holds pictures to take rather than text or a link: image files (other files, with their
    /// icons' pixels, aren't pictures); pixels with at most an address beside them; pictures another app promises.
    static func holdsPictures(_ pasteboard: NSPasteboard) -> Bool {
        let files = fileURLs(pasteboard)
        if !files.isEmpty { return files.contains(where: isImageFile) }
        if hasPixels(pasteboard) { return !hasText(pasteboard) }
        return !promises(pasteboard).isEmpty
    }

    /// Takes what `pasteboard` holds now, at most `limit` pictures (a drag's pasteboard doesn't stay), and reads it
    /// into pictures off the main thread: nil when it holds none.
    static func take(_ pasteboard: NSPasteboard, limit: Int) -> Task<[AIAttachedPicture], Never>? {
        guard limit > 0, holdsPictures(pasteboard) else { return nil }
        let files = fileURLs(pasteboard)
        if !files.isEmpty {
            let images = Array(files.filter(isImageFile).prefix(limit))
            return Task.detached(priority: .userInitiated) { images.compactMap { picture(fromFile: $0) } }
        }
        if let tiff = pasteboard.data(forType: .tiff) ?? pasteboard.data(forType: legacyTIFF) {
            return Task.detached(priority: .userInitiated) { picture(fromTIFF: tiff).map { [$0] } ?? [] }
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: jpegType) {
            return Task { await picture(fromWeb: data).map { [$0] } ?? [] }
        }
        let promised = Array(promises(pasteboard).prefix(limit))
        guard !promised.isEmpty else { return nil }
        let wait = receive(promised)
        return Task {
            let (urls, folder) = await wait.files()
            let pictures = await Task.detached(priority: .userInitiated) { urls.compactMap { picture(fromFile: $0) } }.value
            try? FileManager.default.removeItem(at: folder)
            return Array(pictures.prefix(limit))
        }
    }

    // MARK: What's on the pasteboard

    private static func fileURLs(_ pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    nonisolated static func isImageFile(_ url: URL) -> Bool {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
        return type?.conforms(to: .image) == true
    }

    private static func hasPixels(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.tiff, legacyTIFF, .png, jpegType]) != nil
    }

    /// Words beside the pixels, other than a single address.
    private static func hasText(_ pasteboard: NSPasteboard) -> Bool {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return false }
        return !isAddress(text)
    }

    nonisolated static func isAddress(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "file", "data"].contains(scheme)
    }

    private static func promises(_ pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        return receivers.filter { $0.fileTypes.contains { UTType($0)?.conforms(to: .image) == true } }
    }

    // MARK: Reading

    /// An image file of yours, at most `maxSide` across, turned as its camera held it.
    nonisolated static func picture(fromFile url: URL) -> AIAttachedPicture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return picture(from: source)
    }

    /// Pixels WebKit or the Mac put on the pasteboard as TIFF (a picture dragged off a page, a screenshot): TIFF only.
    nonisolated static func picture(fromTIFF data: Data) -> AIAttachedPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.tiff.identifier else { return nil }
        return picture(from: source)
    }

    /// Bytes that may be a website's own file, read by the sandboxed helper.
    static func picture(fromWeb data: Data) async -> AIAttachedPicture? {
        guard PictureFormat.sniff(data) != nil, let read = await SafePictures.shared.decode(data, maxSide: PictureFormat.maxSide) else { return nil }
        return await Task.detached(priority: .userInitiated) { attached(read.image) }.value
    }

    nonisolated private static func picture(from source: CGImageSource) -> AIAttachedPicture? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return attached(image)
    }

    /// `image` on white (JPEG has no see-through parts: they'd go black) and as JPEG.
    nonisolated static func attached(_ image: CGImage) -> AIAttachedPicture? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        guard let flat = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, flat, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { return nil }
        return AIAttachedPicture(image: flat, jpeg: data as Data)
    }

    // MARK: Promised files

    /// Asks for the promised files now, into a folder of their own; `files()` waits for them, `promiseTimeout` at most.
    private static func receive(_ receivers: [NSFilePromiseReceiver]) -> PromisedFiles {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Kavoom Chat Pictures", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let wait = PromisedFiles(folder: folder, expected: receivers.reduce(0) { $0 + max($1.fileTypes.count, 1) })
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                wait.arrived(error == nil ? url : nil)
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + promiseTimeout) { wait.finish() }
        return wait
    }
}

/// Files another app promised, as they arrive.
nonisolated final class PromisedFiles: @unchecked Sendable {
    let folder: URL
    private let lock = NSLock()
    private var expected: Int
    private var urls: [URL] = []
    private var done = false
    private var waiting: CheckedContinuation<[URL], Never>?

    init(folder: URL, expected: Int) {
        self.folder = folder
        self.expected = expected
    }

    /// One promise kept (its file), or broken (nil).
    func arrived(_ url: URL?) {
        lock.lock()
        if let url { urls.append(url) }
        expected -= 1
        let last = expected <= 0
        lock.unlock()
        if last { finish() }
    }

    /// Every promise is in, or the time's up: whatever came.
    func finish() {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        let continuation = waiting
        waiting = nil
        let got = urls
        lock.unlock()
        continuation?.resume(returning: got)
    }

    func files() async -> (urls: [URL], folder: URL) {
        let urls: [URL] = await withCheckedContinuation { continuation in
            lock.lock()
            if done {
                let got = urls
                lock.unlock()
                continuation.resume(returning: got)
            } else {
                waiting = continuation
                lock.unlock()
            }
        }
        return (urls, folder)
    }
}

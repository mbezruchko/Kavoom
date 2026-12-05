import AppKit

/// A picture in the chat: where it is, where a click on it goes, and what it's of.
nonisolated struct AIImageRef: Equatable, Sendable {
    let url: URL
    /// Where a click goes: the page it's from, or the picture itself.
    var link: URL?
    /// What it shows, for VoiceOver and the tooltip.
    var title: String?
}

/// Pictures in the chat, from the web: fetched without cookies, read by the sandboxed picture helper
/// (`SafePictures`), never in Kavoom, and kept in memory while Kavoom runs. Only `http` and `https`.
@MainActor
enum AIImages {
    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 300
        return cache
    }()
    private static var loading: [URL: Task<NSImage?, Never>] = [:]
    /// Addresses that weren't pictures, or didn't come: not asked again while Kavoom runs.
    private static var failed: Set<URL> = []
    /// A picture came: what shows it draws again.
    static let loaded = Signal<URL>()

    /// The picture, if it's here already.
    static func image(for url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }

    /// Asks for the picture once; `loaded` says when it's here.
    static func request(_ url: URL) {
        guard isWeb(url), image(for: url) == nil, loading[url] == nil, !failed.contains(url) else { return }
        Task { _ = await load(url) }
    }

    /// The picture, fetched and read if it isn't here yet; nil when it isn't a picture or didn't come.
    @discardableResult
    static func load(_ url: URL) async -> NSImage? {
        if let image = image(for: url) { return image }
        guard isWeb(url), !failed.contains(url) else { return nil }
        if let running = loading[url] { return await running.value }
        let task = Task<NSImage?, Never> {
            guard let data = await fetch(url), let picture = await SafePictures.shared.decode(data, maxSide: PictureFormat.maxSide) else { return nil }
            return picture.nsImage
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            cache.setObject(image, forKey: url as NSURL)
            loaded.send(url)
        } else {
            failed.insert(url)
        }
        return image
    }

    /// The picture as JPEG at most `maxSide` pixels across, for the model to look at; nil when it can't be had.
    static func jpeg(for url: URL, maxSide: Int = 768) async -> Data? {
        guard isWeb(url), let data = await fetch(url), let picture = await SafePictures.shared.decode(data, maxSide: maxSide) else { return nil }
        let rep = NSBitmapImageRep(cgImage: picture.image)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }

    /// The bytes at `url`, if they could be a picture: no cookies, a time limit, and no more than the helper reads.
    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("image/avif,image/webp,image/png,image/jpeg,image/gif,image/svg+xml;q=0.8", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.cookieless.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !data.isEmpty, data.count <= PictureFormat.maxInputBytes else { return nil }
        return data
    }
}

/// A picture in a reply's text: a square tile, the picture filling it, the site it's from along its foot. It draws a
/// soft fill until the picture comes, and asks for it the first time it's drawn: a picture out of sight isn't fetched.
final class AIImageCell: NSTextAttachmentCell {
    nonisolated static let side: CGFloat = 112
    /// Room around each tile, so a row of them stands apart.
    nonisolated static let gap: CGFloat = 3

    let ref: AIImageRef
    private weak var drawnIn: NSView?
    private var drawnFrame = NSRect.zero
    private var token: SignalToken?

    init(_ ref: AIImageRef) {
        self.ref = ref
        super.init(imageCell: nil)
        setAccessibilityLabel(ref.title)
    }

    required init(coder: NSCoder) { fatalError() }

    nonisolated override func cellSize() -> NSSize { NSSize(width: Self.side + Self.gap * 2, height: Self.side + Self.gap * 2) }
    nonisolated override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -Self.gap) }
    override func wantsToTrackMouse() -> Bool { true }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        drawnIn = controlView
        drawnFrame = cellFrame
        let tile = cellFrame.insetBy(dx: Self.gap, dy: Self.gap)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: tile, xRadius: Tokens.Radius.tile, yRadius: Tokens.Radius.tile).addClip()
        if let image = AIImages.image(for: ref.url) {
            // Filling the tile, cut to it from the middle.
            let scale = max(tile.width / max(image.size.width, 1), tile.height / max(image.size.height, 1))
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let place = NSRect(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2, width: size.width, height: size.height)
            image.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
            drawSource(in: tile)
        } else {
            Tokens.Color.fieldFill.setFill()
            tile.fill()
            if token == nil {
                token = AIImages.loaded.observe { [weak self] url in
                    guard let self, url == self.ref.url else { return }
                    self.drawnIn?.setNeedsDisplay(self.drawnFrame)
                }
            }
            AIImages.request(ref.url)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A host as a site's name: without the parts that are only its servers ("thumb.wikimedia.org" is wikimedia.org).
    static func site(_ host: String?) -> String? {
        guard var parts = host?.lowercased().split(separator: ".").map(String.init), parts.count > 2 else { return host }
        let servers: Set<String> = ["www", "m", "thumb", "upload", "images", "img", "static", "cdn", "media", "commons"]
        while parts.count > 2, servers.contains(parts[0]) { parts.removeFirst() }
        return parts.joined(separator: ".")
    }

    /// The site the picture is from, small along its foot over a shade, as claude.ai's results have it.
    private func drawSource(in tile: NSRect) {
        guard let host = Self.site((ref.link ?? ref.url).host()), !host.isEmpty else { return }
        let flipped = drawnIn?.isFlipped ?? true
        let band = NSRect(x: tile.minX, y: flipped ? tile.maxY - 26 : tile.minY, width: tile.width, height: 26)
        NSGradient(starting: NSColor.black.withAlphaComponent(0), ending: NSColor.black.withAlphaComponent(0.55))?
            .draw(in: band, angle: flipped ? 90 : -90)
        let attributes: [NSAttributedString.Key: Any] = [.font: Tokens.Font.small(.medium), .foregroundColor: NSColor.white]
        let text = NSAttributedString(string: host, attributes: attributes)
        let size = text.size()
        let y = flipped ? band.maxY - size.height - 5 : band.minY + 5
        text.draw(with: NSRect(x: band.minX + 6, y: y, width: band.width - 12, height: size.height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

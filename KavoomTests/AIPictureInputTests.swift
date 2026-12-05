import AppKit
import Testing
@testable import Kavoom

/// Pictures given to the chat: what a drop or a paste counts as a picture, how it's read, and how it goes with a
/// question.
@MainActor
struct AIPictureInputTests {
    /// `width`×`height` pixels, the left half see-through and the right half red.
    private func image(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return try #require(context.makeImage())
    }

    private func tiff(width: Int = 40, height: Int = 30) throws -> Data {
        try #require(NSBitmapImageRep(cgImage: try image(width: width, height: height)).tiffRepresentation)
    }

    /// A pasteboard of its own, emptied as the test ends.
    private func pasteboard(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("AIPictureInputTests.\(UUID().uuidString)"))
        board.clearContents()
        fill(board)
        return board
    }

    /// The color at a pixel, as 0...255 red, green, blue.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    /// A picture dragged off a page comes as its pixels with its link beside them: a picture, read as JPEG, its
    /// see-through part on white.
    @Test func aPictureOffAPageIsAPicture() async throws {
        let data = try tiff()
        let board = pasteboard {
            $0.setData(data, forType: .tiff)
            $0.setString("https://de.wikipedia.org/wiki/Datei:Cellarius_ptolemaic_system.jpg", forType: .string)
        }
        defer { board.releaseGlobally() }
        #expect(AIPictureInput.holdsPictures(board))
        let pictures = try #require(await AIPictureInput.take(board, limit: 6)?.value)
        #expect(pictures.count == 1)
        let picture = try #require(pictures.first)
        #expect(picture.jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
        #expect(picture.image.width == 40 && picture.image.height == 30)
        let (r, g, b) = pixel(picture.image, x: 5, y: 15)
        #expect(r > 240 && g > 240 && b > 240)
        let (red, green, _) = pixel(picture.image, x: 35, y: 15)
        #expect(red > 200 && green < 60)
    }

    /// Pixels with words beside them (rich text copied from a document) stay text.
    @Test func pixelsWithWordsStayText() throws {
        let data = try tiff()
        let board = pasteboard {
            $0.setData(data, forType: .tiff)
            $0.setString("A paragraph someone copied", forType: .string)
        }
        defer { board.releaseGlobally() }
        #expect(!AIPictureInput.holdsPictures(board))
        #expect(AIPictureInput.take(board, limit: 6) == nil)
    }

    /// Image files are pictures, at most `maxSide` across; other files aren't, whatever icon comes with them.
    @Test func imageFilesArePicturesOtherFilesArent() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AIPictureInputTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let big = folder.appendingPathComponent("photo.png")
        try #require(NSBitmapImageRep(cgImage: try image(width: 3000, height: 2000)).representation(using: .png, properties: [:])).write(to: big)
        let notes = folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: notes)

        let files = pasteboard { $0.writeObjects([big as NSURL]) }
        defer { files.releaseGlobally() }
        #expect(AIPictureInput.holdsPictures(files))
        let pictures = try #require(await AIPictureInput.take(files, limit: 6)?.value)
        #expect(pictures.count == 1)
        #expect(pictures.first.map { max($0.image.width, $0.image.height) } == AIPictureInput.maxSide)

        let data = try tiff()
        let text = pasteboard {
            $0.writeObjects([notes as NSURL])
            $0.setData(data, forType: .tiff)
        }
        defer { text.releaseGlobally() }
        #expect(!AIPictureInput.holdsPictures(text))
    }

    @Test func anAddressIsOneWordWithAScheme() {
        #expect(AIPictureInput.isAddress("https://example.com/a.jpg"))
        #expect(!AIPictureInput.isAddress("example.com"))
        #expect(!AIPictureInput.isAddress("look at https://example.com"))
    }

    /// A question takes six pictures at most; they go with it, even with no words, and leave the field's row.
    @Test func picturesGoWithTheNextQuestion() async throws {
        // The chat off in settings of its own: the question goes nowhere.
        let suite = "AIPictureInputTests.\(UUID().uuidString)"
        let fresh = try #require(UserDefaults(suiteName: suite))
        let saved = AIChat.defaults
        AIChat.defaults = fresh
        defer { AIChat.defaults = saved; fresh.removePersistentDomain(forName: suite) }
        let conversation = AIConversation()
        let source = try image(width: 20, height: 20)
        conversation.attach((0..<4).compactMap { _ in AIPictureInput.attached(source) })
        conversation.attach((0..<4).compactMap { _ in AIPictureInput.attached(source) })
        #expect(conversation.attached.count == AIPictureInput.maxPerQuestion)
        #expect(conversation.roomForPictures == 0)
        let first = try #require(conversation.attached.first)
        conversation.detach(first.id)
        #expect(conversation.attached.count == AIPictureInput.maxPerQuestion - 1)

        conversation.send("", tab: nil)
        #expect(conversation.attached.isEmpty)
        let question = try #require(conversation.entries.first)
        #expect(question.role == .user)
        #expect(question.pictures.count == AIPictureInput.maxPerQuestion - 1)
        // Sent first, before anything of the page's; with no words of yours, none are added.
        for _ in 0..<100 where conversation.entries.first?.sent == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(conversation.entries.first?.sent == "")
        #expect(conversation.entries.first?.sentImages == question.pictures.map(\.jpeg))
        conversation.clear()
    }
}

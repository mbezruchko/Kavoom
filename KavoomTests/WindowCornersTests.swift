import AppKit
import Testing
@testable import Kavoom

/// When the window has the desktop's picture under its corners (`BrowserWindow.fills`), and which piece of it.
@MainActor
struct WindowCornersTests {
    private let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
    /// The menu bar at the top, the Dock hidden.
    private let visible = NSRect(x: 0, y: 0, width: 2560, height: 1410)

    @Test func aWindowFillingTheScreenUnderTheMenuBarDoes() {
        #expect(BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1410), screen: screen, visible: visible))
        #expect(BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1440), screen: screen, visible: visible))
    }

    @Test func oneWithTheDockOrAGapShowingDoesNot() {
        let overDock = NSRect(x: 0, y: 70, width: 2560, height: 1340)
        #expect(!BrowserWindow.fills(overDock, screen: screen, visible: NSRect(x: 0, y: 70, width: 2560, height: 1340)))
        #expect(!BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2550, height: 1410), screen: screen, visible: visible))
        #expect(!BrowserWindow.fills(NSRect(x: 10, y: 0, width: 2550, height: 1410), screen: screen, visible: visible))
        #expect(!BrowserWindow.fills(NSRect(x: 0, y: 0, width: 2560, height: 1300), screen: screen, visible: visible))
    }

    @Test func aScreenBesideTheMainOneIsMeasuredWhereItStands() {
        let beside = NSRect(x: -1512, y: 200, width: 1512, height: 982), free = NSRect(x: -1512, y: 200, width: 1512, height: 944)
        #expect(BrowserWindow.fills(free, screen: beside, visible: free))
        #expect(!BrowserWindow.fills(free.offsetBy(dx: 0, dy: 20), screen: beside, visible: free))
    }

    /// A picture with each quarter in a color of its own, twice as wide as it's tall.
    private func picture() throws -> URL {
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        for (x, y, color) in [(0, 0, NSColor.red), (200, 0, .green), (0, 100, .blue), (200, 100, .white)] {
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: x, y: y, width: 200, height: 100))
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "corners-\(UUID().uuidString).png")
        let image = try #require(context.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }

    private func colors(_ pieces: [CGImage]) -> [String] {
        pieces.map { piece in
            let color = NSBitmapImageRep(cgImage: piece).colorAt(x: piece.width / 2, y: piece.height / 2)?.usingColorSpace(.sRGB)
            return [color?.redComponent, color?.greenComponent, color?.blueComponent].map { ($0 ?? 0) > 0.6 ? "1" : "0" }.joined()
        }
    }

    @Test func eachCornerHasThePieceOfTheDesktopThatLiesThere() throws {
        let url = try picture()
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = [NSRect(x: 0, y: 0, width: 40, height: 40), NSRect(x: 960, y: 0, width: 40, height: 40), NSRect(x: 0, y: 960, width: 40, height: 40), NSRect(x: 960, y: 960, width: 40, height: 40)]
        // A square screen beside the main one: the picture is cut at the sides to fill it.
        let beside = NSRect(x: -1000, y: 300, width: 1000, height: 1000)
        func pieces(clips: Bool) throws -> [CGImage] {
            let asked = DesktopPicture.Pieces(frames: frames.map { $0.offsetBy(dx: -1000, dy: 300) }, url: url, screen: beside, scale: 2,
                                              scaling: .scaleProportionallyUpOrDown, clips: clips, around: .black, colors: nil)
            return try #require(asked.draw())
        }
        #expect(colors(try pieces(clips: true)) == ["100", "010", "001", "111"])
        #expect(try pieces(clips: true).allSatisfy { $0.width == 80 && $0.height == 80 })
        // Shown whole, it leaves the desktop's own color above and below.
        #expect(colors(try pieces(clips: false)) == ["000", "000", "000", "000"])
    }

    @Test func thePictureFillsFitsOrStretches() {
        let screen = CGSize(width: 1000, height: 1000), wide = CGSize(width: 400, height: 200)
        #expect(DesktopPicture.place(wide, on: screen, scaling: .scaleProportionallyUpOrDown, clips: true) == CGRect(x: -500, y: 0, width: 2000, height: 1000))
        #expect(DesktopPicture.place(wide, on: screen, scaling: .scaleProportionallyUpOrDown, clips: false) == CGRect(x: 0, y: 250, width: 1000, height: 500))
        #expect(DesktopPicture.place(wide, on: screen, scaling: .scaleAxesIndependently, clips: false) == CGRect(origin: .zero, size: screen))
        #expect(DesktopPicture.place(wide, on: screen, scaling: .scaleNone, clips: false) == nil)
    }

    @Test func aPictureKavoomWouldHaveToAskForIsLeftAlone() {
        func can(_ path: String, _ allowed: String? = nil) -> Bool { DesktopPicture.canRead(URL(fileURLWithPath: path), home: "/Users/nobody", allowed: { $0 == allowed }) }
        #expect(can("/Users/nobody/Pictures/hills.jpg"))
        #expect(!can("/Users/nobody/Downloads/hills.jpg"))
        #expect(can("/Users/nobody/Downloads/hills.jpg", "Downloads"))
        #expect(!can("/Users/nobody/Documents/hills.jpg", "Downloads"))
        // macOS's own, and what it shows for one that isn't a file.
        #expect(!can("/System/Library/CoreServices/DefaultDesktop.heic"))
        #expect(!can("/Volumes/Photos/hills.jpg"))
    }

    @Test func fillingTheScreenTheWindowHasNoLineRoundIt() throws {
        let screen = try #require(NSScreen.main)
        let filling = NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: screen.visibleFrame.maxY - screen.frame.minY)
        // As Kavoom starts: made at the frame it was left with, and nothing moves it after.
        let window = BrowserWindow(contentRect: filling)
        #expect(!window.hasShadow)
        // Its corners are as round as ever.
        #expect(PageCardView.attachedRadius(in: window) > 0)
        window.setFrame(filling.insetBy(dx: 40, dy: 40), display: false)
        #expect(window.hasShadow)
        window.setFrame(filling, display: false)
        #expect(!window.hasShadow)
        // Out of sight there's nothing under it.
        #expect(window.debugBacking.isEmpty)
    }

    @Test func withNoPictureToTellTheBottomTwoAreClosedAllTheSame() throws {
        DesktopPicture.debugUnreadable = true
        defer { DesktopPicture.debugUnreadable = false }
        let window = BrowserWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 600))
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }
        window.debugFills = true
        let panels = window.debugBacking
        #expect(panels.map(\.frame) == [NSRect(x: 200, y: 200, width: 40, height: 40), NSRect(x: 1060, y: 200, width: 40, height: 40)])
        #expect(panels.allSatisfy { $0.isOpaque && $0.backgroundColor == .black && $0.parent === window })
        // They go before the window is anywhere else.
        window.debugFills = false
        #expect(window.debugBacking.isEmpty && panels.allSatisfy { $0.parent == nil && !$0.isVisible })
    }

    @Test func underTheMenuBarThePiecesAreAsDarkAsTheDesktopThere() throws {
        let url = try picture()
        defer { try? FileManager.default.removeItem(at: url) }
        let window = NSRect(x: 0, y: 0, width: 1000, height: 970), frames = CornerBacking.frames(for: window, underMenuBar: true)
        // Over each top corner, where the window curves away, a strip of the point above it.
        #expect(frames.count == 6 && frames[4] == NSRect(x: 0, y: 970, width: 18, height: 1) && frames[5] == NSRect(x: 982, y: 970, width: 18, height: 1))
        #expect(CornerBacking.frames(for: window, underMenuBar: false).count == 4)
        let asked = DesktopPicture.Pieces(frames: frames, url: url, screen: NSRect(x: 0, y: 0, width: 1000, height: 1000), scale: 2,
                                          scaling: .scaleProportionallyUpOrDown, clips: true, around: .black, colors: CGColorSpace(name: CGColorSpace.sRGB), bar: 970)
        let pieces = try #require(asked.draw())
        func white(_ piece: CGImage, _ y: Int) -> CGFloat { NSBitmapImageRep(cgImage: piece).colorAt(x: piece.width / 2, y: y)?.greenComponent ?? 0 }
        // The top right corner of the picture is white, the bottom right one green.
        #expect(abs(white(pieces[3], 0) - 0.76) < 0.02 && abs(white(pieces[3], 79) - 0.9) < 0.02)
        #expect(abs(white(pieces[5], 0) - 0.76) < 0.02)
        #expect(white(pieces[1], 40) > 0.98)
    }
}

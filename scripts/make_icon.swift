import AppKit
// Mn's icon: manganese's cell from the periodic table on a paper tile. The same geometry as `Brand` and
// `WordmarkView` (a 100 × 100 grid, y up): a rounded frame, "25" at the top left, "Mn" in the middle. Flat, no
// gradients or shadows; macOS adds its own depth.
//
//   swift scripts/make_icon.swift Mn/Resources/Assets.xcassets/AppIcon.appiconset
let size: CGFloat = 1024

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

let paper = color(0xF3F0EA)
let ink = color(0x24211D)
let permanganate = color(0x6B3E9B)

/// Apple's continuous-corner tile is a superellipse, not a rounded rectangle.
func squircle(_ rect: NSRect, exponent n: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let a = rect.width / 2, b = rect.height / 2
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let point = NSPoint(x: rect.midX + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n),
                            y: rect.midY + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n))
        i == 0 ? path.move(to: point) : path.line(to: point)
    }
    path.close()
    return path
}

/// `text` as glyph outlines on the 100 grid, moved to where `place` puts its bounds.
func lettering(_ text: String, size: CGFloat, weight: NSFont.Weight, place: (CGRect) -> CGPoint) -> CGPath {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
    let glyphs = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        var ids = [CGGlyph](repeating: 0, count: count), origins = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &ids)
        CTRunGetPositions(run, CFRange(location: 0, length: count), &origins)
        let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        for (glyph, origin) in zip(ids, origins) {
            guard let outline = CTFontCreatePathForGlyph(runFont, glyph, nil) else { continue }
            glyphs.addPath(outline, transform: CGAffineTransform(translationX: origin.x, y: origin.y))
        }
    }
    let offset = place(glyphs.boundingBoxOfPath)
    var move = CGAffineTransform(translationX: offset.x, y: offset.y)
    return glyphs.copy(using: &move) ?? glyphs
}

let number = lettering("25", size: 19, weight: .medium) { b in CGPoint(x: 15 - b.minX, y: 85 - b.maxY) }
let symbol = lettering("Mn", size: 46, weight: .semibold) { b in CGPoint(x: 50 - b.midX, y: 40 - b.midY) }

let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    // The standard macOS icon grid: an 824pt tile centered on the 1024pt canvas.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    paper.setFill()
    squircle(tile).fill()

    guard let context = NSGraphicsContext.current?.cgContext else { return false }
    let cell: CGFloat = 600, scale = cell / 100
    context.translateBy(x: (size - cell) / 2, y: (size - cell) / 2)
    context.scaleBy(x: scale, y: scale)

    let weight: CGFloat = 6
    let frame = CGRect(x: 0, y: 0, width: 100, height: 100).insetBy(dx: weight / 2, dy: weight / 2)
    context.addPath(CGPath(roundedRect: frame, cornerWidth: 0.2 * (100 - weight), cornerHeight: 0.2 * (100 - weight), transform: nil))
    context.setStrokeColor(ink.cgColor)
    context.setLineWidth(weight)
    context.strokePath()

    context.addPath(symbol)
    context.setFillColor(ink.cgColor)
    context.fillPath()
    context.addPath(number)
    context.setFillColor(permanganate.cgColor)
    context.fillPath()
    return true
}

let out = CommandLine.arguments[1]
for px in [16, 32, 64, 128, 256, 512, 1024] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(px).png"))
}

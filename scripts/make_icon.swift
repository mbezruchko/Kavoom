import AppKit
// Flattens Kavoom/Resources/AppIcon.icon (Icon Composer's format: the Liquid Glass layers Xcode compiles for macOS 26)
// into Kavoom/Resources/AppIcon.icns, every size up to 1024, for macOS 15: the icon as macOS 26 draws it in the default
// style. Run it after changing the icon (in Icon Composer, or its SVG layers):
//
//   swift scripts/make_icon.swift [preview folder]
//
// With a folder, it also writes a 1024 picture of each icon style there (default, dark, clear, tinted).

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let previews = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
let work = FileManager.default.temporaryDirectory.appendingPathComponent("kavoom-icon-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: work) }

func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    try! process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) failed") }
}

// The system draws an app's icon, not an .icon file: a throwaway app around the compiled icon (with something to run,
// or it gets the "can't open" badge), under a name of its own so no cached icon stands in.
let app = work.appendingPathComponent("Icon.app/Contents")
try FileManager.default.createDirectory(at: app.appendingPathComponent("Resources"), withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("MacOS/Icon").path)
run("/usr/bin/xcrun", ["actool", root.appendingPathComponent("Kavoom/Resources/AppIcon.icon").path,
                       "--compile", app.appendingPathComponent("Resources").path, "--platform", "macosx",
                       "--minimum-deployment-target", "15.4", "--app-icon", "AppIcon", "--target-device", "mac",
                       "--output-partial-info-plist", work.appendingPathComponent("partial.plist").path])
let info: NSDictionary = ["CFBundleIdentifier": "com.mbezruchko.icon.\(UUID().uuidString)", "CFBundleExecutable": "Icon",
                          "CFBundlePackageType": "APPL", "CFBundleIconName": "AppIcon", "CFBundleIconFile": "AppIcon"]
info.write(to: app.appendingPathComponent("Info.plist"), atomically: true)

func icon(style: String) -> NSImage {
    UserDefaults.standard.setVolatileDomain(["AppleIconAppearanceTheme": style], forName: UserDefaults.argumentDomain)
    return NSWorkspace.shared.icon(forFile: app.deletingLastPathComponent().path)
}

/// At 2x the bitmap says so (its size in points): drawn at 1024 points, the icon has nothing that big to show.
func render(_ image: NSImage, _ points: Int, scale: Int, dark: Bool = false) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: points * scale, pixelsHigh: points * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: points, height: points)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        image.draw(in: NSRect(x: 0, y: 0, width: points, height: points))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

// The default style (light, in color), whatever this Mac's icon style is.
let standard = icon(style: "RegularLight")
let iconset = work.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try render(standard, points, scale: 1).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(standard, points, scale: 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Kavoom/Resources/AppIcon.icns").path])
print("wrote Kavoom/Resources/AppIcon.icns")

if let previews {
    try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
    for (name, style, dark) in [("default", "RegularLight", false), ("dark", "RegularDark", true),
                                ("clear", "ClearDark", true), ("tinted", "TintedDark", true)] {
        try render(icon(style: style), 512, scale: 2, dark: dark).write(to: previews.appendingPathComponent("icon-\(name).png"))
    }
    print("wrote previews to \(previews.path)")
}

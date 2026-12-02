import AppKit
import Testing
@testable import Mn

/// The welcome window is clear Liquid Glass where the Mac has it and its settings let it show, with the icon's green,
/// its roaming lights and its grain laid over the glass as before; solid otherwise, exactly as it was.
@MainActor
struct WelcomeGlassTests {
    /// The welcome's own window with only the backdrop in it, laid out at the welcome's size.
    private func window(with backdrop: WelcomeBackdrop) -> NSWindow {
        let size = NSSize(width: 1000, height: 660)
        let window = WelcomeWindowController.makeWindow(size: size)
        backdrop.frame = NSRect(origin: .zero, size: size)
        backdrop.autoresizingMask = [.width, .height]
        window.contentView = backdrop
        backdrop.layoutSubtreeIfNeeded()
        return window
    }

    @Test func glassOnlyWhereTheMacLetsItShow() {
        #expect(WelcomeBackdrop.wantsGlass(hasGlass: true, isOpaque: false, lowPower: false))
        // Before macOS 26, with Reduce Transparency or Increase Contrast, and in Low Power Mode: solid.
        #expect(!WelcomeBackdrop.wantsGlass(hasGlass: false, isOpaque: false, lowPower: false))
        #expect(!WelcomeBackdrop.wantsGlass(hasGlass: true, isOpaque: true, lowPower: false))
        #expect(!WelcomeBackdrop.wantsGlass(hasGlass: true, isOpaque: false, lowPower: true))
    }

    @Test func increaseContrastKeepsItSolid() {
        let saved = Tokens.Contrast.debugOverride
        defer { Tokens.Contrast.debugOverride = saved }
        Tokens.Contrast.debugOverride = true
        #expect(!WelcomeBackdrop.wantsGlass())
        #expect(!WelcomeBackdrop().showsGlass)
    }

    @Test func followsTheMacsSettingsOfTheMoment() {
        #expect(WelcomeBackdrop().showsGlass == WelcomeBackdrop.wantsGlass())
    }

    @Test func clearGlassUnderTheGreen() throws {
        guard #available(macOS 26.0, *) else { return }
        let backdrop = WelcomeBackdrop(glassAllowed: { true })
        let window = window(with: backdrop)
        defer { window.close() }
        #expect(backdrop.showsGlass)
        let glass = try #require(backdrop.glass as? NSGlassEffectView)
        #expect(glass.style == .clear)
        #expect(!glass.isHidden)
        #expect(glass.frame == backdrop.bounds)
        // Under the green, which lies over it.
        let below = try #require(backdrop.subviews.firstIndex(of: glass))
        let above = try #require(backdrop.subviews.firstIndex(of: backdrop.surface))
        #expect(below < above)
        #expect(backdrop.surface.frame == backdrop.bounds)
        // The window shows what's behind it.
        #expect(!window.isOpaque)
        #expect(window.backgroundColor.alphaComponent == 0)
    }

    @Test func solidWithoutGlass() {
        let backdrop = WelcomeBackdrop(glassAllowed: { false })
        let window = window(with: backdrop)
        defer { window.close() }
        #expect(!backdrop.showsGlass)
        #expect(backdrop.glass == nil)
        #expect(window.isOpaque)
        #expect(window.backgroundColor == WelcomeBackdrop.solidBackground)
        #expect(backdrop.surface.cover == 1)
        // The green whole, as it always was.
        let base = backdrop.surface.debugLayers.base
        #expect((base.colors as? [CGColor])?.map(\.alpha) == [1, 1, 1])
    }

    /// Reduce Transparency, Increase Contrast or Low Power Mode turned on while the welcome is up: solid at once, the
    /// window opaque again; turned off, the glass comes back.
    @Test func followsASettingChangedWhileOpen() throws {
        guard #available(macOS 26.0, *) else { return }
        var allowed = true
        let backdrop = WelcomeBackdrop(glassAllowed: { allowed })
        let window = window(with: backdrop)
        defer { window.close() }
        let glass = try #require(backdrop.glass)
        allowed = false
        backdrop.viewDidChangeEffectiveAppearance()
        #expect(glass.isHidden)
        #expect(window.isOpaque)
        #expect(backdrop.surface.cover == 1)
        allowed = true
        NotificationCenter.default.post(name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        #expect(!glass.isHidden)
        #expect(!window.isOpaque)
        #expect(backdrop.glass === glass)
    }

    /// Over glass the green keeps its gradient, only thinner: thick enough that the mint words still read at 5:1 over
    /// a white desktop, thin enough that the desktop comes through.
    @Test func theGreenLiesOverTheGlassAsAWash() throws {
        guard #available(macOS 26.0, *) else { return }
        let backdrop = WelcomeBackdrop(glassAllowed: { true })
        let window = window(with: backdrop)
        defer { window.close() }
        let cover = backdrop.surface.cover
        #expect(cover == WelcomeBackdrop.cover(in: backdrop.effectiveAppearance))
        #expect(cover > 0.6 && cover < 0.9)
        let middle = try #require(Brand.iconTile[1].usingColorSpace(.sRGB))
        let overWhite = NSColor(srgbRed: 1 + (middle.redComponent - 1) * cover, green: 1 + (middle.greenComponent - 1) * cover,
                                blue: 1 + (middle.blueComponent - 1) * cover, alpha: 1)
        #expect(Brand.contrast(Brand.mint, overWhite) >= ClearGlass.contrast)
        let surface = backdrop.surface
        #expect(surface.litLikeIcon)
        #expect(surface.fixedTheme == Brand.Theme.icon)
        let layers = surface.debugLayers
        let colors = try #require(layers.base.colors as? [CGColor])
        #expect(colors.count == Brand.iconTile.count)
        for (drawn, tile) in zip(colors, Brand.iconTile) {
            #expect(abs(drawn.alpha - cover) < 0.001)
            let solid = try #require(tile.cgColor.components), thin = try #require(drawn.components)
            #expect(zip(solid.prefix(3), thin.prefix(3)).allSatisfy { abs($0 - $1) < 0.001 })
        }
        // The lights and the grain as they were, on top of the wash.
        #expect(layers.lights.count == 4)
        #expect(layers.lights.allSatisfy { !$0.isHidden })
        #expect(layers.grain.superlayer === surface.layer)
        #expect(layers.grain.opacity > 0)
    }

    /// The lights still roam, breathe and pulse, and the gradient still sways, with the glass under them.
    @Test func theLightsStillMoveOverTheGlass() {
        guard #available(macOS 26.0, *), !Tokens.Motion.reduceMotion else { return }
        let backdrop = WelcomeBackdrop(glassAllowed: { true })
        let window = window(with: backdrop)
        defer { window.close() }
        let surface = backdrop.surface
        surface.debugOnScreen = true
        let layers = surface.debugLayers
        for light in layers.lights {
            #expect(light.animation(forKey: "drift.travel") != nil)
            #expect(light.animation(forKey: "drift.breath") != nil)
            #expect(light.animation(forKey: "drift.pulse") != nil)
        }
        #expect(layers.base.animation(forKey: "drift.start") != nil)
        #expect(layers.base.animation(forKey: "drift.end") != nil)
        // Turning solid leaves them moving.
        backdrop.surface.cover = 1
        #expect(layers.lights.allSatisfy { $0.animation(forKey: "drift.travel") != nil })
    }
}

import AppKit
import Testing
@testable import Kavoom

/// Page loading as light round the address field (`LoadingGlow`): its motion (`GlowMotion`) and what the shader is
/// told (`GlowDrawer.uniforms`).
struct LoadingGlowTests {
    /// A loop ends where it starts: the white light has gone round twice, everything else is as it was.
    @Test func theLoopHasNoSeam() {
        let start = GlowMotion.look(at: 0), end = GlowMotion.look(at: GlowMotion.frames - 0.001)
        func near(_ a: Double, _ b: Double, _ within: Double = 0.002) -> Bool {
            let d = abs(a - b)
            return min(d, 1 - d) < within
        }
        #expect(near(start.white.at, end.white.at))
        #expect(near(start.colored.at, end.colored.at))
        #expect(abs(start.bright - end.bright) < 0.01)
        #expect(abs(start.tint - end.tint) < 0.01)
        // Any frame, past a loop or before one, is the same frame of the loop.
        #expect(GlowMotion.look(at: 40) == GlowMotion.look(at: 40 + GlowMotion.frames))
    }

    /// The light only ever goes forward, and its speed changes gently: no jerk, and no whip round the field's ends.
    @Test func theLightMovesWithoutJerks() {
        var speeds: [Double] = []
        var last = GlowMotion.look(at: 0).white.at
        for step in 1...Int(GlowMotion.frames) * 4 {
            let place = GlowMotion.look(at: Double(step) / 4).white.at
            var moved = place - last
            if moved < -0.5 { moved += 1 }
            #expect(moved >= 0, "at frame \(Double(step) / 4)")
            speeds.append(moved)
            last = place
        }
        let fastest = speeds.max() ?? 1
        let jerk = zip(speeds, speeds.dropFirst()).map { abs($1 - $0) }.max() ?? 0
        #expect(jerk < fastest * 0.03)
        // Two laps a loop.
        #expect(abs(speeds.reduce(0, +) - 2) < 0.01)
    }

    /// A load comes in with the white light at the field's leading end, the colored one ahead of it, and runs along
    /// the top from there, left to right. In the hold the colored light has gone into the white, and the white is the
    /// long bright one.
    @Test func itStartsAtTheLeadingEndAndRunsAlongTheTop() {
        let start = GlowMotion.look(at: GlowMotion.hoverStart)
        #expect(abs(start.white.at - 0.75) < 0.001)
        #expect(start.colored.at > start.white.at || start.colored.at < 0.25)
        #expect(start.bright < 0.1)
        #expect(start.tint == 1)
        // A second and a half later (a load's length) it's along the top, past the left end.
        let later = GlowMotion.look(at: GlowMotion.hoverStart + 1.5 * GlowMotion.frames / GlowMotion.loop)
        #expect(later.white.at > 0.8 || later.white.at < 0.25)
        let hold = GlowMotion.look(at: 120)
        #expect(hold.tint == 0)
        #expect(hold.bright == 1)
    }

    /// The chat field's moment of light goes once round, in from the leading end along the top, starting and ending at
    /// rest: no jerk at either end, and always forward.
    @Test func aSweepGoesOnceRoundSmoothly() {
        let start = GlowMotion.sweep(at: 0), end = GlowMotion.sweep(at: 1)
        #expect(abs(start.white.at - 0.75) < 0.001 && abs(end.white.at - 0.75) < 0.001)
        var last = start.white.at, total = 0.0, steps: [Double] = []
        for i in 1...200 {
            let at = GlowMotion.sweep(at: Double(i) / 200).white.at
            var moved = at - last
            if moved < -0.5 { moved += 1 }
            #expect(moved >= 0)
            steps.append(moved)
            total += moved
            last = at
        }
        #expect(abs(total - 1) < 0.001)
        // Eased: the first and last steps are tiny next to the middle's.
        #expect(steps.first! < steps[100] * 0.01 && steps.last! < steps[100] * 0.01)
        // Its color a little ahead, paling as it goes.
        #expect(GlowMotion.sweep(at: 0.5).colored.at > GlowMotion.sweep(at: 0.5).white.at)
        #expect(end.tint < start.tint)
    }

    /// A faster light is a little longer and a little dimmer, never gone.
    @Test func aFasterLightStreaksALittle() {
        let looks = stride(from: 0.0, to: GlowMotion.frames, by: 1).map(GlowMotion.look)
        let units = looks.map(\.white.unit), gains = looks.map(\.white.gain)
        #expect(units.max()! < units.min()! * 1.5)
        #expect(gains.min()! > 0.85)
    }

    /// The shader is told the field's own edge, in pixels: straight halves, corners, the whole way round, and lights
    /// as long as they are on the measured button for a field that long.
    @Test func theShaderIsToldTheFieldsEdge() {
        let shape = GlowDrawer.Shape(width: 500, height: 60, radius: 16, ring: 2, drawable: SIMD2(528, 88))
        let look = GlowMotion.look(at: 0)
        let u = GlowDrawer.uniforms(shape, .onDark, look)
        #expect(u[0] == 528 && u[1] == 88)
        #expect(u[2] == 250 - 16 && u[3] == 30 - 16 && u[4] == 16)
        let perimeter = 4 * (250 - 16) + 4 * (30 - 16) + 2 * Float.pi * 16
        #expect(abs(u[5] - perimeter) < 0.01)
        #expect(abs(u[10] - Float(look.white.at) * perimeter) < 0.01)
        #expect(abs(u[11] - Float(look.white.unit) * perimeter) < 0.01)
        // At rest the white light is the one at rest, and the colored one shows whole.
        #expect(u[13] == 0 && u[12] > 0.9 && u[16] > 0.9)
        // A radius past half the height is held to it: a capsule.
        let capsule = GlowDrawer.uniforms(GlowDrawer.Shape(width: 200, height: 30, radius: 40, ring: 1, drawable: SIMD2(210, 40)), .onLight, look)
        #expect(capsule[4] == 15 && capsule[3] == 0)
        // The palette goes along: painted, with less haze, on a light field.
        #expect(capsule[26] == 1 && u[26] == 0)
        #expect(capsule[28] < u[28])
    }

    /// Light only where it can be seen: a field in no window, or a hidden one, leaves the load to the line.
    @Test @MainActor func aFieldOutOfSightLeavesItToTheLine() {
        let field = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        #expect(!LoadingGlow.shows(on: field))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.addSubview(field)
        field.isHidden = true
        #expect(!LoadingGlow.shows(on: field))
    }

    /// The haze reaches past the field's edge, and the ring keeps a whole point at least.
    @Test func theHazeHasRoom() {
        #expect(LoadingGlow.ringWidth(height: 10) == 1)
        let ring = LoadingGlow.ringWidth(height: 30)
        #expect(LoadingGlow.margin(height: 30) >= ring * 0.25 + ring * GlowMotion.hazeBlur * 3)
    }
}

/// The light in the space's color (`GlowPalette.of`).
struct LoadingGlowColorTests {
    @Test func theLightTakesTheSpacesHue() {
        let red = GlowPalette.of(accent: SIMD3(0.95, 0.35, 0.35), dark: true)
        #expect(red.magenta.x > red.magenta.y + 0.3 && red.magenta.x > red.magenta.z + 0.3)
        // The lead-in a little round the wheel: from red toward magenta.
        #expect(red.blue.z > red.blue.y)
        // On a dark field the core is no white lamp but a pale, dim shade of the space's color, adding up as light.
        #expect(red.cover == 0)
        #expect(red.core.x > red.core.y && red.core.x > red.core.z && red.core.y > 0.3)
        #expect(max(red.core.x, red.core.y, red.core.z) < 0.8)
        let green = GlowPalette.of(accent: SIMD3(0.3, 0.8, 0.45), dark: true)
        #expect(green.magenta.y > green.magenta.x && green.magenta.y > green.magenta.z)
    }

    @Test func onALightFieldTheCoreIsADeepShadeOfIt() {
        let blue = GlowPalette.of(accent: SIMD3(0.15, 0.35, 0.8), dark: false)
        #expect(blue.cover == 1)
        #expect(max(blue.core.x, blue.core.y, blue.core.z) < 0.5)
        #expect(blue.core.z > blue.core.x)
    }

    @Test func aGraySpacesLightStaysNearWhite() {
        let gray = GlowPalette.of(accent: SIMD3(0.6, 0.6, 0.62), dark: true)
        #expect(max(gray.magenta.x, gray.magenta.y, gray.magenta.z) - min(gray.magenta.x, gray.magenta.y, gray.magenta.z) < 0.12)
    }

    @Test func hueAndBackAgain() {
        for color in [SIMD3<Float>(1, 0, 0), SIMD3(0.2, 0.6, 0.9), SIMD3(0.9, 0.8, 0.1), SIMD3(0.5, 0.1, 0.7)] {
            let (hue, saturation) = GlowPalette.hueAndSaturation(color)
            let back = GlowPalette.rgb(hue: hue, saturation: saturation, brightness: max(color.x, color.y, color.z))
            #expect(abs(back.x - color.x) < 0.001 && abs(back.y - color.y) < 0.001 && abs(back.z - color.z) < 0.001, "\(color)")
        }
    }
}

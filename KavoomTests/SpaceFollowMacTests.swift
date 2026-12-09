import AppKit
import Testing
@testable import Kavoom

/// Follow Mac (space editor): a color with a shade of its own that still goes light and dark with the Mac.
struct SpaceFollowMacTests {
    /// PERSONAL as the user has it: a blue at a deep shade, window dark.
    private func deepBlue() -> SpaceInfo {
        var space = SpaceInfo(name: "PERSONAL", color: .graphite)
        space.hue = 0.62
        space.brightness = 0.76
        space.appearance = "dark"
        return space
    }

    private func resolved(_ color: NSColor, _ name: NSAppearance.Name) -> NSColor {
        var result = color
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance { result = color.usingColorSpace(.sRGB) ?? color }
        return result
    }

    private func luminance(_ color: NSColor) -> CGFloat { 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent }

    @Test func aFixedShadeStaysTheSameInBothLooks() {
        let space = deepBlue()
        #expect(space.follows == false)
        #expect(resolved(space.background, .aqua) == resolved(space.background, .darkAqua))
        #expect(space.readableAppearance == "dark")
    }

    @Test func followingGivesTheWindowTheMacsLookAndALighterShadeByDay() {
        var space = deepBlue()
        space.startFollowing()
        #expect(space.follows)
        #expect(space.readableAppearance == nil)
        #expect(space.appearance == nil)
        let day = resolved(space.background, .aqua), night = resolved(space.background, .darkAqua)
        #expect(luminance(day) > luminance(night))
        // The dark look keeps the shade the user chose.
        #expect(space.depth(dark: true) == space.brightness)
    }

    @Test func bothLooksStayReadable() {
        for (hue, depth) in [(0.62, 0.76), (0.15, 0.5), (0.9, 0.2), (0.35, 0.95)] {
            var space = SpaceInfo(name: "x", color: .graphite)
            space.hue = hue
            space.brightness = depth
            space.hue2 = hue + 0.2
            space.brightness2 = min(depth + 0.1, 1)
            space.startFollowing()
            let dark = space.readableLook(first: space.depth(dark: true)!, second: space.depth2(dark: true))
            let light = space.readableLook(first: space.depth(dark: false)!, second: space.depth2(dark: false))
            #expect(dark == "dark")
            #expect(light == "light")
        }
    }

    @Test func settingAShadeChangesOnlyTheLooksOwn() {
        var space = deepBlue()
        space.startFollowing()
        let dark = space.depth(dark: true)
        space.setShade(0.3, second: false, dark: false)
        space.makeFollowReadable()
        #expect(space.depth(dark: true) == dark)
        #expect(space.depth(dark: false) != 1 - 0.76)
    }

    @Test func turningItOffKeepsTheShadeOfTheLookItWasIn() {
        var space = deepBlue()
        space.startFollowing()
        let light = space.depth(dark: false)
        space.stopFollowing(dark: false)
        #expect(space.follows == false)
        #expect(space.brightness == light)
        #expect(space.lightDepth == nil)
        #expect(space.readableAppearance == "light")
    }

    @Test func itSurvivesSavingAndProfilesAndDefaultColors() throws {
        var space = deepBlue()
        space.startFollowing()
        let again = try JSONDecoder().decode(SpaceInfo.self, from: JSONEncoder().encode(space))
        #expect(again.followsMac == true && again.lightDepth == space.lightDepth)
        var other = SpaceInfo(name: "y", color: .sky)
        ProfileLook(space).apply(to: &other)
        #expect(other.followsMac == true && other.lightDepth == space.lightDepth)
        #expect(space.withDefaultColors(.sky).followsMac == nil)
    }

    @Test func savedSpacesWithoutTheFieldsStayFixed() throws {
        let old = #"{"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","name":"A","color":"graphite","bookmarks":[],"hue":0.62,"brightness":0.76,"appearance":"dark"}"#
        let space = try JSONDecoder().decode(SpaceInfo.self, from: Data(old.utf8))
        #expect(space.follows == false)
        #expect(space.readableAppearance == "dark")
    }
}

import AppKit
import Testing
@testable import Kavoom

/// Which profiles there are and which space is on which, as Profiles.json keeps it.
@MainActor
struct ProfileDirectoryTests {
    private let work = UUID(), play = UUID(), study = UUID()

    @Test func aNewDirectoryHasOnlyTheFirstProfile() {
        let directory = ProfileDirectory()
        #expect(directory.all.map(\.id) == [Profile.defaultID])
        #expect(directory.all[0].isDefault && directory.all[0].name == nil)
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
    }

    @Test func aSpaceGoesOnAProfileAndBack() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        directory.assign(space: work, to: crypto.id)
        #expect(directory.profileID(ofSpace: work) == crypto.id)
        #expect(directory.profileID(ofSpace: play) == Profile.defaultID)
        directory.assign(space: work, to: Profile.defaultID)
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
        #expect(directory.assignments.isEmpty)
    }

    @Test func aSpaceCantGoOnAProfileThatIsntThere() {
        var directory = ProfileDirectory()
        directory.assign(space: work, to: UUID())
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
        #expect(directory.assignments.isEmpty)
    }

    @Test func removingAProfileMovesItsSpacesAndNotesItForErasing() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto"), school = directory.add(name: "School")
        directory.assign(space: work, to: crypto.id)
        directory.assign(space: play, to: crypto.id)
        directory.assign(space: study, to: school.id)
        #expect(Set(directory.remove(crypto.id)) == [work, play])
        #expect(directory.all.map(\.id) == [Profile.defaultID, school.id])
        #expect(directory.deleting.map(\.id) == [crypto.id])
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
        #expect(directory.profileID(ofSpace: study) == school.id)
        directory.finishedDeleting(crypto.id)
        #expect(directory.deleting.isEmpty)
    }

    @Test func theFirstProfileCantBeRemovedButCanBeNamed() {
        var directory = ProfileDirectory()
        #expect(directory.remove(Profile.defaultID).isEmpty)
        #expect(directory.all.count == 1 && directory.deleting.isEmpty)
        directory.update(Profile.defaultID, name: "Home", color: .sage)
        #expect(directory.all[0].name == "Home" && directory.all[0].color == .sage && directory.all[0].isDefault)
    }

    @Test func undoPutsSpacesBackButNotARemovedProfile() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto"), school = directory.add(name: "School")
        directory.assign(space: work, to: crypto.id)
        directory.assign(space: study, to: school.id)
        let before = directory.assignments
        directory.assign(space: study, to: Profile.defaultID)
        directory.remove(crypto.id)
        directory.restore(assignments: before)
        #expect(directory.profileID(ofSpace: study) == school.id)
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
    }

    @Test func spacesThatAreGoneAreForgottenOnlyWhenAsked() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        directory.assign(space: work, to: crypto.id)
        directory.assign(space: play, to: crypto.id)
        directory.prune(keeping: [work], favorites: [])
        #expect(directory.assignments.spaces.keys.sorted() == [work.uuidString])
    }

    @Test func aFavoriteIsTheFirstProfilesUntilItsGivenToAnother() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        #expect(directory.profileID(ofFavorite: work) == Profile.defaultID)
        directory.assign(favorite: work, to: crypto.id)
        #expect(directory.profileID(ofFavorite: work) == crypto.id)
        // A space and a favorite are told apart, whatever their ids.
        #expect(directory.profileID(ofSpace: work) == Profile.defaultID)
        directory.assign(favorite: work, to: Profile.defaultID)
        #expect(directory.assignments.isEmpty)
    }

    @Test func aRemovedProfilesFavoritesArentKeptAndUndoDoesntBringThemBack() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto"), school = directory.add(name: "School")
        directory.assign(favorite: work, to: crypto.id)
        directory.assign(favorite: study, to: school.id)
        let before = directory.assignments
        directory.remove(crypto.id)
        #expect(directory.assignments.favorites == [study.uuidString: school.id])
        directory.restore(assignments: before)
        #expect(directory.profileID(ofFavorite: work) == Profile.defaultID)
        #expect(directory.profileID(ofFavorite: study) == school.id)
    }

    @Test func favoritesThatAreGoneAreForgottenOnlyWhenAsked() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        directory.assign(favorite: work, to: crypto.id)
        directory.assign(favorite: play, to: crypto.id)
        directory.prune(keeping: [], favorites: [play])
        #expect(directory.assignments.favorites.keys.sorted() == [play.uuidString])
    }

    @Test func storesWithNoProfileAreOrphansButOnesBeingRemovedArent() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto"), school = directory.add(name: "School")
        directory.remove(school.id)
        let stray = UUID()
        #expect(directory.orphans(amongStores: [crypto.id, school.id, stray]) == [stray])
    }

    /// Data under an ID that's no profile's can be written down for erasing; a profile's own, the first's above
    /// all, never can.
    @Test func onlyWhatIsNoProfilesCanBeMarkedForErasing() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        let stray = UUID()
        directory.markForErasing(Profile.defaultID)
        directory.markForErasing(crypto.id)
        #expect(directory.deleting.isEmpty)
        directory.markForErasing(stray)
        directory.markForErasing(stray)
        #expect(directory.deleting.map(\.id) == [stray])
        #expect(directory.all.map(\.id) == [Profile.defaultID, crypto.id])
    }

    @Test func whatIsOnDiskIsListedOnceAndNeverTheFirstProfiles() {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto")
        let stray = UUID()
        // A store and a folder under the same ID are one thing to ask about.
        #expect(directory.orphans(amongStores: [stray, crypto.id, Profile.defaultID, stray]) == [stray])
    }

    @Test func itSurvivesTheFile() throws {
        var directory = ProfileDirectory()
        let crypto = directory.add(name: "Crypto", color: .mint)
        directory.update(Profile.defaultID, name: "Home", color: nil)
        directory.assign(space: work, to: crypto.id)
        directory.assign(favorite: play, to: crypto.id)
        directory.remove(directory.add(name: "Gone").id)
        let read = try JSONDecoder().decode(ProfileDirectory.self, from: JSONEncoder().encode(directory))
        #expect(read == directory)
    }

    /// A file that lists the first profile as being removed (damaged, or edited by hand) is read without it: what
    /// finishes removals would otherwise erase the first profile's passwords and extensions.
    @Test func theFirstProfileIsNeverReadAsBeingRemoved() throws {
        let json = #"{"deleting":[{"id":"\#(Profile.defaultID.uuidString)","name":"Oops"},{"id":"\#(work.uuidString)","name":"Gone"}]}"#
        let read = try JSONDecoder().decode(ProfileDirectory.self, from: Data(json.utf8))
        #expect(read.deleting.map(\.id) == [work])
    }

    @Test func aFileThatLeavesThingsOutStillReads() throws {
        let empty = try JSONDecoder().decode(ProfileDirectory.self, from: Data("{}".utf8))
        #expect(empty == ProfileDirectory())
        let id = UUID()
        let partial = try JSONDecoder().decode(ProfileDirectory.self, from: Data(#"{"others":[{"id":"\#(id.uuidString)","name":"Crypto"}]}"#.utf8))
        #expect(partial.all.map(\.id) == [Profile.defaultID, id] && partial.all[1].name == "Crypto")
    }

    @Test func theFirstProfileIsNeverListedTwice() throws {
        let json = #"{"others":[{"id":"\#(Profile.defaultID.uuidString)","name":"Twice"}]}"#
        #expect(try JSONDecoder().decode(ProfileDirectory.self, from: Data(json.utf8)).all.count == 1)
    }
}

/// A profile's colors chosen as a space's are (the space editor's swatches and wheel), and its picture.
@MainActor
struct ProfileLookTests {
    private let work = UUID()

    /// `color` as the screen shows it, by day and at night.
    private func shown(_ color: NSColor) -> [[CGFloat]] {
        [NSAppearance.Name.aqua, .darkAqua].map { name in
            var parts: [CGFloat] = []
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                let c = color.usingColorSpace(.sRGB) ?? color
                parts = [c.redComponent, c.greenComponent, c.blueComponent].map { ($0 * 255).rounded() }
            }
            return parts
        }
    }

    /// A Profiles.json from before looks: each profile has its curated color and nothing more, and its tile is painted
    /// just as it was, from that color's swatch.
    @Test func aProfileSavedBeforeLooksReadsAsItWas() throws {
        let json = #"""
        {"first":{"id":"\#(Profile.defaultID.uuidString)","name":"Home","color":"sage"},
         "others":[{"id":"\#(work.uuidString)","name":"Work","color":"rose"},{"id":"\#(UUID().uuidString)","name":"Plain"}]}
        """#
        let read = try JSONDecoder().decode(ProfileDirectory.self, from: Data(json.utf8))
        #expect(read.all.map(\.color) == [.sage, .rose, nil])
        #expect(read.all.allSatisfy { $0.look == nil && $0.picture == nil })
        for (profile, color) in zip(read.all.prefix(2), [SpaceColor.sage, .rose]) {
            let look = Library.shared.look(of: profile)
            #expect(shown(look.swatch) == shown(color.swatch))
            #expect(look.hasDefaultColors(color))
            // Opened in its editor and left untouched, it stays its color alone.
            let editor = ProfileEditorPanel.lookEditor(for: profile, defaultColor: color, dark: false)
            #expect(ProfileEditorPanel.savedLook(editor.look, defaultColor: color) == nil)
        }
    }

    @Test func aLookAndPictureSurviveTheFileOnEveryProfile() throws {
        var directory = ProfileDirectory()
        let paper = ProfileLook(SpaceLook.presets[2].space)
        directory.update(Profile.defaultID, name: "Home", color: .sage, look: paper, picture: "home.jpg")
        let crypto = directory.add(name: "Crypto", color: .mint, look: ProfileLook(SpaceLook.presets[5].space), picture: "crypto.jpg")
        let read = try JSONDecoder().decode(ProfileDirectory.self, from: JSONEncoder().encode(directory))
        #expect(read == directory)
        #expect(read.all[0].look == paper && read.all[0].picture == "home.jpg")
        #expect(read.profile(crypto.id)?.picture == "crypto.jpg")
    }

    /// Renaming a profile after its space keeps how it looks.
    @Test func renamingKeepsTheLook() {
        var directory = ProfileDirectory()
        let look = ProfileLook(SpaceLook.presets[1].space)
        let made = directory.add(name: "Work", color: .sky, look: look, picture: "work.jpg")
        let profile = directory.profile(made.id)!
        directory.update(made.id, name: "Office", color: profile.color, look: profile.look, picture: profile.picture)
        #expect(directory.profile(made.id)?.look == look && directory.profile(made.id)?.picture == "work.jpg")
    }

    /// Each preset a profile can pick is still that preset when the profile is read back, so its swatch shows as
    /// chosen when its editor opens again, and the editor gives it back unchanged.
    @Test func everyPresetStaysPicked() throws {
        for preset in SpaceLook.presets {
            var space = SpaceInfo(name: "", color: .sky)
            preset.apply(to: &space)
            let look = try JSONDecoder().decode(ProfileLook.self, from: JSONEncoder().encode(ProfileLook(space)))
            let profile = ProfileInfo(id: work, name: "Work", color: .sky, look: look)
            #expect(preset.matches(Library.shared.look(of: profile)), "\(preset.name)")
            let editor = ProfileEditorPanel.lookEditor(for: profile, defaultColor: .sky, dark: false)
            #expect(ProfileEditorPanel.savedLook(editor.look, defaultColor: .sky) == look, "\(preset.name)")
        }
    }

    /// A profile's colors offer the swatches and no Effects: folded, the row is the swatches alone.
    @Test func theProfilesColorsAreTheSwatchesAlone() {
        let editor = ProfileEditorPanel.lookEditor(for: ProfileInfo(id: work, name: "Work", color: .rose), defaultColor: .rose, dark: false)
        let folded = editor.preferredHeight
        #expect(folded == 24)
        editor.toggleCustom()
        #expect(editor.preferredHeight > folded + 200)
        editor.toggleCustom()
        #expect(editor.preferredHeight == folded)
        #expect(ProfileEditorPanel.savedLook(editor.look, defaultColor: .rose) == nil)
    }

    /// A name typed in a profile's editor is kept as it's typed, with everything else the profile has. Nothing typed
    /// keeps the name it has, as a space's does; a new name another profile goes by gets a number after it, but its
    /// own name left as it was is never renumbered, even where another shares it.
    @Test func theEditorKeepsANameAsTyped() throws {
        let profile = ProfileInfo(id: work, name: "Work", color: .sky, look: ProfileLook(SpaceLook.presets[2].space), picture: "work.jpg")
        #expect(ProfileEditorPanel.renamed(profile, to: "  ", taken: ["Home"]) == nil)
        #expect(ProfileEditorPanel.renamed(profile, to: "Work ", taken: ["Home"]) == nil)
        #expect(ProfileEditorPanel.renamed(profile, to: "Work", taken: ["work", "Home"]) == nil)
        #expect(ProfileEditorPanel.renamed(profile, to: " Work", taken: ["Work"]) == nil)
        let office = try #require(ProfileEditorPanel.renamed(profile, to: " Office ", taken: ["Home"]))
        #expect(office.name == "Office")
        #expect(office.color == profile.color && office.look == profile.look && office.picture == profile.picture)
        #expect(ProfileEditorPanel.renamed(profile, to: "home", taken: ["Home", "home 2"])?.name == "home 3")
    }

    /// The first profile, left with the name it's shown by, keeps following your language, even typed away from it
    /// and back while its editor is open; given a name of its own, it keeps that.
    @Test func theFirstProfileKeepsFollowingYourLanguage() throws {
        let first = ProfileInfo(id: Profile.defaultID)
        #expect(ProfileEditorPanel.renamed(first, to: first.displayName, taken: ["Work"]) == nil)
        // Not even when another profile is called what it's shown by.
        #expect(ProfileEditorPanel.renamed(first, to: first.displayName, taken: [first.displayName.lowercased()]) == nil)
        let me = try #require(ProfileEditorPanel.renamed(first, to: "Me", taken: ["Work"]))
        #expect(me.name == "Me")
        let back = try #require(ProfileEditorPanel.renamed(me, to: first.displayName, taken: ["Work"], opened: first))
        #expect(back.name == nil)
        // Opened with a name of its own, the Default's is a name like any other.
        #expect(ProfileEditorPanel.renamed(me, to: first.displayName, taken: ["Work"])?.name == first.displayName)
    }

    /// A picture is kept small, in its own folder, and a profile shows one only while its file is there.
    @Test func aPictureIsKeptSmallAndShownOnlyWhileItsThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProfilePictureTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("big.png")
        let big = NSImage(size: NSSize(width: 1200, height: 800), flipped: false) { rect in NSColor.systemTeal.setFill(); rect.fill(); return true }
        let rep = try #require(big.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init(cgImage:)))
        try #require(rep.representation(using: .png, properties: [:])).write(to: source)
        let name = try #require(ProfilePicture.store(source, in: folder))
        #expect(ProfilePicture.isKept(name, in: folder))
        let kept = try #require(SpaceBackground.load(name, in: folder))
        #expect(abs(min(kept.width, kept.height) - Int(ProfilePicture.side)) <= 1)
        #expect(ProfilePicture.thumbnail(name, side: 96, in: folder) != nil)
        ProfilePicture.remove(name, in: folder)
        #expect(!ProfilePicture.isKept(name, in: folder) && ProfilePicture.thumbnail(name, side: 96, in: folder) == nil)
        // Not a picture: nothing kept.
        let text = folder.appendingPathComponent("note.png")
        try Data("not a picture".utf8).write(to: text)
        #expect(ProfilePicture.store(text, in: folder) == nil)
        // A profile whose file is gone shows its color again.
        #expect(ProfilePicture.tileImage("\(UUID().uuidString).jpg") == nil)
    }
}

/// A profile's editor in Settings › Profiles: a popover that drops from the Edit… that opened it, as a space's does in
/// Settings › Spaces. Opened here for a profile no library has, so nothing it does is kept.
@MainActor
struct ProfileEditorTests {
    /// Settings' page, flipped as it is.
    private final class Page: NSView {
        override var isFlipped: Bool { true }
    }

    /// A page `height` tall with an Edit… button at `y`, near its right edge.
    private func page(height: CGFloat, editAt y: CGFloat) -> (window: NSWindow, page: NSView, edit: PillButton) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        let page = Page(frame: NSRect(x: 0, y: 0, width: 900, height: height))
        window.contentView = page
        let edit = PillButton(title: "Edit…")
        edit.frame = NSRect(x: 760, y: y, width: 80, height: 28)
        page.addSubview(edit)
        return (window, page, edit)
    }

    /// Under the button, its right edge on the button's: the name, then the swatches under it, and nothing more for a
    /// profile that isn't new (no Effects, no Extensions).
    @Test func itDropsFromTheEditButton() {
        let (window, page, edit) = page(height: 700, editAt: 100)
        let editor = ProfileEditorPanel(profileID: UUID(), dark: false)
        editor.show(in: page, below: edit)
        defer { editor.close() }
        #expect(editor.superview === page && editor.window === window)
        #expect(editor.frame.maxX == edit.frame.maxX)
        #expect(editor.frame.minY == edit.frame.maxY + Tokens.Space.x1)
        #expect(editor.frame.width == SpaceEditorPanel.width)
        #expect(editor.frame.height == Tokens.Space.x3 * 3 + Tokens.Metric.rowHeight + editor.editor.preferredHeight)
        #expect(editor.editor.preferredHeight == 24)
    }

    /// Without room under the button, it opens upward from it; closed, it's gone.
    @Test func withoutRoomUnderneathItRisesFromTheButton() {
        let (_, page, edit) = page(height: 300, editAt: 250)
        let editor = ProfileEditorPanel(profileID: UUID(), dark: false)
        editor.show(in: page, below: edit)
        #expect(editor.frame.maxY == edit.frame.minY - Tokens.Space.x1)
        editor.close()
        #expect(editor.superview == nil)
    }
}

/// What a profile chooses for itself in the preferences, and when Kavoom's own passwords step aside for a
/// password manager.
@MainActor
struct ProfileChoiceTests {
    @Test func theFirstProfileKeepsThePlainNamesAndOthersGetTheirOwn() {
        let work = UUID()
        #expect(ProfileKey.offersToSavePasswords.name(in: Profile.defaultID) == "PasswordsOfferToSave")
        #expect(ProfileKey.fillsPasswords.name(in: Profile.defaultID) == "PasswordsAutofill")
        #expect(ProfileKey.extensionsPinned.name(in: Profile.defaultID) == "ExtensionsPinned")
        #expect(ProfileKey.extensionsPinned.name(in: work) == "ExtensionsPinned.\(work.uuidString)")
        // Extension site settings are per profile too.
        #expect(ProfileKey.extensionsOffSites.name(in: Profile.defaultID) == "ExtensionsOffSites")
        #expect(ProfileKey.extensionsOffSites.name(in: work) == "ExtensionsOffSites.\(work.uuidString)")
    }

    @Test func aRemovedProfileLeavesNoChoiceBehindAndTheFirstKeepsIts() throws {
        let suite = "ProfileChoiceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let work = UUID()
        for key in ProfileKey.allCases {
            defaults.set(true, forKey: key.name(in: work))
            defaults.set(true, forKey: key.name(in: Profile.defaultID))
        }
        #expect(ProfileKey.offersToSavePasswords.choice(in: work, defaults: defaults) == true)
        ProfileKey.forget(work, in: defaults)
        ProfileKey.forget(Profile.defaultID, in: defaults)
        for key in ProfileKey.allCases {
            #expect(defaults.object(forKey: key.name(in: work)) == nil)
            #expect(defaults.object(forKey: key.name(in: Profile.defaultID)) != nil)
        }
        #expect(ProfileKey.offersToSavePasswords.choice(in: work, defaults: defaults) == nil)
    }

    @Test func mnStepsAsideForAPasswordManagerUntilYouChoose() {
        // Nothing chosen: on, unless a manager is on in that profile.
        #expect(PasswordManagers.mnHandles(chosen: nil, managerOn: false))
        #expect(!PasswordManagers.mnHandles(chosen: nil, managerOn: true))
        // Passwords brought over from another browser are there to be filled even so.
        #expect(PasswordManagers.mnHandles(chosen: nil, managerOn: true, imported: true))
        // What you chose stands, either way.
        #expect(PasswordManagers.mnHandles(chosen: true, managerOn: true))
        #expect(!PasswordManagers.mnHandles(chosen: false, managerOn: false, imported: true))
    }

    @Test func iCloudPasswordsTurnsKavoomOffAndKavoomComesBackAsItWas() throws {
        let suite = "ProfileChoiceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let work = UUID(), home = Profile.defaultID
        #expect(PasswordFiller.chosen(in: work, defaults: defaults) == nil)
        // Work saved but didn't fill; home did both.
        PasswordFiller.useICloud(in: work, saves: true, fills: false, defaults: defaults)
        PasswordFiller.useICloud(in: home, saves: true, fills: true, defaults: defaults)
        for profile in [work, home] {
            #expect(PasswordFiller.chosen(in: profile, defaults: defaults) == .iCloud)
            #expect(ProfileKey.offersToSavePasswords.choice(in: profile, defaults: defaults) == false)
            #expect(ProfileKey.fillsPasswords.choice(in: profile, defaults: defaults) == false)
        }
        // Chosen again: restores Kavoom's previous state, not the current off.
        PasswordFiller.useICloud(in: work, saves: false, fills: false, defaults: defaults)
        PasswordFiller.useKavoom(in: work, defaults: defaults)
        #expect(PasswordFiller.chosen(in: work, defaults: defaults) == .mn)
        #expect(ProfileKey.offersToSavePasswords.choice(in: work, defaults: defaults) == true)
        #expect(ProfileKey.fillsPasswords.choice(in: work, defaults: defaults) == false)
        // The other profile still uses iCloud.
        #expect(PasswordFiller.chosen(in: home, defaults: defaults) == .iCloud)
        PasswordFiller.useKavoom(in: home, defaults: defaults)
        #expect(ProfileKey.offersToSavePasswords.choice(in: home, defaults: defaults) == true)
        #expect(ProfileKey.fillsPasswords.choice(in: home, defaults: defaults) == true)
        // Both off before: choosing Kavoom turns both on.
        let other = UUID()
        PasswordFiller.useICloud(in: other, saves: false, fills: false, defaults: defaults)
        PasswordFiller.useKavoom(in: other, defaults: defaults)
        #expect(ProfileKey.offersToSavePasswords.choice(in: other, defaults: defaults) == true)
        #expect(ProfileKey.fillsPasswords.choice(in: other, defaults: defaults) == true)
        // Removing a profile removes its choice.
        ProfileKey.forget(work, in: defaults)
        #expect(PasswordFiller.chosen(in: work, defaults: defaults) == nil)
    }

    @Test func theChoiceShowsWhoFillsUntilOneIsMade() {
        // Nothing chosen: iCloud only when its extension is on and Kavoom stepped aside.
        #expect(PasswordFiller.current(chosen: nil, iCloudOn: false, mnSaves: true, mnFills: true) == .mn)
        #expect(PasswordFiller.current(chosen: nil, iCloudOn: true, mnSaves: false, mnFills: false) == .iCloud)
        // Passwords imported from another browser are still filled by Kavoom.
        #expect(PasswordFiller.current(chosen: nil, iCloudOn: true, mnSaves: false, mnFills: true) == .mn)
        #expect(PasswordFiller.current(chosen: .mn, iCloudOn: true, mnSaves: false, mnFills: false) == .mn)
        #expect(PasswordFiller.current(chosen: .iCloud, iCloudOn: false, mnSaves: false, mnFills: false) == .iCloud)
    }

    @Test func iCloudPasswordsIsAddedOrTurnedOnOnlyWhenItNeedsTo() {
        #expect(PasswordFiller.need(installed: false, enabled: false) == .install)
        #expect(PasswordFiller.need(installed: false, enabled: true) == .install)
        #expect(PasswordFiller.need(installed: true, enabled: false) == .turnOn)
        #expect(PasswordFiller.need(installed: true, enabled: true) == .nothing)
        #expect(PasswordManagers.known[PasswordFiller.iCloudExtensionID] == "iCloud Passwords")
    }

    @Test func addingICloudPasswordsByHandOffersItOnce() {
        #expect(PasswordFiller.offersSwitch(chosen: nil, mnHandles: true, offered: false))
        #expect(!PasswordFiller.offersSwitch(chosen: nil, mnHandles: true, offered: true))
        // Kavoom already stepped aside, or a choice was made: nothing to ask.
        #expect(!PasswordFiller.offersSwitch(chosen: nil, mnHandles: false, offered: false))
        #expect(!PasswordFiller.offersSwitch(chosen: .mn, mnHandles: true, offered: false))
        #expect(!PasswordFiller.offersSwitch(chosen: .iCloud, mnHandles: true, offered: false))
    }

    @Test func thePasswordManagerIsNamedFromWhatIsInstalled() {
        #expect(PasswordManagers.active(among: []) == nil)
        #expect(PasswordManagers.active(among: ["not-a-password-manager"]) == nil)
        #expect(PasswordManagers.active(among: ["nngceckbapebfimnlniiiahkandclblb"]) == "Bitwarden")
        #expect(PasswordManagers.active(among: ["mnilpkfepdibngheginihjpknnopchbn"]) == "Strongbox")
        // Several on: always the same one.
        #expect(PasswordManagers.active(among: ["nngceckbapebfimnlniiiahkandclblb", "aeblfdkhhhdcdjpifhhbdiojplfjncoa"]) == "1Password")
    }
}

/// Which profiles may be removed.
@MainActor
struct ProfileRemovalRuleTests {
    @Test func theFirstAnUnlistedAndOneInUseAreNotRemoved() {
        var directory = ProfileDirectory()
        let work = directory.add(name: "Work", color: nil)
        #expect(directory.removalBlock(Profile.defaultID) == .first)
        #expect(directory.removalBlock(UUID()) == .unlisted)
        #expect(directory.removalBlock(work.id) == nil)
        // Something is writing into it (an import): not until that's done.
        #expect(directory.removalBlock(work.id, inUse: [work.id]) == .inUse)
        #expect(directory.removalBlock(work.id, inUse: [UUID()]) == nil)
        // The first profile is never removed, in use or not.
        #expect(directory.removalBlock(Profile.defaultID, inUse: [Profile.defaultID]) == .first)
    }
}

/// Which profile a page belongs in, and when moving one rebuilds it.
@MainActor
struct PageProfileTests {
    @Test func aPageIsItsSpacesAndAFavoritesPageIsTheFavorites() {
        var directory = ProfileDirectory()
        let work = directory.add(name: "Work"), play = directory.add(name: "Play")
        let office = UUID(), home = UUID(), favorite = UUID()
        directory.assign(space: office, to: work.id)
        // A page in a space is that space's profile's; a space on no other profile is the first's.
        #expect(directory.profileID(ofPageIn: office) == work.id)
        #expect(directory.profileID(ofPageIn: home) == Profile.defaultID)
        // A favorite's page is the favorite's profile's, whichever space it's open in.
        directory.assign(favorite: favorite, to: play.id)
        #expect(directory.profileID(ofPageIn: office, favorite: favorite) == play.id)
        #expect(directory.profileID(ofPageIn: home, favorite: favorite) == play.id)
        // A favorite that was never given to another profile is the first's, also when open in a space on Work.
        #expect(directory.profileID(ofPageIn: office, favorite: UUID()) == Profile.defaultID)
    }

    @Test func onlyALoadedPageMovingToAnotherProfileIsRebuilt() {
        let work = UUID(), play = UUID()
        #expect(ProfileSheets.isRebuilt(isPrivate: false, isLoaded: true, in: work, movingTo: play))
        // Within a profile nothing changes for the page.
        #expect(!ProfileSheets.isRebuilt(isPrivate: false, isLoaded: true, in: work, movingTo: work))
        // A page that isn't loaded has nothing to lose, and a private one keeps its window's store.
        #expect(!ProfileSheets.isRebuilt(isPrivate: false, isLoaded: false, in: work, movingTo: play))
        #expect(!ProfileSheets.isRebuilt(isPrivate: true, isLoaded: true, in: work, movingTo: play))
    }
}

/// A profile you chose (to add an extension to, to import into) that's gone since is refused, never swapped for the
/// first; a profile that isn't chosen falls back to the first as before.
@MainActor
struct ListedProfileTests {
    @Test func aGoneProfileIsNotListedAndCantBeHeld() {
        let gone = UUID()
        #expect(Profiles.shared.listed(gone) == nil)
        #expect(Profiles.shared.profile(gone) === Profiles.shared.default)
        #expect(!Profiles.shared.hold(gone))
        #expect(!Profiles.shared.inUse.contains(gone))
    }

    @Test func theFirstProfileIsAlwaysListed() {
        #expect(Profiles.shared.listed(Profile.defaultID) === Profiles.shared.default)
    }
}

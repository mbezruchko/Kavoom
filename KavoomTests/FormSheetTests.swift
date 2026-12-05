import AppKit
import Testing
@testable import Kavoom

/// What keys do while a form is up: typing reaches its fields, Return confirms only what may be confirmed and is
/// never how something gets deleted, and shortcuts don't reach the window behind it.
@MainActor
struct FormSheetTests {
    private func action(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ characters: String? = nil,
                        destructive: Bool = false, canConfirm: Bool = true, composing: Bool = false) -> FormSheet.KeyAction {
        FormSheet.keyAction(keyCode: keyCode, modifiers: modifiers, characters: characters, destructive: destructive, canConfirm: canConfirm, composing: composing)
    }

    @Test func returnConfirmsAFormThatCanBeConfirmed() {
        #expect(action(36) == .confirm)
        #expect(action(76) == .confirm)
        #expect(action(36, canConfirm: false) == .swallow)
    }

    @Test func returnNeverDeletes() {
        #expect(action(36, destructive: true) == .swallow)
        #expect(action(76, destructive: true, canConfirm: true) == .swallow)
    }

    @Test func escapeCancels() {
        #expect(action(53) == .cancel)
        #expect(action(53, destructive: true, canConfirm: false) == .cancel)
    }

    @Test func typingAndEditingReachTheField() {
        #expect(action(0, [], "a") == .pass)
        #expect(action(51) == .pass)
        // Tab stays in the form, as in a confirmation: on to its next stop, or with Shift back to the one before.
        #expect(action(48) == .moveFocus(backward: false))
        #expect(action(48, .shift) == .moveFocus(backward: true))
        #expect(action(48, .command) == .swallow)
        for key in ["a", "c", "v", "x", "z"] { #expect(action(0, .command, key) == .pass) }
    }

    @Test func tabReachesAFieldNestedBesideItsButton() {
        // App and Script rows wrap the field in a stack with a Choose… button; Tab must still find it.
        let field = FilledField(placeholder: "App")
        let stack = NSStackView(views: [field, PillButton(title: "Choose…")])
        let row = FormSheet.Row(label: "App", view: stack)
        let candidates = FormSheet.focusCandidates(rows: [row])
        #expect(candidates.contains { $0 === field.field })
        // One field, one stop: the row isn't counted too.
        #expect(candidates.filter { $0 === stack }.isEmpty)

    }

    /// The line that says what to type can be selected and copied from, but it's never a Tab stop.
    @Test func aNoteToCopyFromIsntATabStop() throws {
        let note = FormSheet.Row.note("Type Work to confirm", selectable: true)
        let line = try #require(note.view as? NSTextField)
        #expect(line.isSelectable && !line.isEditable)
        #expect((FormSheet.Row.note("Quiet").view as? NSTextField)?.isSelectable == false)
        let field = FilledField(placeholder: "Work")
        let candidates = FormSheet.focusCandidates(rows: [note, FormSheet.Row(label: nil, view: field)])
        #expect(candidates.count == 1)
        #expect(candidates.first === field.field)
    }

    /// The name can be copied from the sheet, and pasting it is as good as typing it: Delete Profile comes on for the
    /// name and stays off for anything more.
    @Test func pastingTheNameEnablesDeleteAsTypingItDoes() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = try #require(window.contentView)
        let field = FilledField(placeholder: "Work")
        let sheet = FormSheet.show(in: host, title: "Delete Work?", rows: [.note("Type Work to confirm", selectable: true), FormSheet.Row(label: nil, view: field)],
                                   confirmTitle: "Delete Profile", destructive: true,
                                   canConfirm: { [weak field] in field?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Work") == .orderedSame },
                                   completion: { _ in })
        sheet.isTitleSelectable = true
        let confirm = try #require(sheet.selfAndDescendants(of: PillButton.self).first { $0.title == "Delete Profile" })
        #expect(!confirm.isEnabled)
        let lines = sheet.selfAndDescendants(of: NSTextField.self)
        let note = try #require(lines.first { $0.stringValue == "Type Work to confirm" })
        // The title takes a selection too, so the name can be copied from either.
        let title = try #require(lines.first { $0.stringValue == "Delete Work?" })
        for line in [note, title] {
            #expect(line.isSelectable && !line.isEditable)
            let middle = line.convert(NSPoint(x: line.bounds.midX, y: line.bounds.midY), to: host)
            #expect(sheet.hitTest(middle) === line)
        }

        let board = NSPasteboard(name: NSPasteboard.Name("app.mn.tests.formsheet"))
        defer { board.releaseGlobally() }
        try copyPaste("Work", from: note, into: field, through: board)
        #expect(field.stringValue == "Work")
        #expect(confirm.isEnabled)
        // Paste is in the field's right-click menu.
        let editor = try #require(field.field.currentEditor() as? NSTextView)
        let press = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(editor.menu(for: press)?.items.contains { $0.action == #selector(NSText.paste(_:)) } == true)

        // More than the name isn't the name.
        try copyPaste("Type Work to confirm", from: note, into: field, through: board)
        #expect(!confirm.isEnabled)
        try copyPaste("Delete Work?", from: title, into: field, through: board)
        #expect(!confirm.isEnabled)
        try copyPaste("Work", from: title, into: field, through: board)
        #expect(confirm.isEnabled)
        // A selection's sloppy edges don't count against it.
        try copyPaste(" Work ", from: note, into: field, through: board)
        #expect(confirm.isEnabled)
    }

    /// Selects `text` in `line` and copies it, then pastes it over what `field` holds, as a press, ⌘C and ⌘V do.
    private func copyPaste(_ text: String, from line: NSTextField, into field: FilledField, through board: NSPasteboard) throws {
        let window = try #require(line.window)
        // A press on words you can only select from gives them the field editor; they never take first responder.
        line.selectText(nil)
        let source = try #require(line.currentEditor() as? NSTextView)
        source.setSelectedRange((line.stringValue as NSString).range(of: text))
        board.clearContents()
        #expect(source.writeSelection(to: board, types: source.writablePasteboardTypes))
        #expect(board.string(forType: .string) == text)
        #expect(window.makeFirstResponder(field.field))
        let target = try #require(field.field.currentEditor() as? NSTextView)
        target.selectAll(nil)
        #expect(target.readSelection(from: board))
    }

    @Test func otherShortcutsStopAtTheForm() {
        #expect(action(13, .command, "w") == .swallow)
        #expect(action(17, .command, "t") == .swallow)
        #expect(action(0, [.command, .option], "a") == .swallow)
        // Redo is an editing key too.
        #expect(action(6, [.command, .shift], "z") == .pass)
        #expect(action(12, .command, "q") == .pass)
    }

    @Test func aWordBeingComposedKeepsItsKeys() {
        #expect(action(36, composing: true) == .pass)
        #expect(action(53, composing: true) == .pass)
    }

    /// A form that can't be confirmed puts the reason in the button's tooltip and, on hover, has the owner mark the blocking fields. A live button says nothing.
    @Test func aFormThatCannotBeConfirmedSaysWhatHoldsItUp() throws {
        var confirmable = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.wantsLayer = true
        let host = try #require(window.contentView)
        let sheet = FormSheet.show(in: host, title: "Add", rows: [], confirmTitle: "Add",
                                   canConfirm: { confirmable }, completion: { _ in })
        sheet.heldUpNote = { confirmable ? nil : "Give it a name." }
        sheet.revalidate()

        var hovered: Bool?
        sheet.onConfirmHover = { hovered = $0 }
        let confirm = try #require(sheet.selfAndDescendants(of: PillButton.self).first { $0.title == "Add" })
        #expect(!confirm.isEnabled)
        #expect(confirm.toolTip == "Give it a name.")

        // Hovering the disabled button tells the owner to mark the blocking fields.
        confirm.isHovered = true
        #expect(hovered == true)
        confirm.isHovered = false
        #expect(hovered == false)

        // Nothing blocking: live and silent.
        confirmable = true
        sheet.revalidate()
        #expect(confirm.isEnabled)
        #expect(confirm.toolTip == nil)
    }
}

private extension NSView {
    /// This view and its descendants of `kind`, outermost first. A copy of the form's `fileprivate` search.
    func selfAndDescendants<T: NSView>(of kind: T.Type) -> [T] {
        ((self as? T).map { [$0] } ?? []) + subviews.flatMap { $0.selfAndDescendants(of: kind) }
    }
}

import AppKit
import SwiftUI
import UficastCore

/// `--verify-task-settings`: drives the real Tasks card fields (field editor, Return, Escape) with
/// fixture state and counts what reaches `onSetTaskAliases`. Never touches the owner's configuration.
@MainActor
enum TaskSettingsVerification {
    static func run() throws {
        let model = ViewPreview.settingsModel()
        var calls: [TaskAliases?] = []
        // Mirrors the app: the configuration follows what the card sent.
        model.onSetTaskAliases = { aliases in
            calls.append(aliases)
            model.configuration.taskAliases = aliases
        }
        let window = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var shown: String?
        let host = NSHostingView(rootView: TaskSettings(model: model, onMessageChange: { shown = $0 }).padding(16))
        window.contentView = host
        var closed = false
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated { closed = true }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        func layout() {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            host.layoutSubtreeIfNeeded()
        }
        func find<T: NSView>(_ type: T.Type, in view: NSView, where match: (T) -> Bool) -> T? {
            if let found = view as? T, match(found) { return found }
            for child in view.subviews { if let found = find(type, in: child, where: match) { return found } }
            return nil
        }
        func field(_ name: String) throws -> TaskAliasTextField {
            layout()
            guard let field = find(TaskAliasTextField.self, in: host, where: { $0.accessibilityLabel() == "\(name) alias" }) else {
                throw ConfigError.invalid("Missing the \(name) alias field.")
            }
            return field
        }
        func reset(_ name: String) throws -> NSButton? {
            layout()
            return find(NSButton.self, in: host, where: { $0.accessibilityLabel() == "Restore default \(name.lowercased()) alias" && !$0.isHidden })
        }
        func begin(_ field: TaskAliasTextField) throws {
            guard window.makeFirstResponder(field), field.currentEditor() != nil else {
                throw ConfigError.invalid("The alias field could not start editing.")
            }
        }
        func type(_ text: String, into field: TaskAliasTextField) throws {
            guard let editor = field.currentEditor() as? NSTextView else { throw ConfigError.invalid("Alias field has no native editor.") }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
        }
        func press(return: Bool, field: TaskAliasTextField) throws {
            guard let editor = field.currentEditor() as? NSTextView else { throw ConfigError.invalid("Alias field has no native editor.") }
            let character = `return` ? "\r" : "\u{1b}"
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: character,
                    charactersIgnoringModifiers: character, isARepeat: false, keyCode: `return` ? 36 : 53) else {
                throw ConfigError.invalid("Could not create an alias key.")
            }
            editor.keyDown(with: event)
        }
        func check(_ condition: Bool, _ message: String) throws {
            if !condition { throw ConfigError.invalid(message) }
        }
        // Defaults show and an untouched configuration stays untouched.
        let list = try field("List")
        let add = try field("Add")
        try check(list.stringValue == "tt" && add.stringValue == "t", "The fields did not show the default aliases.")
        try check(try reset("List") == nil && reset("Add") == nil, "Restore buttons showed for default aliases.")
        try check(model.configuration.taskAliases == nil && calls.isEmpty, "The fixture started with task aliases.")

        // Return on an unchanged value sends nothing.
        try begin(list)
        try press(return: true, field: list)
        try check(calls.isEmpty && list.currentEditor() == nil, "Return on an unchanged alias sent a change or kept editing.")

        // Invalid values send nothing, keep the draft and show the message.
        let nonempty = "Aliases must be nonempty and contain no whitespace."
        let different = "The task list and add task aliases must be different."
        for (value, why, expected) in [("", "empty", nonempty), ("two words", "whitespace", nonempty),
                                       ("t", "equal to the other alias", different), ("T", "equal after normalising", different)] {
            try begin(list)
            try type(value, into: list)
            try press(return: true, field: list)
            try check(calls.isEmpty, "An invalid (\(why)) alias was sent.")
            try check(list.currentEditor() != nil && list.currentEditor()?.string == value, "An invalid (\(why)) alias discarded its draft.")
            layout()
            try check(shown == expected, "No validation message for the \(why) alias.")
        }
        // Escape discards the draft and clears the message without closing Settings.
        window.cancelOperation(nil)
        try check(calls.isEmpty && !closed && list.currentEditor() == nil && list.stringValue == "tt",
                  "Escape did not discard the invalid draft, or it closed Settings.")
        layout()
        try check(shown == nil, "The validation message outlived Escape.")

        // A valid Return sends exactly one change.
        try begin(list)
        try type("tl", into: list)
        try press(return: true, field: list)
        try check(calls == [TaskAliases(list: "tl", add: "t")], "Return on a valid List alias did not send exactly one change.")
        try check(list.currentEditor() == nil && list.stringValue == "tl", "The accepted List alias did not settle in the field.")
        try begin(add)
        try type("ta", into: add)
        try press(return: true, field: add)
        try check(calls == [TaskAliases(list: "tl", add: "t"), TaskAliases(list: "tl", add: "ta")],
                  "Return on a valid Add alias did not send exactly one more change.")
        // Resetting to the other field's old value is refused: equal to the other alias.
        try begin(add)
        try type("tl", into: add)
        try press(return: true, field: add)
        try check(calls.count == 2, "An alias equal to the other one was sent.")
        try press(return: false, field: add)
        try check(add.stringValue == "ta" && calls.count == 2, "Escape did not restore the Add alias.")

        // Restore buttons send the default; both defaults send nil.
        guard let restoreList = try reset("List") else { throw ConfigError.invalid("No restore button for a custom List alias.") }
        restoreList.performClick(nil)
        try check(calls.count == 3 && calls[2] == TaskAliases(list: "tt", add: "ta"), "Restoring List did not send the default List alias.")
        guard let restoreAdd = try reset("Add") else { throw ConfigError.invalid("No restore button for a custom Add alias.") }
        restoreAdd.performClick(nil)
        try check(calls.count == 4 && calls[3] == nil && model.configuration.taskAliases == nil,
                  "Restoring both aliases did not send nil.")
        let again = try field("List")
        try check(again.stringValue == "tt" && (try field("Add")).stringValue == "t", "The fields did not return to the defaults.")

        // Escape on an idle field falls through to closing Settings.
        window.cancelOperation(nil)
        try check(closed, "Escape without an edit did not close Settings.")

        // The configuration returns to its untouched shape: no taskAliases key on disk.
        let json = String(decoding: try model.configuration.encoded(), as: UTF8.self)
        try check(!json.contains("taskAliases"), "An untouched configuration wrote a taskAliases key.")
    }
}

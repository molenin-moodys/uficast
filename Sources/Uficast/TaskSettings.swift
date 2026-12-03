import AppKit
import SwiftUI
import UficastCore

/// General → Tasks: the two exact-match launcher aliases of the built-in task commands.
/// Return saves one field, Escape discards the edit, × restores that field's default.
struct TaskSettings: View {
    @ObservedObject var model: SettingsModel
    @State private var message: String?
    /// Development checks only: reports the validation message as the card shows it.
    var onMessageChange: ((String?) -> Void)?

    private enum Field: String {
        case list = "List"
        case add = "Add"

        var defaultValue: String { self == .list ? TaskAliases.defaults.list : TaskAliases.defaults.add }
        func value(in aliases: TaskAliases) -> String { self == .list ? aliases.list : aliases.add }
    }

    var body: some View {
        SettingsCard(title: "Tasks", systemImage: "checklist") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    aliasField(.list)
                    aliasField(.add)
                    Spacer(minLength: 0)
                    InfoButton(text: "Type the word, then press Return. Escape discards the edit and × restores the default. Each alias matches exactly, like gh, and an application or script alias with the same text wins.\n\nTask text is sent to your AI command like Rewrite (see AI Text) to add a title and a due date. Uficast keeps the tasks on this Mac only.")
                }.disabled(model.isBusy || model.isReadOnly)
                if let message { Text(message).font(.caption).foregroundStyle(.red) }
            }
        }
        .onChange(of: message) { _, message in onMessageChange?(message) }
    }

    private func aliasField(_ field: Field) -> some View {
        HStack(spacing: 6) {
            Text(field.rawValue)
            TaskAliasField(value: field.value(in: model.configuration.effectiveTaskAliases), defaultValue: field.defaultValue,
                           accessibilityName: "\(field.rawValue) alias", restoreName: "Restore default \(field.rawValue.lowercased()) alias",
                           onCommit: { commit(field, $0) }, onDiscard: { message = nil })
                .frame(width: 112, height: 24)
        }
    }

    /// Returns true when the value was sent or is already current; false keeps the draft open.
    private func commit(_ field: Field, _ text: String) -> Bool {
        let current = model.configuration.effectiveTaskAliases
        guard text != field.value(in: current) else { message = nil; return true }
        var updated = current
        if field == .list { updated.list = text } else { updated.add = text }
        do { try updated.validate() } catch {
            message = error.localizedDescription
            return false
        }
        message = nil
        model.onSetTaskAliases?(updated == .defaults ? nil : updated)
        return true
    }
}

/// The alias field with its × (restore default), which only shows for a custom alias.
struct TaskAliasField: NSViewRepresentable {
    var value: String
    var defaultValue: String
    var accessibilityName: String
    var restoreName: String
    var onCommit: (String) -> Bool
    var onDiscard: () -> Void

    func makeNSView(context: Context) -> TaskAliasControl { TaskAliasControl() }
    func updateNSView(_ control: TaskAliasControl, context: Context) {
        control.field.onCommit = onCommit
        control.field.onDiscard = onDiscard
        control.onRestore = { _ = onCommit(defaultValue) }
        control.field.setAccessibilityLabel(accessibilityName)
        control.restore.setAccessibilityLabel(restoreName)
        control.restore.toolTip = "Restore default (\(defaultValue))"
        control.configure(value: value, showsRestore: value != defaultValue, enabled: context.environment.isEnabled)
    }
    static func dismantleNSView(_ control: TaskAliasControl, coordinator: ()) { control.field.cancelEditing() }
}

final class TaskAliasControl: NSView {
    let field = TaskAliasTextField()
    let restore = NSButton()
    var onRestore: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        restore.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Restore default")
        restore.isBordered = false
        restore.contentTintColor = .secondaryLabelColor
        restore.target = self
        restore.action = #selector(restoreDefault)
        for child in [field, restore] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: restore.leadingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            restore.trailingAnchor.constraint(equalTo: trailingAnchor),
            restore.centerYAnchor.constraint(equalTo: centerYAnchor),
            restore.widthAnchor.constraint(equalToConstant: 18),
            restore.heightAnchor.constraint(equalToConstant: 18),
        ])
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(value: String, showsRestore: Bool, enabled: Bool) {
        field.configure(value: value, enabled: enabled)
        restore.isEnabled = enabled
        restore.isHidden = !showsRestore
    }

    @objc private func restoreDefault() {
        guard restore.isEnabled else { return }
        field.cancelEditing()
        onRestore?()
    }
}

final class TaskAliasTextField: NSTextField, NSTextFieldDelegate {
    private var committed = ""
    var onCommit: ((String) -> Bool)?
    var onDiscard: (() -> Void)?
    var isEditing: Bool { currentEditor() != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        bezelStyle = .roundedBezel
        font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        placeholderString = "Alias"
        lineBreakMode = .byTruncatingTail
        usesSingleLineMode = true
        delegate = self
    }
    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Takes the saved value unless the owner is typing; a disabled field never keeps an edit.
    func configure(value: String, enabled: Bool) {
        if !enabled { cancelEditing() }
        isEnabled = enabled
        guard !isEditing else { return }
        committed = value
        if stringValue != value { stringValue = value }
    }

    func cancelEditing() {
        let wasEditing = isEditing
        if wasEditing { abortEditing() }
        stringValue = committed
        if wasEditing {
            window?.makeFirstResponder(nil)
            onDiscard?()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            cancelEditing()
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let draft = textView.string
            // Rejected values stay in the field, with the card's message beside them.
            if onCommit?(draft) == true {
                committed = draft
                stringValue = draft
                window?.makeFirstResponder(nil)
            }
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        stringValue = committed
        onDiscard?()
    }
}

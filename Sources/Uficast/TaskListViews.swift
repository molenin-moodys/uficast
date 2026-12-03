import AppKit
import UficastCore

/// Maps a key press to a task-list key. Presses with Command, Control or Option are not task keys.
@MainActor
enum TaskKeyMap {
    static func key(for event: NSEvent) -> TaskKey? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return nil }
        switch event.keyCode {
        case 51: return .backspace
        case 117: return .forwardDelete
        case 36, 76: return .enter
        case 53: return .escape
        case 48: return .tab
        case 126: return .up
        case 125: return .down
        default: return nil
        }
    }

    /// Key auto-repeat of the event. False for any non-key event (mouse, system, app-defined),
    /// because reading `isARepeat` on those raises an exception.
    static func isRepeat(_ event: NSEvent?) -> Bool {
        guard let event, event.type == .keyDown || event.type == .keyUp else { return false }
        return event.isARepeat
    }

    /// Forwards a key to `onKey`. True when the event is consumed: a handled task key, or any plain
    /// press while the view is in task mode, because typing does nothing in row and card focus.
    static func forward(_ event: NSEvent, to onKey: ((TaskKey, Bool) -> Bool)?) -> Bool {
        guard let onKey else { return false }
        if let key = key(for: event), onKey(key, isRepeat(event)) { return true }
        return !event.modifierFlags.contains(.command)
    }
}

/// The launcher result table. In task mode (`onKey` set) it forwards keys to the task session and
/// ignores clicks on rows; a click on a row's delete button still reaches the button.
@MainActor
final class TaskTableView: NSTableView {
    var onKey: ((TaskKey, Bool) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if TaskKeyMap.forward(event, to: onKey) { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        // The selection belongs to the task session; mouse clicks do not change it or the focus.
        guard onKey == nil else { return }
        super.mouseDown(with: event)
    }
}

/// The × on a Done row. Mouse only: it never takes the keyboard focus.
@MainActor
final class TaskDeleteButton: NSButton {
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Delete Task")
        title = image == nil ? "×" : ""
        isBordered = false
        refusesFirstResponder = true
        contentTintColor = .secondaryLabelColor
        toolTip = "Delete Task"
        setAccessibilityLabel("Delete Task")
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() { onClick?() }
}

/// The task card shown over the list: full text, due, created date, completion and enrichment.
@MainActor
final class TaskCardView: NSView {
    var onKey: ((TaskKey, Bool) -> Bool)?
    private(set) var taskID: UUID?
    private let textScroll = NSScrollView()
    private let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
    private let dueLabel = NSTextField(labelWithString: "")
    private let createdLabel = NSTextField(labelWithString: "")
    private let completedLabel = NSTextField(labelWithString: "")
    private let enrichmentLabel = NSTextField(wrappingLabelWithString: "")

    /// The visible text lines, for the native checks.
    var displayedText: (text: String, due: String, created: String, completed: String?, enrichment: String?) {
        (textView.string, dueLabel.stringValue, createdLabel.stringValue,
         completedLabel.isHidden ? nil : completedLabel.stringValue,
         enrichmentLabel.isHidden ? nil : enrichmentLabel.stringValue)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 18)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textScroll.documentView = textView
        textScroll.drawsBackground = false
        textScroll.contentView.drawsBackground = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        for label in [dueLabel, createdLabel, completedLabel] {
            label.font = .systemFont(ofSize: 13)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
        }
        enrichmentLabel.font = .systemFont(ofSize: 12)
        enrichmentLabel.textColor = .secondaryLabelColor
        enrichmentLabel.maximumNumberOfLines = 2
        let details = NSStackView(views: [dueLabel, createdLabel, completedLabel, enrichmentLabel])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 4
        details.detachesHiddenViews = true
        for view in [textScroll, details] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            textScroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            textScroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            textScroll.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textScroll.bottomAnchor.constraint(equalTo: details.topAnchor, constant: -12),
            details.leadingAnchor.constraint(equalTo: textScroll.leadingAnchor),
            details.trailingAnchor.constraint(equalTo: textScroll.trailingAnchor),
            details.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            enrichmentLabel.widthAnchor.constraint(equalTo: details.widthAnchor),
        ])
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if TaskKeyMap.forward(event, to: onKey) { return }
        super.keyDown(with: event)
    }

    func configure(_ task: TaskItem, due: TaskDueLabel, created: String, completed: String?) {
        if taskID != task.id { textScroll.contentView.scroll(to: .zero) }
        taskID = task.id
        textView.string = task.text
        dueLabel.stringValue = "Due \(due.text)" + (task.dueIsDefault ? " (default)" : "")
        dueLabel.textColor = due.isOverdue && task.completedAt == nil ? .systemRed : .secondaryLabelColor
        createdLabel.stringValue = "Created \(created)"
        completedLabel.stringValue = completed.map { "Done \($0)" } ?? ""
        completedLabel.isHidden = completed == nil
        switch task.enrichment {
        case .pending:
            enrichmentLabel.stringValue = "Summarizing…"
            enrichmentLabel.isHidden = false
        case .failed(let message):
            enrichmentLabel.stringValue = message
            enrichmentLabel.isHidden = message.isEmpty
        case .done:
            enrichmentLabel.stringValue = ""
            enrichmentLabel.isHidden = true
        }
        setAccessibilityLabel("Task: \(task.displayTitle)")
    }
}

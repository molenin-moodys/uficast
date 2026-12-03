import Foundation

public enum TaskView: Equatable, Sendable { case open, done }

public enum TaskFocus: Equatable, Sendable { case filter, rows, card(UUID) }

public enum TaskKey: Equatable, Sendable { case up, down, enter, escape, backspace, forwardDelete, tab }

public enum TaskAction: Equatable, Sendable { case none, leaveMode, complete(UUID), reopen(UUID) }

/// The state of the `task` list in the launcher: which view, filter, focus and selected row.
/// It never changes tasks. A key that completes or reopens a task returns an action, and the
/// owner of the session applies it and calls `update(tasks:now:)`.
public struct TaskListSession: Sendable {
    public private(set) var view: TaskView = .open
    public private(set) var focus: TaskFocus = .filter
    public private(set) var filter = ""
    public private(set) var selectedID: UUID?
    public private(set) var rows: [TaskItem] = []

    private var tasks: [TaskItem]
    private var now: Date
    private let calendar: Calendar

    public var openCount: Int { tasks.count { $0.completedAt == nil } }
    public var doneCount: Int { tasks.count { $0.completedAt != nil } }

    public init(tasks: [TaskItem], now: Date, calendar: Calendar) {
        self.tasks = tasks
        self.now = now
        self.calendar = calendar
        rows = computeRows()
        selectedID = rows.first?.id
    }

    public mutating func setFilter(_ text: String) {
        filter = text
        selectFirstRow()
    }

    /// Replaces the tasks. The selection stays on the same task; when that row is gone, the row
    /// at the same position (or the last one) is selected. A card whose task is gone closes.
    public mutating func update(tasks: [TaskItem], now: Date) {
        let previousIndex = selectedID.flatMap { id in rows.firstIndex { $0.id == id } }
        self.tasks = tasks
        self.now = now
        rows = computeRows()
        if let selectedID, rows.contains(where: { $0.id == selectedID }) {
            // Kept.
        } else if rows.isEmpty {
            selectedID = nil
        } else {
            selectedID = rows[min(previousIndex ?? 0, rows.count - 1)].id
        }
        normalizeFocus()
    }

    public mutating func handle(_ key: TaskKey, isRepeat: Bool) -> TaskAction {
        switch focus {
        case .filter: handleFilter(key, isRepeat: isRepeat)
        case .rows: handleRows(key, isRepeat: isRepeat)
        case .card(let id): handleCard(key, id: id, isRepeat: isRepeat)
        }
    }

    // MARK: Keys

    private mutating func handleFilter(_ key: TaskKey, isRepeat: Bool) -> TaskAction {
        switch key {
        case .down:
            if !rows.isEmpty { focus = .rows }
        case .enter:
            if let selectedID { focus = .card(selectedID) }
        case .escape:
            return .leaveMode
        case .backspace:
            if filter.isEmpty && !isRepeat { return .leaveMode }
        case .tab:
            view = view == .open ? .done : .open
            selectFirstRow()
        case .up, .forwardDelete:
            break
        }
        return .none
    }

    private mutating func handleRows(_ key: TaskKey, isRepeat: Bool) -> TaskAction {
        switch key {
        case .up: moveSelection(by: -1)
        case .down: moveSelection(by: 1)
        case .enter:
            if let selectedID { focus = .card(selectedID) }
        case .escape:
            focus = .filter
        case .backspace, .forwardDelete:
            guard !isRepeat, let selectedID else { return .none }
            return finish(selectedID)
        case .tab:
            break
        }
        return .none
    }

    private mutating func handleCard(_ key: TaskKey, id: UUID, isRepeat: Bool) -> TaskAction {
        switch key {
        case .backspace, .forwardDelete:
            guard !isRepeat else { return .none }
            focus = .rows
            return finish(id)
        case .escape:
            focus = .rows
        case .up, .down, .enter, .tab:
            break
        }
        return .none
    }

    // MARK: Helpers

    private mutating func moveSelection(by offset: Int) {
        guard !rows.isEmpty else { return }
        let current = selectedID.flatMap { id in rows.firstIndex { $0.id == id } }
        let target = current.map { min(max($0 + offset, 0), rows.count - 1) } ?? 0
        selectedID = rows[target].id
    }

    /// The action for the task, and the selection moves to the next row (the previous one at the end).
    private mutating func finish(_ id: UUID) -> TaskAction {
        let index = rows.firstIndex { $0.id == id }
        selectedID = index.flatMap { index in
            if index + 1 < rows.count { return rows[index + 1].id }
            return index > 0 ? rows[index - 1].id : nil
        }
        return view == .open ? .complete(id) : .reopen(id)
    }

    private mutating func selectFirstRow() {
        rows = computeRows()
        // An open card keeps its task selected; otherwise the first row is selected.
        if case .card(let id) = focus, rows.contains(where: { $0.id == id }) {
            selectedID = id
        } else {
            selectedID = rows.first?.id
        }
        normalizeFocus()
    }

    private mutating func normalizeFocus() {
        switch focus {
        case .filter: break
        case .rows:
            if rows.isEmpty { focus = .filter }
        case .card(let id):
            if !rows.contains(where: { $0.id == id }) { focus = rows.isEmpty ? .filter : .rows }
        }
    }

    private func computeRows() -> [TaskItem] {
        let base: [TaskItem]
        switch view {
        case .open:
            base = TaskOrder.urgency(tasks.filter { $0.completedAt == nil }, calendar: calendar)
        case .done:
            base = tasks.filter { $0.completedAt != nil }.sorted(by: Self.completedFirst)
        }
        let queries = KeyboardLayoutSearch.variants(filter).filter { !$0.isEmpty }.map(Array.init)
        guard !queries.isEmpty else { return base }
        var scored = [(task: TaskItem, score: Int, position: Int)]()
        for (position, task) in base.enumerated() {
            let names = [SearchText.normalize(task.displayTitle), SearchText.normalize(task.text)].map(Array.init)
            let best = queries.compactMap { query in
                names.compactMap { SearchIndex.fuzzyScore(query: query, name: $0) }.max()
            }.max()
            if let best { scored.append((task, best, position)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.position < $1.position }
        return scored.map(\.task)
    }

    private static func completedFirst(_ left: TaskItem, _ right: TaskItem) -> Bool {
        let leftDate = left.completedAt ?? .distantPast
        let rightDate = right.completedAt ?? .distantPast
        if leftDate != rightDate { return leftDate > rightDate }
        if left.createdAt != right.createdAt { return left.createdAt > right.createdAt }
        return left.id.uuidString < right.id.uuidString
    }
}

import AppKit
import UficastCore
import WidgetKit

/// What Enter or Tab on a built-in command does. Every command is listed, so a new one can
/// never fall into the Keep Awake path by default.
enum BuiltInRoute: Equatable {
    case keepAwake(Bool)
    case pullRequests
    case tasks
    case addTask

    init(_ command: BuiltInCommand) {
        switch command {
        case .caffeine, .decaffeine: self = .keepAwake(command.keepsAwake)
        case .pullRequests: self = .pullRequests
        case .tasks: self = .tasks
        case .addTask: self = .addTask
        }
    }
}

/// Counts store notifications on the store's actor, so the main actor applies them in write order.
private final class TaskNotificationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

/// Connects the task store, the enrichment queue and the widget snapshot to the launcher.
/// Task text goes only to the store and to the AI command; it is never logged, put into
/// usage, history or status messages.
@MainActor
final class TaskCoordinator {
    static let addCommandID = BuiltInCommand.addTask.entry.id
    static let addPlaceholder = "Task, with its deadline if any"

    let store: TaskStore
    private let enricher: TaskEnricher
    private let publisher: TaskSnapshotPublisher
    private let launcher: LauncherPanelController
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let counter = TaskNotificationCounter()
    /// Short, text-free status notes (Settings shows the latest one).
    var onStatus: (String) -> Void = { _ in }
    /// Asks the widgets to read the new snapshot; the native check injects a fake.
    var reloadWidgets: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    /// The AI command, handed to the enricher right before each new task is queued.
    var command = AITextPreferences.defaultCommand
    private(set) var isLoaded = false
    private(set) var problem: String?
    private var latestTasks: [TaskItem] = []
    private var lastNotification = 0
    private var isStopping = false
    private var isAdding = false
    private var publishing: Task<Void, Never>?

    init(directory: URL, runner: any AITextRunning, launcher: LauncherPanelController,
         now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .autoupdatingCurrent) {
        store = TaskStore(directory: directory, now: now, calendar: calendar)
        enricher = TaskEnricher(runner: runner, store: store, now: now, calendar: calendar)
        publisher = TaskSnapshotPublisher(directory: directory)
        self.launcher = launcher
        self.now = now
        self.calendar = calendar
        launcher.taskNow = { now() }
        launcher.taskCalendar = calendar
        launcher.onTaskAction = { [weak self] in self?.perform($0) }
        launcher.onTaskDelete = { [weak self] in self?.delete($0) }
    }

    /// Loads `tasks.json` and starts observing it. The first notification publishes the snapshot.
    @discardableResult
    func start() -> Task<Void, Never> {
        // Built outside the task, so the store and the enricher hold no strong reference to self.
        let reportDropped: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in self?.onStatus("A task summary was not saved: \(message)") }
        }
        let counter = self.counter
        let changed: @Sendable ([TaskItem]) -> Void = { [weak self] tasks in
            let number = counter.next()
            Task { @MainActor in self?.storeChanged(tasks, number: number) }
        }
        return Task {
            await store.load()
            guard !isStopping else { return }
            problem = await store.problem
            await enricher.setApplyFailureHandler(reportDropped)
            await store.observe(changed)
            isLoaded = true
        }
    }

    /// Stops the queue and the run in flight; no new work starts afterwards.
    func stop() -> Task<Void, Never> {
        isStopping = true
        let enricher = self.enricher
        return Task { await enricher.stop() }
    }

    /// Tab or Enter on Tasks. Uses the tasks already in memory, so there is no late result.
    func openList() {
        guard !isStopping else { return }
        launcher.enterTasks(tasks: latestTasks, problem: problem)
        if launcher.isShowingTasks { launcher.recordUse(BuiltInCommand.tasks.entry.id) }
    }

    /// Tab or Enter on Add Task: the argument input with the Add Task alias on the token.
    func openAdd(alias: String) {
        guard !isStopping else { return }
        launcher.enterArgument(ScriptCommand(id: Self.addCommandID, name: "Add Task", alias: alias, path: "",
                                             requiresArgument: true, argumentPlaceholder: Self.addPlaceholder))
    }

    /// Handles a submitted argument of Add Task; false for any other command.
    func submit(id: String, text: String) -> Bool {
        guard id == Self.addCommandID else { return false }
        add(text)
        return true
    }

    private func add(_ text: String) {
        guard !isStopping, !isAdding else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard trimmed.count <= TaskItem.maximumTextLength else {
            launcher.showInputError("A task can have at most 2,000 characters. Shorten the text and try again.")
            return
        }
        if let problem {
            launcher.showInputError(TaskStoreError.unavailable(problem).localizedDescription)
            return
        }
        guard isLoaded else { launcher.showInputError("Tasks are still loading. Try again."); return }
        isAdding = true
        let revision = launcher.argumentRevision
        Task {
            defer { isAdding = false }
            do {
                let task = try await store.add(text: trimmed)
                launcher.recordUse(BuiltInCommand.addTask.entry.id)
                onStatus("Task added.")
                // Saved first, closed second; a late save never closes newer input.
                if launcher.isShowingArgument(Self.addCommandID, revision: revision) { launcher.dismiss(restoreFocus: false) }
                guard !isStopping else { return }
                await enricher.setCommand(command)
                // stop() may have run while setCommand was suspended.
                guard !isStopping else { return }
                await enricher.enqueue(task.id)
            } catch {
                onStatus("Could not add the task: \(error.localizedDescription)")
                if launcher.isShowingArgument(Self.addCommandID, revision: revision) {
                    launcher.showInputError(error.localizedDescription)
                }
            }
        }
    }

    private func perform(_ action: TaskAction) {
        guard !isStopping else { return }
        Task {
            do {
                switch action {
                case .complete(let id): try await store.complete(id)
                case .reopen(let id): try await store.reopen(id)
                case .none, .leaveMode: return
                }
            } catch {
                onStatus("Could not update the task: \(error.localizedDescription)")
                // The list shows the store again; nothing reopens a hidden panel.
                launcher.updateTasks(latestTasks)
            }
        }
    }

    private func delete(_ id: UUID) {
        guard !isStopping else { return }
        Task {
            do { try await store.delete(id) }
            catch { onStatus("Could not delete the task: \(error.localizedDescription)") }
        }
    }

    private func storeChanged(_ tasks: [TaskItem], number: Int) {
        guard number > lastNotification else { return }
        lastNotification = number
        latestTasks = tasks
        // Ignored by the launcher unless the list is on screen.
        launcher.updateTasks(tasks)
        publish(tasks)
    }

    /// Writes the snapshot after every change, one write at a time and in order.
    private func publish(_ tasks: [TaskItem]) {
        let previous = publishing
        let (store, publisher, calendar, moment) = (self.store, self.publisher, self.calendar, now())
        publishing = Task {
            await previous?.value
            // An unreadable store is never published as an empty list.
            guard await store.problem == nil else { return }
            do {
                try await publisher.publish(TaskSnapshot.make(open: tasks, now: moment, calendar: calendar))
                reloadWidgets()
            } catch {
                onStatus("Could not update the tasks widget: \(error.localizedDescription)")
            }
        }
    }

    /// Waits for the snapshot writes queued so far (native check only).
    func waitForPublishing() async { await publishing?.value }
}

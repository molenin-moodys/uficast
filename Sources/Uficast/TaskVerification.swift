import AppKit
import UficastCore

/// `--verify-tasks`: an offscreen check of the task wiring with a temporary folder, a fake AI
/// runner and a fake clock. It never reads or writes the real Application Support folder,
/// never runs the real AI command and never asks the real widgets to reload.
@MainActor
enum TaskVerification {
    private static let filterHint = "↓ Select  ·  Tab Open/Done  ·  Esc Back"
    private static let rowsHint = "↩ Open  ·  ⌫ Done  ·  Esc Filter"
    private static let doneRowsHint = "↩ Open  ·  ⌫ Reopen  ·  Esc Filter"
    private static let cardHint = "⌫ Done  ·  Esc Back"
    /// 2027-01-10 09:00 UTC; the list is later read on 2027-01-15 08:00 UTC.
    private nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000 - 5 * 86_400 + 3_600)

    static func run() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("uficast-verify-tasks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try checkRouting()
        try checkFlow(directory: root.appendingPathComponent("flow", isDirectory: true))
        try checkProblem(directory: root.appendingPathComponent("problem", isDirectory: true))
    }

    // MARK: Routing

    /// Enter or Tab on Tasks and Add Task never reaches the Keep Awake path.
    private static func checkRouting() throws {
        try check(BuiltInRoute(.tasks) == .tasks && BuiltInRoute(.addTask) == .addTask, "routing",
                  "Tasks or Add Task is not routed to its own mode.")
        try check(BuiltInRoute(.caffeine) == .keepAwake(true) && BuiltInRoute(.decaffeine) == .keepAwake(false)
                  && BuiltInRoute(.pullRequests) == .pullRequests, "routing", "The existing built-ins changed their route.")
        let keepAwake = BuiltInCommand.allCases.filter { if case .keepAwake = BuiltInRoute($0) { true } else { false } }
        try check(keepAwake == [.caffeine, .decaffeine], "routing", "A command other than cafe/decafe changes Keep Awake.")
    }

    // MARK: Main flow

    private static func checkFlow(directory: URL) throws {
        let clock = FakeClock(start)
        let runner = FakeTaskRunner()
        let launcher = LauncherPanelController()
        launcher.taskLocale = Locale(identifier: "en_US")
        let coordinator = TaskCoordinator(directory: directory, runner: runner, launcher: launcher,
                                          now: { clock.now }, calendar: utcCalendar)
        var statuses: [String] = []
        var reloads = 0
        var scriptSubmissions = 0
        coordinator.onStatus = { statuses.append($0) }
        coordinator.reloadWidgets = { reloads += 1 }
        coordinator.command = "fake-ai-command"
        launcher.usage = [:]
        launcher.calculator = CalculatorState()
        launcher.onArgumentSubmit = { id, text in
            if !coordinator.submit(id: id, text: text) { scriptSubmissions += 1 }
        }
        let generalChanges = NSPasteboard.general.changeCount
        launcher.setEntries([LauncherEntry(id: "app:notes", name: "Notes", fileURL: URL(fileURLWithPath: "/fixture/Notes.app"))]
                            + BuiltInCommand.entries)
        coordinator.start()
        try wait("startup", "The store did not load.") { coordinator.isLoaded }
        try wait("startup", "No snapshot was written at startup.") { TaskSnapshotFile.read(from: directory) != nil && reloads >= 1 }
        try check(TaskSnapshotFile.read(from: directory)?.tasks.isEmpty == true, "startup", "The startup snapshot is not empty.")
        let snapshotFile = directory.appendingPathComponent("Widget/tasks-snapshot.json")

        // Add mode: Enter saves once, then closes; enrichment goes only to the fake runner.
        runner.answer(for: "Report for Anna", #"{"title": "Report for Anna", "due": "2027-01-15T15:00"}"#)
        launcher.show()
        launcher.probeType("t")
        coordinator.openAdd(alias: "t")
        var probe = launcher.taskProbe
        try check(probe.argumentCommandID == TaskCoordinator.addCommandID && probe.token == "t" && probe.responder == "argument"
                  && probe.hint == "↩ Save  ·  Esc Back", "add", "Add mode did not open the argument input with the t token.")
        launcher.probeArgument("   ")
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        try check(launcher.taskProbe.isVisible && !launcher.taskProbe.hintIsError, "add", "Enter with empty text did something.")
        launcher.probeArgument("Report for Anna by Friday 15:00")
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        try wait("add", "Saving did not close the launcher.") { !launcher.taskProbe.isVisible }
        try wait("add", "The task was not enriched by the fake runner.") {
            (try? storeTasks(coordinator))?.first?.enrichment == .done
        }
        var tasks = try storeTasks(coordinator)
        try check(tasks.count == 1 && tasks[0].text == "Report for Anna by Friday 15:00" && tasks[0].title == "Report for Anna"
                  && tasks[0].dueHasTime && !tasks[0].dueIsDefault, "add", "Enter did not save exactly one enriched task.")
        try check(runner.prompts.count == 1 && runner.prompts[0].contains("Report for Anna by Friday 15:00")
                  && runner.commands == ["fake-ai-command"], "add", "The AI command did not get the task text once.")
        try check(launcher.usage["builtin:addTask"]?.count == 1 && scriptSubmissions == 0, "add",
                  "Saving did not record the Add Task use, or ran a script.")
        try check(FileManager.default.fileExists(atPath: directory.appendingPathComponent("tasks.json").path), "add",
                  "tasks.json was not written.")

        // Refused adds keep the panel and the text.
        launcher.show()
        coordinator.openAdd(alias: "t")
        let long = String(repeating: "a", count: TaskItem.maximumTextLength + 1)
        launcher.probeArgument(long)
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        settle()
        probe = launcher.taskProbe
        var count = try storeTasks(coordinator).count
        try check(probe.isVisible && probe.argumentText == long && probe.hintIsError && probe.hint.contains("2,000")
                  && count == 1, "failed add", "Text over 2,000 characters was not refused in place.")
        // A failed write: the backup path is a non-empty folder, so the atomic write fails.
        let backup = directory.appendingPathComponent("tasks.backup.json")
        try FileManager.default.removeItem(at: backup)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: false)
        try Data("x".utf8).write(to: backup.appendingPathComponent("blocker"))
        launcher.probeArgument("Call Bob about the contract")
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        try wait("failed add", "A failed write did not show an error.") { launcher.taskProbe.hintIsError
            && !launcher.taskProbe.hint.contains("2,000") }
        probe = launcher.taskProbe
        count = try storeTasks(coordinator).count
        try check(probe.isVisible && probe.argumentText == "Call Bob about the contract"
                  && probe.argumentCommandID == TaskCoordinator.addCommandID && count == 1,
                  "failed add", "A failed write closed the panel or lost the text.")
        try FileManager.default.removeItem(at: backup)

        // A save that finishes after the input was replaced never closes the newer input.
        runner.answer(for: "Call Bob", #"{"title": "Call Bob", "due": "2027-01-12"}"#)
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        launcher.dismiss(restoreFocus: false)
        launcher.show()
        coordinator.openAdd(alias: "t")
        launcher.probeArgument("Newer draft")
        try wait("late add", "The save after hiding did not finish.") { (try? storeTasks(coordinator))?.count == 2 }
        settle()
        probe = launcher.taskProbe
        try check(probe.isVisible && probe.argumentText == "Newer draft", "late add", "A late save closed or changed newer input.")
        launcher.probeArgumentCommand(#selector(NSResponder.cancelOperation(_:)))
        launcher.dismiss(restoreFocus: false)

        // More fictional tasks, enriched in creation order, and one done task.
        runner.answer(for: "Send the slides", #"{"title": "Slides for Carol", "due": null}"#)
        runner.answer(for: "electricity", #"{"title": "Pay electricity bill", "due": "2027-01-11"}"#)
        for text in ["Send the slides to Carol", "Book a table for Erin", "Order printer paper", "Renew the parking permit",
                     "Plan the team lunch", "Fix the bike light", "Return Frank's book", "Pay the electricity bill"] {
            clock.advance(60)
            try add(text, coordinator: coordinator, launcher: launcher)
        }
        try wait("enrichment", "Not every task was enriched.") {
            (try? storeTasks(coordinator))?.allSatisfy { $0.enrichment == .done } == true
        }
        try check(runner.prompts.count == 10 && runner.cancels == 0, "enrichment", "The queue did not run once per task.")
        tasks = try storeTasks(coordinator)
        let bill = tasks.first { $0.text == "Pay the electricity bill" }!
        try wait("snapshot", "The open bill task is not in the snapshot.") {
            TaskSnapshotFile.read(from: directory)?.tasks.contains { $0.title == "Pay electricity bill" } == true
        }
        try storeCall(coordinator) { try await $0.complete(bill.id) }
        clock.set(Date(timeIntervalSince1970: 1_800_000_000))

        // Snapshot: at most 8 rows, urgency order, no done task, no full text.
        try wait("snapshot", "The snapshot was not rewritten after the change.") {
            (try? String(contentsOf: snapshotFile, encoding: .utf8))?.contains("electricity") == false
                && TaskSnapshotFile.read(from: directory)?.tasks.count == 8
        }
        let snapshot = TaskSnapshotFile.read(from: directory)!
        let raw = try String(contentsOf: snapshotFile, encoding: .utf8)
        try check(snapshot.tasks.prefix(3).map(\.title) == ["Call Bob", "Report for Anna", "Slides for Carol"]
                  && !raw.contains("electricity") && !raw.contains("about the contract") && !raw.contains("by Friday"),
                  "snapshot", "The snapshot order or its content is wrong.")
        try check(reloads >= 10, "snapshot", "The widgets were not asked to reload after each write.")

        // The list in urgency order.
        launcher.show()
        launcher.probeType("tt")
        coordinator.openList()
        probe = launcher.taskProbe
        try check(probe.isTaskMode && probe.token == "tt" && probe.focus == .filter && probe.hint == filterHint
                  && probe.field.isEmpty && probe.responder == "field", "list", "The list did not open in filter focus.")
        try check(Array(probe.rows.prefix(3)) == ["Call Bob", "Report for Anna", "Slides for Carol"]
                  && probe.labels.prefix(2) == ["3 d late", "Today 15:00"] && probe.selectedRow == 0
                  && probe.counts == "Open 9 · Done 1", "list", "Rows are not in urgency order: \(probe.rows) \(probe.labels)")
        let overdue = launcher.probeTaskRow(0), today = launcher.probeTaskRow(1)
        try check(overdue?.labelIsRed == true && today?.labelIsRed == false && overdue?.deleteButton == nil
                  && today?.deleteButton == nil, "list", "Overdue color or open-row × is wrong.")
        try check(launcher.usage["builtin:tasks"]?.count == 1, "list", "Opening the list did not record its use.")

        // Filter, non-empty Backspace edits the text, Down, held Backspace completes one task.
        launcher.probeType("slides")
        try check(launcher.taskProbe.rows == ["Slides for Carol"], "filter", "The filter did not narrow the list.")
        try check(!launcher.probeFieldCommand(#selector(NSResponder.deleteBackward(_:))) && launcher.taskProbe.isTaskMode,
                  "filter", "Backspace on a non-empty filter was not left to the field.")
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        probe = launcher.taskProbe
        try check(probe.focus == .rows && probe.hint == rowsHint && probe.responder == "table", "rows", "Down did not select rows.")
        launcher.probeTableKey(key(51, repeat: false))
        for _ in 0..<4 { launcher.probeTableKey(key(51, repeat: true)) }
        try wait("rows", "The held Backspace did not complete the task.") { doneTexts(coordinator).contains("Send the slides to Carol") }
        settle()
        try check(doneTexts(coordinator).count == 2, "rows", "A held Backspace in row focus completed more than one task.")
        // A later completion time, so the Done view order is unambiguous.
        clock.advance(60)
        probe = launcher.taskProbe
        try check(probe.rows.isEmpty && probe.focus == .filter && probe.emptyText == "No matching tasks"
                  && probe.counts == "Open 8 · Done 2", "rows", "The list did not follow the completion.")

        // Repeats alone never complete, in rows and in the card.
        launcher.probeType("")
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        for _ in 0..<3 { launcher.probeTableKey(key(51, repeat: true)) }
        settle()
        try check(doneTexts(coordinator).count == 2 && launcher.taskProbe.focus == .rows, "rows",
                  "A repeat-only Backspace completed a task.")
        launcher.probeTableKey(key(125, repeat: false))
        launcher.probeTableKey(key(36, repeat: false))
        probe = launcher.taskProbe
        let annaText = "Report for Anna by Friday 15:00"
        try check(probe.card?.text == annaText && probe.card?.due == "Due Today 15:00" && probe.card?.created.hasPrefix("Created ") == true
                  && probe.card?.completed == nil && probe.card?.enrichment == nil && probe.hint == cardHint && probe.responder == "card",
                  "card", "Enter did not open the card with its details.")
        launcher.probeCardKey(key(36, repeat: false))
        try check(launcher.taskProbe.card?.text == annaText, "card", "Enter on the card did something.")
        for _ in 0..<3 { launcher.probeCardKey(key(51, repeat: true)) }
        settle()
        try check(doneTexts(coordinator).count == 2 && launcher.taskProbe.card != nil, "card", "A repeat-only Backspace on the card acted.")
        launcher.probeCardKey(key(53, repeat: false))
        probe = launcher.taskProbe
        try check(probe.card == nil && probe.focus == .rows && probe.selectedRow == 1 && probe.hint == rowsHint, "card",
                  "Escape on the card did not return to the same row.")
        launcher.probeTableKey(key(36, repeat: false))
        launcher.probeCardKey(key(51, repeat: false))
        for _ in 0..<3 { launcher.probeCardKey(key(51, repeat: true)) }
        try wait("card", "Backspace on the card did not complete the task.") { doneTexts(coordinator).contains(annaText) }
        settle()
        probe = launcher.taskProbe
        try check(doneTexts(coordinator).count == 3 && probe.card == nil && probe.focus == .rows, "card",
                  "A held Backspace on the card completed more than one task or kept the card.")
        launcher.probeTableKey(key(53, repeat: false))
        try check(launcher.taskProbe.focus == .filter && launcher.taskProbe.hint == filterHint, "rows", "Escape did not return to the filter.")

        // A click into the field from rows or card focus snaps to the filter and never completes.
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        launcher.probeBeginFieldEditing()
        try check(launcher.taskProbe.focus == .filter && launcher.taskProbe.hint == filterHint, "field click",
                  "Editing the field from row focus did not return to filter focus.")
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        launcher.probeTableKey(key(36, repeat: false))
        launcher.probeBeginFieldEditing()
        try check(launcher.taskProbe.focus == .filter && launcher.taskProbe.card == nil, "field click",
                  "Editing the field from the card did not return to filter focus.")
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        try makeCurrent(key(51, repeat: true))
        try check(TaskKeyMap.isRepeat(NSApp.currentEvent), "field click", "The repeat event did not become the current event.")
        launcher.probeFieldCommand(#selector(NSResponder.deleteBackward(_:)))
        settle()
        probe = launcher.taskProbe
        try check(probe.isTaskMode && probe.focus == .filter && doneTexts(coordinator).count == 3, "filter repeat",
                  "A held Backspace through the field completed a task or left the mode.")

        // With no current key event the field command must not crash, and counts as one press.
        try makeCurrent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!)
        try check(!TaskKeyMap.isRepeat(NSApp.currentEvent), "no key event", "A non-key event was read as a repeat.")
        launcher.probeFieldCommand(#selector(NSResponder.deleteBackward(_:)))
        probe = launcher.taskProbe
        try check(!probe.isTaskMode && probe.isVisible && probe.field == "tt" && probe.token == nil
                  && doneTexts(coordinator).count == 3, "filter backspace", "Backspace on an empty filter did not leave the mode.")

        // Escape leaves the mode, back to the previous query.
        coordinator.openList()
        launcher.probeFieldCommand(#selector(NSResponder.cancelOperation(_:)))
        try check(!launcher.taskProbe.isTaskMode && launcher.taskProbe.field == "tt", "escape", "Escape did not leave the mode.")

        // Done view: Tab switches, Backspace and forward Delete reopen, only × deletes.
        coordinator.openList()
        launcher.probeFieldCommand(#selector(NSResponder.insertTab(_:)))
        probe = launcher.taskProbe
        try check(probe.view == .done && probe.rows == ["Report for Anna", "Slides for Carol", "Pay electricity bill"]
                  && probe.counts == "Open 7 · Done 3" && probe.hint == filterHint, "done",
                  "Tab did not show the Done view, newest completed first: \(probe.rows)")
        try check((0..<3).allSatisfy { launcher.probeTaskRow($0)?.deleteButton != nil && launcher.probeTaskRow($0)?.labelIsRed == false },
                  "done", "A Done row has no × button.")
        launcher.probeFieldCommand(#selector(NSResponder.moveDown(_:)))
        try check(launcher.taskProbe.hint == doneRowsHint, "done", "The Done row hint is wrong: \(launcher.taskProbe.hint)")
        launcher.probeTableKey(key(117, repeat: false))
        for _ in 0..<3 { launcher.probeTableKey(key(117, repeat: true)) }
        try wait("done", "Forward Delete did not reopen the task.") { !doneTexts(coordinator).contains(annaText) }
        settle()
        count = try storeTasks(coordinator).count
        try check(count == 10 && doneTexts(coordinator).count == 2, "done",
                  "A key deleted a task or reopened more than one.")
        let beforeDelete = try storeTasks(coordinator).count
        launcher.probeTaskRow(0)?.deleteButton?.performClick(nil)
        try wait("delete", "The × button did not delete the task.") { (try? storeTasks(coordinator))?.count == beforeDelete - 1 }
        let remaining = try storeTasks(coordinator)
        try check(!remaining.contains { $0.text == "Send the slides to Carol" } && launcher.taskProbe.rows
                  == ["Pay electricity bill"], "delete", "× deleted the wrong task.")
        launcher.probeFieldCommand(#selector(NSResponder.insertTab(_:)))
        try check(launcher.taskProbe.view == .open && launcher.probeTaskRow(0)?.deleteButton == nil, "delete",
                  "An Open row got a × button.")

        // An enrichment result while the list is open updates the row in place.
        runner.gate()
        let pendingBefore = runner.prompts.count
        runner.answer(for: "Ask Gina", #"{"title": "Ask Gina", "due": null}"#)
        launcher.dismiss(restoreFocus: false)
        try add("Ask Gina about the venue\nand the budget", coordinator: coordinator, launcher: launcher)
        try wait("enrichment", "The new task did not reach the runner.") { runner.prompts.count == pendingBefore + 1 }
        launcher.show()
        coordinator.openList()
        launcher.probeType("venue")
        try check(launcher.taskProbe.rows == ["Ask Gina about the venue"], "enrichment", "A pending task does not show its first line.")
        runner.release()
        try wait("enrichment", "A result while the list is open did not update the row.") { launcher.taskProbe.rows == ["Ask Gina"] }
        try check(launcher.taskProbe.isTaskMode && launcher.taskProbe.focus == .filter, "enrichment", "A result changed the focus.")

        // Hiding leaves the mode; late store changes and late results change nothing and reopen nothing.
        runner.gate()
        runner.answer(for: "Call Hana", #"{"title": "Call Hana", "due": null}"#)
        launcher.dismiss(restoreFocus: false)
        try add("Call Hana", coordinator: coordinator, launcher: launcher)
        try wait("late", "The new task did not reach the runner.") { runner.prompts.count == pendingBefore + 2 }
        let erin = try storeTasks(coordinator).first { $0.text == "Book a table for Erin" }!
        try storeCall(coordinator) { try await $0.complete(erin.id) }
        runner.release()
        try wait("late", "The late result was not stored.") {
            (try? storeTasks(coordinator))?.first { $0.text == "Call Hana" }?.title == "Call Hana"
        }
        settle()
        probe = launcher.taskProbe
        try check(!probe.isVisible && !probe.isTaskMode && probe.token == nil && probe.counts.isEmpty, "late",
                  "A late update or result reopened the panel or kept the mode.")
        launcher.show()
        probe = launcher.taskProbe
        try check(!probe.isTaskMode && probe.field.isEmpty && probe.token == nil && probe.hint.contains("Esc Close"), "late",
                  "Reopening did not start a clean search.")
        launcher.dismiss(restoreFocus: false)

        // A result the store cannot take is reported without the text and never retried.
        runner.gate()
        runner.answer(for: "Water", #"{"title": "Water the plants", "due": null}"#)
        try add("Water the plants for Ivan", coordinator: coordinator, launcher: launcher)
        try wait("apply failure", "The task did not reach the runner.") { runner.prompts.count == pendingBefore + 3 }
        let rowsBefore = TaskSnapshotFile.read(from: directory)?.tasks
        try Data("not json".utf8).write(to: directory.appendingPathComponent("tasks.json"))
        try storeCall(coordinator) { await $0.load() }
        runner.release()
        try wait("apply failure", "A dropped result was not reported.") {
            statuses.contains { $0.hasPrefix("A task summary was not saved: Tasks are unavailable") }
        }
        settle()
        try check(TaskSnapshotFile.read(from: directory)?.tasks == rowsBefore && runner.prompts.count == pendingBefore + 3,
                  "apply failure", "An unavailable store was published or the run was retried.")

        // Quitting stops the queue; nothing new starts afterwards.
        let stopping = coordinator.stop()
        let stopped = ResultBox<Bool>()
        Task { await stopping.value; stopped.value = true }
        try wait("stop", "Stopping did not finish.") { stopped.value == true }
        try check(runner.cancels >= 1, "stop", "Stopping did not cancel the runner.")
        launcher.show()
        coordinator.openList()
        coordinator.openAdd(alias: "t")
        try check(!launcher.taskProbe.isTaskMode && launcher.taskProbe.argumentCommandID == nil, "stop",
                  "The list or Add Task opened after stopping.")
        launcher.dismiss(restoreFocus: false)

        // Privacy: no task text in status notes or usage.
        let texts = ["Anna", "Bob", "Carol", "Erin", "Gina", "Hana", "Ivan", "electricity"]
        try check(!statuses.contains { status in texts.contains { status.contains($0) } }, "privacy",
                  "A status note contains task text: \(statuses)")
        try check(Set(launcher.usage.keys) == ["builtin:addTask", "builtin:tasks"], "privacy",
                  "Usage recorded something other than the two commands: \(launcher.usage.keys.sorted())")
        try check(NSPasteboard.general.changeCount == generalChanges, "clipboard", "The check touched the real clipboard.")
    }

    // MARK: Store problem

    private static func checkProblem(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("tasks.json")
        try Data("not json".utf8).write(to: file)
        let runner = FakeTaskRunner()
        let launcher = LauncherPanelController()
        let coordinator = TaskCoordinator(directory: directory, runner: runner, launcher: launcher,
                                          now: { start }, calendar: utcCalendar)
        var reloads = 0
        coordinator.reloadWidgets = { reloads += 1 }
        launcher.onArgumentSubmit = { id, text in _ = coordinator.submit(id: id, text: text) }
        launcher.setEntries(BuiltInCommand.entries)
        coordinator.start()
        try wait("problem", "The store did not load.") { coordinator.isLoaded }
        settle()
        try check(coordinator.problem?.contains("cannot be read") == true, "problem", "An unreadable file was not reported.")
        launcher.show()
        coordinator.openList()
        var probe = launcher.taskProbe
        try check(probe.isTaskMode && probe.problem == coordinator.problem && probe.rows.isEmpty && probe.hint == "Esc Back",
                  "problem", "The list did not show the store problem.")
        launcher.probeFieldCommand(#selector(NSResponder.cancelOperation(_:)))
        coordinator.openAdd(alias: "t")
        launcher.probeArgument("Call Bob")
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        settle()
        probe = launcher.taskProbe
        try check(probe.isVisible && probe.argumentText == "Call Bob" && probe.hintIsError && probe.hint.contains("unavailable"),
                  "problem", "Add was not refused in place while the store has a problem.")
        let contents = try Data(contentsOf: file)
        try check(contents == Data("not json".utf8) && runner.prompts.isEmpty && reloads == 0
                  && TaskSnapshotFile.read(from: directory) == nil, "problem",
                  "The unreadable file was overwritten, a snapshot was written or the AI command ran.")
        launcher.dismiss(restoreFocus: false)
    }

    // MARK: Helpers

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private static func check(_ condition: Bool, _ label: String, _ message: String) throws {
        if !condition { throw ConfigError.invalid("\(label): \(message)") }
    }

    /// Runs the main run loop until the condition holds, so main-actor tasks and actor hops finish.
    private static func wait(_ label: String, _ message: String, timeout: TimeInterval = 5, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
        try check(condition(), label, message)
    }

    /// Lets queued work finish, so a "nothing happened" check is not premature.
    private static func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }

    private static func storeTasks(_ coordinator: TaskCoordinator) throws -> [TaskItem] {
        let box = ResultBox<[TaskItem]>()
        let store = coordinator.store
        Task { box.value = await store.tasks }
        try wait("store", "Reading the store timed out.") { box.value != nil }
        return box.value!
    }

    private static func storeCall(_ coordinator: TaskCoordinator, _ body: @escaping @Sendable (TaskStore) async throws -> Void) throws {
        let box = ResultBox<String>()
        let store = coordinator.store
        Task {
            do { try await body(store); box.value = "" } catch { box.value = error.localizedDescription }
        }
        try wait("store", "A store call timed out.") { box.value != nil }
        try check(box.value == "", "store", "A store call failed: \(box.value ?? "")")
    }

    private static func doneTexts(_ coordinator: TaskCoordinator) -> [String] {
        ((try? storeTasks(coordinator)) ?? []).filter { $0.completedAt != nil }.map(\.text)
    }

    /// Adds a task the way the owner does: Add Task, the text, Enter; waits until the panel closes.
    private static func add(_ text: String, coordinator: TaskCoordinator, launcher: LauncherPanelController) throws {
        let count = try storeTasks(coordinator).count
        launcher.show()
        coordinator.openAdd(alias: "t")
        launcher.probeArgument(text)
        launcher.probeArgumentCommand(#selector(NSResponder.insertNewline(_:)))
        try wait("add", "Adding a task did not close the launcher.") { !launcher.taskProbe.isVisible }
        try check(try storeTasks(coordinator).count == count + 1, "add", "Adding a task did not save it.")
    }

    private static func key(_ code: UInt16, repeat isRepeat: Bool) -> NSEvent {
        let characters = switch code {
        case 51: "\u{8}"
        case 117: "\u{F728}"
        case 36: "\r"
        case 53: "\u{1B}"
        case 125: "\u{F701}"
        default: ""
        }
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                isARepeat: isRepeat, keyCode: code)!
    }

    /// Makes `event` the application's current event, as during real event dispatch.
    private static func makeCurrent(_ event: NSEvent) throws {
        NSApp.postEvent(event, atStart: true)
        let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)
        try check(next != nil && NSApp.currentEvent?.type == event.type, "event", "Could not make a synthetic event current.")
    }
}

@MainActor
private final class ResultBox<Value> {
    var value: Value?
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    var now: Date { lock.withLock { date } }
    func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    func set(_ value: Date) { lock.withLock { date = value } }
}

/// Answers by a fragment of the task text; a gate holds the run until `release()`.
private final class FakeTaskRunner: AITextRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(fragment: String, answer: String)] = []
    private var promptList: [String] = []
    private var commandList: [String] = []
    private var isGated = false
    private var cancelCount = 0

    var prompts: [String] { lock.withLock { promptList } }
    var commands: [String] { lock.withLock { commandList } }
    var cancels: Int { lock.withLock { cancelCount } }
    func answer(for fragment: String, _ answer: String) { lock.withLock { answers.append((fragment, answer)) } }
    func gate() { lock.withLock { isGated = true } }
    func release() { lock.withLock { isGated = false } }

    func run(command: String, prompt: String, timeout: Double) async throws -> String {
        lock.withLock {
            promptList.append(prompt)
            commandList.append(command)
        }
        while lock.withLock({ isGated }) { try await Task.sleep(for: .milliseconds(5)) }
        return lock.withLock {
            answers.last { prompt.contains($0.fragment) }?.answer ?? #"{"title": null, "due": null}"#
        }
    }

    func cancel() async { lock.withLock { cancelCount += 1 } }
}

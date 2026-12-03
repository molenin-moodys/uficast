import Foundation
import Testing
import UficastCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

private func makeTask(_ text: String, title: String? = nil, dueInDays: Double, completedAgo: Double? = nil,
                      id: UUID = UUID()) -> TaskItem {
    TaskItem(id: id, text: text, title: title, due: now.addingTimeInterval(dueInDays * day), dueHasTime: true,
             dueIsDefault: false, createdAt: now.addingTimeInterval(-10 * day),
             completedAt: completedAgo.map { now.addingTimeInterval(-$0 * day) }, enrichment: .done)
}

private struct Fixture {
    let anna = makeTask("Report for Anna", dueInDays: 1)
    let bob = makeTask("Call Bob", dueInDays: 2)
    let milk = makeTask("Buy milk", dueInDays: 3)
    var tasks: [TaskItem] { [milk, anna, bob] }
    func session() -> TaskListSession { TaskListSession(tasks: tasks, now: now, calendar: utc) }
    func rowsSession() -> TaskListSession {
        var session = session()
        _ = session.handle(.down, isRepeat: false)
        return session
    }
}

private func ids(_ session: TaskListSession) -> [UUID] { session.rows.map(\.id) }

// MARK: Initial state and rows

@Test func startsInFilterFocusWithFirstUrgentRowSelected() {
    let f = Fixture()
    let session = f.session()
    #expect(session.view == .open)
    #expect(session.focus == .filter)
    #expect(session.filter == "")
    #expect(ids(session) == [f.anna.id, f.bob.id, f.milk.id])
    #expect(session.selectedID == f.anna.id)
}

@Test func counts() {
    let f = Fixture()
    let finished = makeTask("Old chore", dueInDays: -5, completedAgo: 1)
    var session = TaskListSession(tasks: f.tasks + [finished], now: now, calendar: utc)
    #expect(session.openCount == 3)
    #expect(session.doneCount == 1)
    session.setFilter("anna")
    #expect(session.openCount == 3)
    #expect(session.doneCount == 1)
}

@Test func doneViewListsNewestCompletionFirst() {
    let older = makeTask("Pay rent", dueInDays: -9, completedAgo: 4)
    let newer = makeTask("Water plants", dueInDays: -2, completedAgo: 1)
    let open = makeTask("Call Bob", dueInDays: 2)
    var session = TaskListSession(tasks: [older, open, newer], now: now, calendar: utc)
    #expect(ids(session) == [open.id])
    _ = session.handle(.tab, isRepeat: false)
    #expect(session.view == .done)
    #expect(ids(session) == [newer.id, older.id])
    #expect(session.selectedID == newer.id)
}

// MARK: Filter focus

@Test func filterDownMovesToRows() {
    var session = Fixture().session()
    #expect(session.handle(.down, isRepeat: false) == .none)
    #expect(session.focus == .rows)
}

@Test func filterEnterOpensCardOfSelectedRow() {
    let f = Fixture()
    var session = f.session()
    #expect(session.handle(.enter, isRepeat: false) == .none)
    #expect(session.focus == .card(f.anna.id))
}

@Test func filterEscapeLeavesMode() {
    var session = Fixture().session()
    #expect(session.handle(.escape, isRepeat: false) == .leaveMode)
}

@Test func filterBackspaceLeavesModeOnlyWhenFilterIsEmpty() {
    var session = Fixture().session()
    #expect(session.handle(.backspace, isRepeat: false) == .leaveMode)
    session.setFilter("a")
    #expect(session.handle(.backspace, isRepeat: false) == .none)
    #expect(session.focus == .filter)
}

@Test func filterTabTogglesView() {
    var session = Fixture().session()
    #expect(session.handle(.tab, isRepeat: false) == .none)
    #expect(session.view == .done)
    #expect(session.focus == .filter)
    #expect(session.handle(.tab, isRepeat: false) == .none)
    #expect(session.view == .open)
}

@Test func filterOtherKeysDoNothing() {
    let f = Fixture()
    var session = f.session()
    #expect(session.handle(.up, isRepeat: false) == .none)
    #expect(session.handle(.forwardDelete, isRepeat: false) == .none)
    #expect(session.focus == .filter)
    #expect(session.selectedID == f.anna.id)
}

// MARK: Rows focus

@Test func rowsUpDownMoveSelectionClamped() {
    let f = Fixture()
    var session = f.rowsSession()
    #expect(session.handle(.up, isRepeat: false) == .none)
    #expect(session.selectedID == f.anna.id)
    #expect(session.handle(.down, isRepeat: false) == .none)
    #expect(session.selectedID == f.bob.id)
    _ = session.handle(.down, isRepeat: true)
    #expect(session.selectedID == f.milk.id)
    _ = session.handle(.down, isRepeat: true)
    #expect(session.selectedID == f.milk.id)
    _ = session.handle(.up, isRepeat: false)
    #expect(session.selectedID == f.bob.id)
}

@Test func rowsEnterOpensCard() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    #expect(session.handle(.enter, isRepeat: false) == .none)
    #expect(session.focus == .card(f.bob.id))
}

@Test func rowsEscapeReturnsToFilterKeepingSelection() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    #expect(session.handle(.escape, isRepeat: false) == .none)
    #expect(session.focus == .filter)
    #expect(session.selectedID == f.bob.id)
}

@Test func rowsBackspaceCompletesAndSelectsNextRow() {
    let f = Fixture()
    var session = f.rowsSession()
    #expect(session.handle(.backspace, isRepeat: false) == .complete(f.anna.id))
    #expect(session.selectedID == f.bob.id)
    #expect(session.focus == .rows)
}

@Test func rowsForwardDeleteCompletes() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    #expect(session.handle(.forwardDelete, isRepeat: false) == .complete(f.bob.id))
    #expect(session.selectedID == f.milk.id)
}

@Test func rowsRepeatedDeleteDoesNothing() {
    let f = Fixture()
    var session = f.rowsSession()
    #expect(session.handle(.backspace, isRepeat: true) == .none)
    #expect(session.handle(.forwardDelete, isRepeat: true) == .none)
    #expect(session.selectedID == f.anna.id)
}

@Test func rowsTabDoesNothing() {
    var session = Fixture().rowsSession()
    #expect(session.handle(.tab, isRepeat: false) == .none)
    #expect(session.view == .open)
    #expect(session.focus == .rows)
}

// MARK: Card focus

@Test func cardBackspaceCompletesAndReturnsToRows() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.handle(.backspace, isRepeat: false) == .complete(f.anna.id))
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.bob.id)
}

@Test func cardForwardDeleteCompletesAndReturnsToRows() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.handle(.forwardDelete, isRepeat: false) == .complete(f.bob.id))
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.milk.id)
}

@Test func cardRepeatedDeleteDoesNothing() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.handle(.backspace, isRepeat: true) == .none)
    #expect(session.focus == .card(f.anna.id))
}

@Test func cardEscapeReturnsToRowsWithSameSelection() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.handle(.escape, isRepeat: false) == .none)
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.bob.id)
}

@Test func cardOtherKeysDoNothing() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    for key in [TaskKey.up, .down, .enter, .tab] {
        #expect(session.handle(key, isRepeat: false) == .none)
    }
    #expect(session.focus == .card(f.anna.id))
    #expect(session.selectedID == f.anna.id)
}

// MARK: Named extra behaviours

@Test func emptyListKeysDoNothing() {
    var session = TaskListSession(tasks: [], now: now, calendar: utc)
    #expect(session.selectedID == nil)
    for key in [TaskKey.up, .down, .enter, .forwardDelete] {
        #expect(session.handle(key, isRepeat: false) == .none)
    }
    #expect(session.focus == .filter)
    #expect(session.selectedID == nil)
    #expect(session.handle(.escape, isRepeat: false) == .leaveMode)
}

@Test func completeLastRowSelectsPrevious() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.down, isRepeat: false)
    #expect(session.selectedID == f.milk.id)
    #expect(session.handle(.backspace, isRepeat: false) == .complete(f.milk.id))
    #expect(session.selectedID == f.bob.id)
}

@Test func completeOnlyRowClearsSelection() {
    let f = Fixture()
    var session = TaskListSession(tasks: [f.anna], now: now, calendar: utc)
    _ = session.handle(.down, isRepeat: false)
    #expect(session.handle(.backspace, isRepeat: false) == .complete(f.anna.id))
    #expect(session.selectedID == nil)
}

@Test func heldBackspaceCompletesAtMostOne() {
    let f = Fixture()
    var session = f.rowsSession()
    #expect(session.handle(.backspace, isRepeat: false) == .complete(f.anna.id))
    #expect(session.handle(.backspace, isRepeat: true) == .none)
    #expect(session.handle(.backspace, isRepeat: true) == .none)
    #expect(session.selectedID == f.bob.id)
}

@Test func deleteInDoneViewReopens() {
    let older = makeTask("Pay rent", dueInDays: -9, completedAgo: 4)
    let newer = makeTask("Water plants", dueInDays: -2, completedAgo: 1)
    var session = TaskListSession(tasks: [older, newer], now: now, calendar: utc)
    _ = session.handle(.tab, isRepeat: false)
    _ = session.handle(.down, isRepeat: false)
    #expect(session.handle(.backspace, isRepeat: false) == .reopen(newer.id))
    #expect(session.selectedID == older.id)
    #expect(session.handle(.forwardDelete, isRepeat: false) == .reopen(older.id))
}

@Test func filterKeepsSelectionByIDAcrossUpdate() {
    let f = Fixture()
    var session = f.session()
    session.setFilter("o")
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.down, isRepeat: false)
    let selected = session.selectedID
    #expect(session.rows.count == 2)
    #expect(selected == f.bob.id)
    #expect(selected != session.rows.first?.id)
    let extra = makeTask("Book a room", dueInDays: 0.5)
    session.update(tasks: f.tasks + [extra], now: now)
    #expect(ids(session).first == extra.id)
    #expect(session.selectedID == f.bob.id)
    #expect(session.filter == "o")
    #expect(session.focus == .rows)
}

@Test func enrichmentUpdateReordersRowsButKeepsSelectedTask() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.down, isRepeat: false)
    #expect(session.selectedID == f.bob.id)
    var enriched = f.bob
    enriched.due = now.addingTimeInterval(0.1 * day)
    enriched.title = "Phone Bob"
    session.update(tasks: [f.milk, f.anna, enriched], now: now)
    #expect(ids(session) == [f.bob.id, f.anna.id, f.milk.id])
    #expect(session.selectedID == f.bob.id)
    #expect(session.rows.first?.displayTitle == "Phone Bob")
    #expect(session.focus == .rows)
}

@Test func updateFallsBackToNeighbourWhenSelectedRowVanishes() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    #expect(session.selectedID == f.bob.id)
    session.update(tasks: [f.milk, f.anna], now: now)
    #expect(session.selectedID == f.milk.id)
    session.update(tasks: [f.anna], now: now)
    #expect(session.selectedID == f.anna.id)
    session.update(tasks: [], now: now)
    #expect(session.selectedID == nil)
    #expect(session.focus == .filter)
}

@Test func updateSelectsFirstRowWhenListWasEmpty() {
    let f = Fixture()
    var session = TaskListSession(tasks: [], now: now, calendar: utc)
    session.update(tasks: f.tasks, now: now)
    #expect(session.selectedID == f.anna.id)
}

@Test func cardClosesWhenTaskDisappears() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.focus == .card(f.anna.id))
    session.update(tasks: [f.milk, f.bob], now: now)
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.bob.id)
}

@Test func cardStaysOpenWhenAnotherTaskChanges() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    session.update(tasks: [f.milk, f.anna], now: now)
    #expect(session.focus == .card(f.anna.id))
}

@Test func tabKeepsFilterAndSwitchesView() {
    let f = Fixture()
    let finished = makeTask("Call Carol", dueInDays: -3, completedAgo: 2)
    var session = TaskListSession(tasks: f.tasks + [finished], now: now, calendar: utc)
    session.setFilter("call")
    #expect(ids(session) == [f.bob.id])
    _ = session.handle(.tab, isRepeat: false)
    #expect(session.view == .done)
    #expect(session.filter == "call")
    #expect(ids(session) == [finished.id])
    #expect(session.selectedID == finished.id)
    _ = session.handle(.tab, isRepeat: false)
    #expect(session.view == .open)
    #expect(session.filter == "call")
    #expect(session.selectedID == f.bob.id)
}

@Test func filterMatchesTextAndTitleAndWrongLayout() {
    let report = makeTask("Anna asked for quarterly numbers", title: "Report", dueInDays: 1)
    let call = makeTask("Phone Bob about invoice 42", title: "Call Bob", dueInDays: 2)
    let russian = makeTask("Купить молоко", dueInDays: 3)
    var session = TaskListSession(tasks: [report, call, russian], now: now, calendar: utc)
    session.setFilter("report")
    #expect(ids(session) == [report.id])
    session.setFilter("quarterly")
    #expect(ids(session) == [report.id])
    session.setFilter("invoice")
    #expect(ids(session) == [call.id])
    session.setFilter("vjkjrj")
    #expect(ids(session) == [russian.id])
    session.setFilter("zzzz")
    #expect(session.rows.isEmpty)
    #expect(session.selectedID == nil)
    session.setFilter("  ")
    #expect(ids(session) == [report.id, call.id, russian.id])
    #expect(session.selectedID == report.id)
}

@Test func filterTiesKeepUnfilteredOrder() {
    let first = makeTask("Call Bob", dueInDays: 1)
    let second = makeTask("Call Bob", dueInDays: 2)
    var session = TaskListSession(tasks: [second, first], now: now, calendar: utc)
    session.setFilter("call")
    #expect(ids(session) == [first.id, second.id])
}

@Test func filterBestScoreWinsOverUnfilteredOrder() {
    let scattered = makeTask("Cheese and lemons", dueInDays: 1)
    let exact = makeTask("Call Bob", dueInDays: 2)
    var session = TaskListSession(tasks: [scattered, exact], now: now, calendar: utc)
    session.setFilter("cal")
    #expect(ids(session).first == exact.id)
    #expect(session.selectedID == exact.id)
}

@Test func filterChangeSelectsFirstRow() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    session.setFilter("milk")
    #expect(ids(session) == [f.milk.id])
    #expect(session.selectedID == f.milk.id)
    session.setFilter("zzzz")
    #expect(session.focus == .filter)
    #expect(session.selectedID == nil)
}

@Test func openCardKeepsItsTaskSelectedWhenFilterStillMatches() {
    let f = Fixture()
    var session = f.rowsSession()
    _ = session.handle(.down, isRepeat: false)
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.focus == .card(f.bob.id))
    session.setFilter("o")
    #expect(ids(session).contains(f.bob.id))
    #expect(session.focus == .card(f.bob.id))
    #expect(session.selectedID == f.bob.id)
    #expect(session.handle(.escape, isRepeat: false) == .none)
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.bob.id)
}

@Test func openCardClosesWhenFilterNoLongerMatchesItsTask() {
    let f = Fixture()
    var session = f.session()
    _ = session.handle(.enter, isRepeat: false)
    #expect(session.focus == .card(f.anna.id))
    session.setFilter("milk")
    #expect(session.focus == .rows)
    #expect(session.selectedID == f.milk.id)
    session.setFilter("zzzz")
    #expect(session.focus == .filter)
    #expect(session.selectedID == nil)
}

@Test func heldBackspaceWithEmptyFilterDoesNotLeaveMode() {
    var session = Fixture().session()
    #expect(session.handle(.backspace, isRepeat: true) == .none)
}

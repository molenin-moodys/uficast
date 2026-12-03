import Foundation
import Synchronization
import Testing
import UficastCore

private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

private func utcCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("uficast-task-store-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func makeStore(_ directory: URL) -> TaskStore {
    TaskStore(directory: directory, now: { fixedNow }, calendar: utcCalendar())
}

private func taskFile(_ directory: URL) -> URL { directory.appendingPathComponent("tasks.json") }
private func backupFile(_ directory: URL) -> URL { directory.appendingPathComponent("tasks.backup.json") }

private func permissions(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

private final class Snapshots: Sendable {
    private let storage = Mutex<[[TaskItem]]>([])
    var all: [[TaskItem]] { storage.withLock { $0 } }
    func append(_ tasks: [TaskItem]) { storage.withLock { $0.append(tasks) } }
}

@Test func addPersistsAndReloads() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let task = try await store.add(text: "  Report for Anna  ")
    #expect(task.text == "Report for Anna")
    #expect(task.enrichment == .pending)
    #expect(try permissions(directory) == 0o700)
    #expect(try permissions(taskFile(directory)) == 0o600)

    let reloaded = makeStore(directory)
    await reloaded.load()
    #expect(await reloaded.problem == nil)
    let tasks = await reloaded.tasks
    #expect(tasks.count == 1)
    #expect(tasks[0].id == task.id)
    #expect(tasks[0].text == "Report for Anna")
    #expect(tasks[0].createdAt == fixedNow)
    // The pending task was interrupted by the "restart".
    #expect(tasks[0].enrichment == .failed("Interrupted"))
}

@Test func addRejectsEmptyAndTooLongText() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    await #expect(throws: TaskStoreError.emptyText) { try await store.add(text: "") }
    await #expect(throws: TaskStoreError.emptyText) { try await store.add(text: " \n\t  ") }
    await #expect(throws: TaskStoreError.textTooLong) {
        try await store.add(text: String(repeating: "a", count: TaskItem.maximumTextLength + 1))
    }
    // The limit counts characters after trimming.
    let padded = "  " + String(repeating: "b", count: TaskItem.maximumTextLength) + "\n"
    let accepted = try await store.add(text: padded)
    #expect(accepted.text.count == TaskItem.maximumTextLength)
    #expect(await store.tasks.count == 1)
}

@Test func completeReopenDeleteChangeOnlyThatTask() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let first = try await store.add(text: "Call Bob")
    let second = try await store.add(text: "Report for Anna")
    let third = try await store.add(text: "Book a room")

    try await store.complete(second.id)
    var tasks = await store.tasks
    #expect(tasks.map(\.id) == [first.id, second.id, third.id])
    #expect(tasks[0].completedAt == nil)
    #expect(tasks[1].completedAt == fixedNow)
    #expect(tasks[2].completedAt == nil)

    try await store.reopen(second.id)
    tasks = await store.tasks
    #expect(tasks.allSatisfy { $0.completedAt == nil })

    try await store.delete(first.id)
    tasks = await store.tasks
    #expect(tasks.map(\.id) == [second.id, third.id])

    await #expect(throws: TaskStoreError.notFound) { try await store.complete(first.id) }
    await #expect(throws: TaskStoreError.notFound) { try await store.reopen(first.id) }
    await #expect(throws: TaskStoreError.notFound) { try await store.delete(first.id) }
}

@Test func missingFileIsEmptyAndNoProblem() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    #expect(await store.tasks.isEmpty)
    #expect(await store.problem == nil)
    #expect(!FileManager.default.fileExists(atPath: taskFile(directory).path))
}

@Test func corruptFileSetsProblemKeepsBytesAndRefusesAdd() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let garbage = Data("{ not json".utf8)
    try garbage.write(to: taskFile(directory))
    let store = makeStore(directory)
    await store.load()
    #expect(await store.problem != nil)
    #expect(await store.tasks.isEmpty)
    await #expect(throws: TaskStoreError.self) { try await store.add(text: "Call Bob") }
    #expect(try Data(contentsOf: taskFile(directory)) == garbage)
    #expect(!FileManager.default.fileExists(atPath: backupFile(directory).path))
}

@Test func newerVersionFileIsNeverOverwritten() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let future = Data(#"{"version": 2, "tasks": [], "somethingNew": true}"#.utf8)
    try future.write(to: taskFile(directory))
    let store = makeStore(directory)
    await store.load()
    let problem = try #require(await store.problem)
    #expect(!problem.isEmpty)
    await #expect(throws: TaskStoreError.unavailable(problem)) { try await store.add(text: "Call Bob") }
    #expect(try Data(contentsOf: taskFile(directory)) == future)
}

@Test func pendingBecomeInterruptedOnLoad() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = makeStore(directory)
    await writer.load()
    let pending = try await writer.add(text: "Call Bob")
    let enriched = try await writer.add(text: "Report for Anna")
    #expect(try await writer.applyEnrichment(id: enriched.id, outcome: .success(title: "Report", due: nil, dueHasTime: false)))

    let store = makeStore(directory)
    await store.load()
    var tasks = await store.tasks
    #expect(tasks.first { $0.id == pending.id }?.enrichment == .failed("Interrupted"))
    #expect(tasks.first { $0.id == enriched.id }?.enrichment == .done)
    let afterFirstLoad = try Data(contentsOf: taskFile(directory))

    // A second load finds nothing pending and changes nothing.
    await store.load()
    tasks = await store.tasks
    #expect(tasks.first { $0.id == pending.id }?.enrichment == .failed("Interrupted"))
    #expect(try Data(contentsOf: taskFile(directory)) == afterFirstLoad)

    // The interrupted state is persisted.
    let reloaded = makeStore(directory)
    await reloaded.load()
    #expect(await reloaded.tasks.first { $0.id == pending.id }?.enrichment == .failed("Interrupted"))
}

@Test func applyEnrichmentSkipsDeletedAndNonPending() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let deleted = try await store.add(text: "Call Bob")
    try await store.delete(deleted.id)
    #expect(try await store.applyEnrichment(id: deleted.id, outcome: .failure("No AI")) == false)

    let task = try await store.add(text: "Report for Anna")
    #expect(try await store.applyEnrichment(id: task.id, outcome: .failure("No AI")))
    #expect(await store.tasks.first?.enrichment == .failed("No AI"))
    // No longer pending: a late second outcome is dropped.
    #expect(try await store.applyEnrichment(id: task.id, outcome: .success(title: "Late", due: nil, dueHasTime: false)) == false)
    #expect(await store.tasks.first?.title == nil)
}

@Test func successKeepsDefaultDueWhenNoDue() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let task = try await store.add(text: "Report for Anna")
    #expect(try await store.applyEnrichment(id: task.id, outcome: .success(title: "Anna report", due: nil, dueHasTime: true)))
    let updated = try #require(await store.tasks.first)
    #expect(updated.title == "Anna report")
    #expect(updated.enrichment == .done)
    #expect(updated.due == task.due)
    #expect(updated.dueIsDefault)
    #expect(!updated.dueHasTime)
}

@Test func successWithDueClearsDefaultFlag() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let task = try await store.add(text: "Report for Anna")
    let due = fixedNow.addingTimeInterval(3 * 86_400)
    #expect(try await store.applyEnrichment(id: task.id, outcome: .success(title: "Anna report", due: due, dueHasTime: true)))
    let updated = try #require(await store.tasks.first)
    #expect(updated.due == due)
    #expect(updated.dueHasTime)
    #expect(!updated.dueIsDefault)
    #expect(updated.enrichment == .done)

    let reloaded = makeStore(directory)
    await reloaded.load()
    let persisted = try #require(await reloaded.tasks.first)
    #expect(persisted.due == due)
    #expect(!persisted.dueIsDefault)
}

@Test func observerGetsCurrentThenEveryChange() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    let existing = try await store.add(text: "Call Bob")

    let snapshots = Snapshots()
    await store.observe { snapshots.append($0) }
    #expect(snapshots.all.map { $0.map(\.id) } == [[existing.id]])

    let added = try await store.add(text: "Report for Anna")
    try await store.complete(existing.id)
    _ = try await store.applyEnrichment(id: added.id, outcome: .failure("No AI"))
    try await store.reopen(existing.id)
    try await store.delete(added.id)
    #expect(snapshots.all.count == 6)
    #expect(snapshots.all.last?.map(\.id) == [existing.id])

    // Rejected input is not a change.
    _ = try? await store.add(text: "")
    #expect(snapshots.all.count == 6)
}

@Test func backupHoldsPreviousContent() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = makeStore(directory)
    await store.load()
    _ = try await store.add(text: "Call Bob")
    let afterFirst = try Data(contentsOf: taskFile(directory))
    // The first save has nothing earlier, so the backup holds the same new data.
    #expect(try Data(contentsOf: backupFile(directory)) == afterFirst)

    _ = try await store.add(text: "Report for Anna")
    #expect(try Data(contentsOf: backupFile(directory)) == afterFirst)
    #expect(try Data(contentsOf: taskFile(directory)) != afterFirst)
    #expect(try permissions(backupFile(directory)) == 0o600)
}

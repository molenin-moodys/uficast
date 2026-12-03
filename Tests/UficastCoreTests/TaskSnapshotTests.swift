import Foundation
import Testing
import UficastCore

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private let now = Date(timeIntervalSince1970: 1_796_302_800) // 2026-12-03 13:00 UTC

private func day(_ offset: Int) -> Date {
    utc.date(byAdding: .day, value: offset, to: utc.startOfDay(for: now))!
}

private func task(_ text: String, title: String? = nil, due: Date, hasTime: Bool = false,
                  createdAt: Date = Date(timeIntervalSince1970: 0), done: Bool = false) -> TaskItem {
    TaskItem(id: UUID(), text: text, title: title, due: due, dueHasTime: hasTime, dueIsDefault: false,
             createdAt: createdAt, completedAt: done ? now : nil, enrichment: .done)
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("uficast-snapshot-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func snapshotHasOnlyTitlesAndDatesAndAtMostEightOpenTasks() async throws {
    let longText = String(repeating: "Secret body for Anna ", count: 20)
    var tasks: [TaskItem] = (0..<12).map { index in
        task("\(longText)\(index)", title: "Open title \(index)", due: day(index))
    }
    tasks += (0..<3).map { index in task("\(longText)done\(index)", title: "Done title \(index)", due: day(index), done: true) }
    let snapshot = TaskSnapshot.make(open: tasks, now: now, calendar: utc)
    #expect(snapshot.version == TaskSnapshot.currentVersion)
    #expect(snapshot.generatedAt == now)
    #expect(snapshot.tasks.count == 8)
    #expect(TaskSnapshot.maximumRows == 8)

    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    try await TaskSnapshotPublisher(directory: directory).publish(snapshot)
    let json = try String(contentsOf: directory.appendingPathComponent("Widget/tasks-snapshot.json"), encoding: .utf8)
    #expect(!json.contains("Secret body"))
    #expect(!json.contains("Done title"))
    #expect(!json.contains("Open title 8"))
    #expect(json.contains("Open title 0"))
}

@Test func snapshotUsesUrgencyOrderAndRowFields() {
    let late = task("Late", title: "Late one", due: day(5))
    let timed = task("Timed", title: "Timed one", due: day(2).addingTimeInterval(9 * 3600), hasTime: true)
    let overdue = task("Old", title: "Old one", due: day(-3))
    let defensive = task("Done", title: "Done one", due: day(-9), done: true)
    let snapshot = TaskSnapshot.make(open: [late, timed, defensive, overdue], now: now, calendar: utc)
    #expect(snapshot.tasks.map(\.title) == ["Old one", "Timed one", "Late one"])
    #expect(snapshot.tasks[0].dueDay == day(-3))
    #expect(snapshot.tasks[0].overdueAfter == day(-2))
    #expect(snapshot.tasks[1].dueDay == day(2))
    #expect(snapshot.tasks[1].overdueAfter == day(2).addingTimeInterval(9 * 3600))
}

@Test func widgetDayLabelBounds() {
    #expect(WidgetDayLabel.text(daysLeft: 0) == "0d")
    #expect(WidgetDayLabel.text(daysLeft: 1) == "1d")
    #expect(WidgetDayLabel.text(daysLeft: 6) == "6d")
    #expect(WidgetDayLabel.text(daysLeft: -2) == "-2d")
    #expect(WidgetDayLabel.text(daysLeft: 99) == "99d")
    #expect(WidgetDayLabel.text(daysLeft: 100) == "99d+")
    #expect(WidgetDayLabel.text(daysLeft: 5000) == "99d+")
    #expect(WidgetDayLabel.text(daysLeft: -99) == "-99d")
    #expect(WidgetDayLabel.text(daysLeft: -100) == "-99d")
    #expect(WidgetDayLabel.text(daysLeft: -5000) == "-99d")
}

@Test func publisherWritesAtomicallyIntoWidgetFolder() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let publisher = TaskSnapshotPublisher(directory: directory)
    let first = TaskSnapshot.make(open: [task("A", title: "First", due: day(1))], now: now, calendar: utc)
    let second = TaskSnapshot.make(open: [task("B", title: "Second", due: day(2))], now: now, calendar: utc)
    try await publisher.publish(first)
    try await publisher.publish(second)

    let folder = directory.appendingPathComponent(TaskSnapshotFile.folderName, isDirectory: true)
    let file = folder.appendingPathComponent(TaskSnapshotFile.fileName)
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [TaskSnapshotFile.fileName])
    #expect(TaskSnapshotFile.read(from: directory) == second)
}

@Test func readReturnsNilForMissingCorruptAndUnknownVersion() async throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(TaskSnapshotFile.read(from: directory) == nil)

    let folder = directory.appendingPathComponent(TaskSnapshotFile.folderName, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(TaskSnapshotFile.fileName)
    try Data("not json".utf8).write(to: file)
    #expect(TaskSnapshotFile.read(from: directory) == nil)

    let publisher = TaskSnapshotPublisher(directory: directory)
    var snapshot = TaskSnapshot.make(open: [task("A", title: "First", due: day(1))], now: now, calendar: utc)
    snapshot.version = TaskSnapshot.currentVersion + 1
    try await publisher.publish(snapshot)
    #expect(TaskSnapshotFile.read(from: directory) == nil)

    snapshot.version = TaskSnapshot.currentVersion
    try await publisher.publish(snapshot)
    #expect(TaskSnapshotFile.read(from: directory) == snapshot)
}

@Test func sharedFileImportsOnlyFoundation() throws {
    let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/UficastCore/TaskSnapshot.swift")
    let text = try String(contentsOf: source, encoding: .utf8)
    let imports = text.split(separator: "\n", omittingEmptySubsequences: true)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { $0.hasPrefix("import ") || $0.hasPrefix("@testable import ") || $0.hasPrefix("@_exported import ") }
    #expect(imports == ["import Foundation"])
}

private func snapshot(overdue: [Date]) -> TaskSnapshot {
    TaskSnapshot(generatedAt: now, tasks: overdue.enumerated().map {
        TaskSnapshot.Row(title: "Row \($0.offset)", dueDay: day(0), overdueAfter: $0.element)
    })
}

@Test func timelineStartsWithNowAndIncludesNextLocalMidnight() {
    let dates = snapshot(overdue: []).timelineDates(now: now, calendar: utc, slice: 0..<4)
    #expect(dates == [now, day(1)])
    #expect(TaskSnapshot(generatedAt: now, tasks: []).timelineDates(now: now, calendar: utc, slice: 0..<4) == [now, day(1)])
}

@Test func timelineKeepsOnlyOverdueMomentsWithinTwentyFourHours() {
    let soon = now.addingTimeInterval(3600)
    let edge = now.addingTimeInterval(24 * 3600)
    let result = snapshot(overdue: [now.addingTimeInterval(-60), now, soon, edge, edge.addingTimeInterval(1)])
        .timelineDates(now: now, calendar: utc, slice: 0..<8)
    #expect(result == [now, soon, day(1), edge])
}

@Test func timelineIsSortedDeduplicatedAndUsesOnlyTheSlice() {
    let early = now.addingTimeInterval(600)
    let late = now.addingTimeInterval(7200)
    let other = now.addingTimeInterval(1800)
    let rows = snapshot(overdue: [late, early, early, day(1), other])
    #expect(rows.timelineDates(now: now, calendar: utc, slice: 0..<4) == [now, early, late, day(1)])
    #expect(rows.timelineDates(now: now, calendar: utc, slice: 4..<8) == [now, other, day(1)])
    #expect(rows.timelineDates(now: now, calendar: utc, slice: 8..<12) == [now, day(1)])
}

@Test func timelineIsCapped() {
    let many = snapshot(overdue: (1...20).map { now.addingTimeInterval(Double($0) * 60) })
    let result = many.timelineDates(now: now, calendar: utc, slice: 0..<20)
    #expect(result.count == TaskSnapshot.maximumTimelineEntries)
    #expect(result.first == now)
    #expect(result == result.sorted())
    #expect(many.timelineDates(now: now, calendar: utc, slice: 0..<20, maximum: 3).count == 3)
}

@Test func timelineMidnightFollowsDaylightSavingTime() {
    var berlin = Calendar(identifier: .gregorian)
    berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
    // 2027-03-27 12:00 Berlin; the next day has only 23 hours.
    let before = berlin.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 12))!
    let midnight = TaskSnapshot.nextMidnight(after: before, calendar: berlin)!
    #expect(berlin.dateComponents([.year, .month, .day, .hour, .minute], from: midnight)
        == DateComponents(year: 2027, month: 3, day: 28, hour: 0, minute: 0))
    let after = berlin.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 12))!
    let next = TaskSnapshot.nextMidnight(after: after, calendar: berlin)!
    #expect(next.timeIntervalSince(midnight) == 23 * 3600)
    let dates = snapshot(overdue: []).timelineDates(now: before, calendar: berlin, slice: 0..<4)
    #expect(dates == [before, midnight])
}

@Test func rowTurnsOverdueExactlyAtTheBoundary() {
    let boundary = now.addingTimeInterval(3600)
    let row = TaskSnapshot.Row(title: "Call Bob", dueDay: day(0), overdueAfter: boundary)
    #expect(!row.isOverdue(at: boundary.addingTimeInterval(-1)))
    #expect(row.isOverdue(at: boundary))
    #expect(row.isOverdue(at: boundary.addingTimeInterval(1)))
}

@Test func everyTimelineDateForAnOverdueMomentShowsTheRowOverdue() {
    let moments = [now.addingTimeInterval(600), day(1), now.addingTimeInterval(20 * 3600)]
    let source = snapshot(overdue: moments)
    let dates = source.timelineDates(now: now, calendar: utc, slice: 0..<4)
    for row in source.tasks {
        #expect(dates.contains(row.overdueAfter))
        #expect(row.isOverdue(at: row.overdueAfter))
        #expect(!row.isOverdue(at: now))
    }
}

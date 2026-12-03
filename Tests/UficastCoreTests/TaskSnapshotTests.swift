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

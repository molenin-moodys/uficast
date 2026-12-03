import Darwin
import Foundation
import SwiftUI
import WidgetKit

// Compiled by `scripts/build.sh` together with `Sources/UficastCore/TaskSnapshot.swift` (the only shared file).
// The widget is sandboxed and read-only: it never writes anything.

struct TasksEntry: TimelineEntry {
    let date: Date
    /// nil when the snapshot file is missing or unreadable.
    let snapshot: TaskSnapshot?
}

struct TasksProvider: TimelineProvider {
    /// The first or last four rows of the urgency order.
    let slice: Range<Int>

    func placeholder(in context: Context) -> TasksEntry {
        TasksEntry(date: Date(), snapshot: Self.sampleSnapshot(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (TasksEntry) -> Void) {
        let now = Date()
        let snapshot = context.isPreview ? Self.sampleSnapshot(now: now) : Self.readSnapshot()
        completion(TasksEntry(date: now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TasksEntry>) -> Void) {
        let now = Date()
        let snapshot = Self.readSnapshot()
        let calendar = Calendar.current
        // The view computes days left and the overdue color from `entry.date`, so entries at midnight and
        // at each overdue moment keep the rows right without a new snapshot.
        let dates = snapshot?.timelineDates(now: now, calendar: calendar, slice: slice)
            ?? [now] + (TaskSnapshot.nextMidnight(after: now, calendar: calendar).map { [$0] } ?? [])
        let entries = dates.map { TasksEntry(date: $0, snapshot: snapshot) }
        let quarterHour = now.addingTimeInterval(15 * 60)
        let midnight = TaskSnapshot.nextMidnight(after: now, calendar: calendar) ?? quarterHour
        completion(Timeline(entries: entries, policy: .after(min(quarterHour, midnight))))
    }

    /// The sandbox home is the extension container, so the real home comes from the user database.
    static func readSnapshot() -> TaskSnapshot? {
        guard let entry = getpwuid(getuid()), let homePath = entry.pointee.pw_dir else { return nil }
        let directory = URL(fileURLWithPath: String(cString: homePath), isDirectory: true)
            .appendingPathComponent("Library/Application Support/Uficast", isDirectory: true)
        return TaskSnapshotFile.read(from: directory)
    }

    /// Fictional rows for the widget gallery.
    static func sampleSnapshot(now: Date) -> TaskSnapshot {
        let today = Calendar.current.startOfDay(for: now)
        func row(_ title: String, daysLeft: Int) -> TaskSnapshot.Row {
            let day = Calendar.current.date(byAdding: .day, value: daysLeft, to: today) ?? today
            let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
            return TaskSnapshot.Row(title: title, dueDay: day, overdueAfter: end)
        }
        let first = [
            row("Report for Anna", daysLeft: 1),
            row("Call Bob", daysLeft: -2),
            row("Review the release PR before the demo", daysLeft: 3),
            row("Pay invoice", daysLeft: 6),
        ]
        let second = [
            row("Book flights to Berlin", daysLeft: 8),
            row("Send the signed contract", daysLeft: 9),
            row("Plan the team lunch", daysLeft: 12),
            row("Renew the parking permit", daysLeft: 20),
        ]
        return TaskSnapshot(generatedAt: now, tasks: first + second)
    }
}

struct Ring: View {
    let overdue: Bool

    var body: some View {
        Circle()
            .strokeBorder(overdue ? Color.red : Color.secondary, lineWidth: 1.2)
            .frame(width: 7, height: 7)
    }
}

struct TaskRowView: View {
    let row: TaskSnapshot.Row
    let now: Date

    private var overdue: Bool { now > row.overdueAfter }

    private var label: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: row.dueDay)).day ?? 0
        return WidgetDayLabel.text(daysLeft: days)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 3) {
            Ring(overdue: overdue).padding(.top, 5).padding(.trailing, 1)
            Text(row.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(overdue ? Color.red : Color.secondary)
                .lineLimit(1)
                .padding(.top, 3)
        }
    }
}

struct TasksWidgetView: View {
    let entry: TasksEntry
    let slice: Range<Int>
    /// Only the first widget shows the hint when there is no snapshot.
    let showsOpenHint: Bool

    private var rows: [TaskSnapshot.Row] {
        guard let tasks = entry.snapshot?.tasks, slice.lowerBound < tasks.count else { return [] }
        return Array(tasks[slice.lowerBound..<min(slice.upperBound, tasks.count)])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if entry.snapshot == nil {
                if showsOpenHint {
                    Text("Open Uficast")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(rows.indices, id: \.self) { index in
                    TaskRowView(row: rows[index], now: entry.date)
                }
            }
        }
        .padding(.leading, 4).padding(.trailing, 4).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct UficastTasksA: Widget {
    private static let slice = 0..<4

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UficastTasksA", provider: TasksProvider(slice: Self.slice)) { entry in
            TasksWidgetView(entry: entry, slice: Self.slice, showsOpenHint: true)
        }
        .configurationDisplayName("Tasks 1–4")
        .description("The four most urgent open tasks.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct UficastTasksB: Widget {
    private static let slice = 4..<8

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UficastTasksB", provider: TasksProvider(slice: Self.slice)) { entry in
            TasksWidgetView(entry: entry, slice: Self.slice, showsOpenHint: false)
        }
        .configurationDisplayName("Tasks 5–8")
        .description("The next four open tasks.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

@main
struct UficastTasksWidgetBundle: WidgetBundle {
    var body: some Widget {
        UficastTasksA()
        UficastTasksB()
    }
}

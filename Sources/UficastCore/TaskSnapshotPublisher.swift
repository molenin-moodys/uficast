import Foundation

extension TaskSnapshot {
    /// The snapshot of the most urgent open tasks: display titles and dates only, at most `maximumRows`.
    public static func make(open: [TaskItem], now: Date, calendar: Calendar) -> TaskSnapshot {
        let rows = TaskOrder.urgency(open.filter { $0.completedAt == nil }, calendar: calendar)
            .prefix(maximumRows)
            .map { Row(title: $0.displayTitle, dueDay: calendar.startOfDay(for: $0.due),
                       overdueAfter: $0.deadline(calendar: calendar)) }
        return TaskSnapshot(generatedAt: now, tasks: rows)
    }
}

public actor TaskSnapshotPublisher {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Writes `<directory>/Widget/tasks-snapshot.json` atomically.
    public func publish(_ snapshot: TaskSnapshot) throws {
        let data = try TaskSnapshotFile.makeEncoder().encode(snapshot)
        let files = FileManager.default
        let folder = directory.appendingPathComponent(TaskSnapshotFile.folderName, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let file = folder.appendingPathComponent(TaskSnapshotFile.fileName)
        try data.write(to: file, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

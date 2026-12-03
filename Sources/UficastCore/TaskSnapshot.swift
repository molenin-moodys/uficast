import Foundation

// This file is also compiled on its own into the widget extension. Keep it free of other UficastCore types.

/// What the widget draws: titles and dates of the most urgent open tasks, nothing else.
public struct TaskSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumRows = 8

    public struct Row: Codable, Equatable, Sendable {
        public var title: String
        /// Start of the due day in the calendar of the app; the widget computes the days left from it.
        public var dueDay: Date
        /// The moment the task becomes overdue; the widget colors the row red after it.
        public var overdueAfter: Date

        public init(title: String, dueDay: Date, overdueAfter: Date) {
            self.title = title
            self.dueDay = dueDay
            self.overdueAfter = overdueAfter
        }
    }

    public var version: Int
    public var generatedAt: Date
    public var tasks: [Row]

    public init(version: Int = TaskSnapshot.currentVersion, generatedAt: Date, tasks: [Row]) {
        self.version = version
        self.generatedAt = generatedAt
        self.tasks = tasks
    }
}

public enum WidgetDayLabel {
    /// `0d`, `1d`, `-2d`; `99d+` beyond 99 days and `-99d` below -99.
    public static func text(daysLeft: Int) -> String {
        if daysLeft > 99 { return "99d+" }
        if daysLeft < -99 { return "-99d" }
        return "\(daysLeft)d"
    }
}

public enum TaskSnapshotFile {
    public static let folderName = "Widget"
    public static let fileName = "tasks-snapshot.json"

    /// The snapshot in `<directory>/Widget/tasks-snapshot.json`; nil when it is missing, unreadable or of another version.
    public static func read(from directory: URL) -> TaskSnapshot? {
        let url = directory.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? makeDecoder().decode(TaskSnapshot.self, from: data),
              snapshot.version == TaskSnapshot.currentVersion else { return nil }
        return snapshot
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

import Foundation

public struct TaskItem: Codable, Identifiable, Equatable, Sendable {
    public enum Enrichment: Equatable, Sendable {
        case pending
        case done
        case failed(String)
    }

    public static let maximumTextLength = 2000
    static let displayTitleLength = 60
    static let defaultDueDays = 7

    public var id: UUID
    public var text: String
    public var title: String?
    public var due: Date
    public var dueHasTime: Bool
    public var dueIsDefault: Bool
    public var createdAt: Date
    public var completedAt: Date?
    public var enrichment: Enrichment

    public init(id: UUID, text: String, title: String?, due: Date, dueHasTime: Bool, dueIsDefault: Bool,
                createdAt: Date, completedAt: Date?, enrichment: Enrichment) {
        self.id = id
        self.text = text
        self.title = title
        self.due = due
        self.dueHasTime = dueHasTime
        self.dueIsDefault = dueIsDefault
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.enrichment = enrichment
    }

    /// A new open task: the text is trimmed, the due is the start of the local day seven days ahead.
    public static func new(text: String, now: Date, calendar: Calendar) -> TaskItem {
        let today = calendar.startOfDay(for: now)
        let due = calendar.date(byAdding: .day, value: defaultDueDays, to: today) ?? today
        return TaskItem(id: UUID(), text: text.trimmingCharacters(in: .whitespacesAndNewlines), title: nil,
                        due: due, dueHasTime: false, dueIsDefault: true, createdAt: now, completedAt: nil,
                        enrichment: .pending)
    }

    /// `title`, otherwise the first line of `text` cut to 60 characters.
    public var displayTitle: String {
        if let title { return title }
        return String(text.prefix { !$0.isNewline }.prefix(Self.displayTitleLength))
    }

    /// The moment the task becomes overdue: the due time, or the start of the day after a date-only due.
    public func deadline(calendar: Calendar) -> Date {
        if dueHasTime { return due }
        let day = calendar.startOfDay(for: due)
        return calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }

    public func isOverdue(now: Date, calendar: Calendar) -> Bool {
        let deadline = deadline(calendar: calendar)
        return dueHasTime ? now > deadline : now >= deadline
    }

    /// Calendar days from today to the due day; negative when the due day has passed.
    public func daysLeft(now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        let dueDay = calendar.startOfDay(for: due)
        return calendar.dateComponents([.day], from: today, to: dueDay).day ?? 0
    }
}

extension TaskItem.Enrichment: Codable {
    private enum CodingKeys: String, CodingKey { case state, message }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .state) {
        case "pending": self = .pending
        case "done": self = .done
        case "failed": self = .failed(try container.decodeIfPresent(String.self, forKey: .message) ?? "")
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: container,
                                                   debugDescription: "Unknown enrichment state \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pending: try container.encode("pending", forKey: .state)
        case .done: try container.encode("done", forKey: .state)
        case .failed(let message):
            try container.encode("failed", forKey: .state)
            try container.encode(message, forKey: .message)
        }
    }
}

public enum TaskOrder {
    /// Open tasks, most urgent first: deadline ascending, then creation time, then id.
    public static func urgency(_ open: [TaskItem], calendar: Calendar) -> [TaskItem] {
        open.map { (task: $0, deadline: $0.deadline(calendar: calendar)) }
            .sorted { left, right in
                if left.deadline != right.deadline { return left.deadline < right.deadline }
                if left.task.createdAt != right.task.createdAt { return left.task.createdAt < right.task.createdAt }
                return left.task.id.uuidString < right.task.id.uuidString
            }
            .map(\.task)
    }
}

public struct TaskDueLabel: Equatable, Sendable {
    public var text: String
    public var isOverdue: Bool

    public init(text: String, isOverdue: Bool) {
        self.text = text
        self.isOverdue = isOverdue
    }

    /// Launcher label: "N d late", "Today", "Tomorrow", a weekday within 6 days, otherwise "Dec 12".
    /// A time follows when the due has one ("Fri 15:00"). A timed due earlier today is overdue
    /// and keeps its "Today 09:00" text.
    public static func launcher(_ task: TaskItem, now: Date, calendar: Calendar, locale: Locale) -> TaskDueLabel {
        let overdue = task.isOverdue(now: now, calendar: calendar)
        let days = task.daysLeft(now: now, calendar: calendar)
        if days < 0 { return TaskDueLabel(text: "\(-days) d late", isOverdue: true) }
        var text: String
        switch days {
        case 0: text = "Today"
        case 1: text = "Tomorrow"
        case 2...6: text = formatted(task.due, template: "EEE", calendar: calendar, locale: locale)
        default: text = formatted(task.due, template: "MMMd", calendar: calendar, locale: locale)
        }
        if task.dueHasTime {
            text += " " + formatted(task.due, format: "HH:mm", calendar: calendar, locale: locale)
        }
        return TaskDueLabel(text: text, isOverdue: overdue)
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = makeFormatter(calendar: calendar, locale: locale)
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    private static func formatted(_ date: Date, format: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = makeFormatter(calendar: calendar, locale: locale)
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func makeFormatter(calendar: Calendar, locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        return formatter
    }
}

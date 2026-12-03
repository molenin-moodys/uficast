import Foundation

public struct LauncherEntry: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case application, script, link, builtIn, calculator, history, pullRequest, task
        public var title: String {
            switch self {
            case .application: "Application"
            case .script: "Script"
            case .link: "Link"
            case .builtIn: "Command"
            case .calculator: "Calculator"
            case .history: "History"
            case .pullRequest: "Pull Request"
            case .task: "Task"
            }
        }
    }
    public var id: String
    public var name: String
    public var kind: Kind
    public var fileURL: URL
    public var alias: String?
    public var isEnabled: Bool
    /// False makes the alias match only exactly, never as a prefix of the query.
    public var matchesAliasByPrefix: Bool

    public init(id: String, name: String, kind: Kind = .application, fileURL: URL,
                alias: String? = nil, isEnabled: Bool = true, matchesAliasByPrefix: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.fileURL = fileURL
        self.alias = alias
        self.isEnabled = isEnabled
        self.matchesAliasByPrefix = matchesAliasByPrefix
    }
}

public struct UsageRecord: Codable, Equatable, Sendable {
    public var count: Int
    public var lastUsed: Date
    public init(count: Int = 0, lastUsed: Date = .distantPast) {
        self.count = count
        self.lastUsed = lastUsed
    }

    public mutating func record(at date: Date = Date()) {
        count += 1
        lastUsed = date
    }
}

public enum SearchText {
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
}

extension LauncherEntry {
    /// A row of the launcher task list: the display title and the due (or completion) label.
    /// The id holds only the task id, so task text never reaches usage records.
    public static func task(_ task: TaskItem, label: TaskDueLabel) -> LauncherEntry {
        LauncherEntry(id: "task:\(task.id.uuidString)", name: task.displayTitle, kind: .task,
                      fileURL: URL(string: "uficast://task/\(task.id.uuidString)")!, alias: label.text)
    }
}

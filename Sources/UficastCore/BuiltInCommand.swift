import Foundation

public enum BuiltInCommand: String, CaseIterable, Sendable {
    case caffeine, decaffeine
    case pullRequests = "gh"
    case tasks, addTask

    public init?(entryID: String) {
        guard entryID.hasPrefix("builtin:") else { return nil }
        self.init(rawValue: String(entryID.dropFirst("builtin:".count)))
    }

    public var keepsAwake: Bool { self == .caffeine }
    public var symbolName: String {
        switch self {
        case .caffeine: "cup.and.saucer.fill"
        case .decaffeine: "zzz"
        case .pullRequests: "arrow.triangle.pull"
        case .tasks: "checklist"
        case .addTask: "text.badge.plus"
        }
    }
    public var entry: LauncherEntry { entry(taskAliases: .defaults) }
    public func entry(taskAliases: TaskAliases) -> LauncherEntry {
        LauncherEntry(id: "builtin:\(rawValue)", name: displayName, kind: .builtIn,
                      fileURL: URL(string: "uficast://command/\(rawValue)")!,
                      alias: alias(taskAliases), matchesAliasByPrefix: matchesAliasByPrefix)
    }
    private var matchesAliasByPrefix: Bool {
        switch self {
        case .caffeine, .decaffeine: true
        case .pullRequests, .tasks, .addTask: false
        }
    }
    private var displayName: String {
        switch self {
        case .caffeine, .decaffeine: rawValue
        case .pullRequests: "GitHub Pull Requests"
        case .tasks: "Tasks"
        case .addTask: "Add Task"
        }
    }
    private func alias(_ taskAliases: TaskAliases) -> String {
        switch self {
        case .caffeine: "cafe"
        case .decaffeine: "decafe"
        case .pullRequests: "gh"
        case .tasks: taskAliases.list
        case .addTask: taskAliases.add
        }
    }
    public static var entries: [LauncherEntry] { entries(taskAliases: .defaults) }
    public static func entries(taskAliases: TaskAliases) -> [LauncherEntry] {
        allCases.map { $0.entry(taskAliases: taskAliases) }
    }
}

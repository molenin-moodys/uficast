import Foundation

/// The two exact-match launcher aliases of the built-in task commands.
public struct TaskAliases: Codable, Equatable, Sendable {
    public var list: String
    public var add: String

    public static let defaults = TaskAliases(list: "tt", add: "t")

    public init(list: String, add: String) {
        self.list = list
        self.add = add
    }

    public func validate() throws {
        for alias in [list, add] {
            guard !alias.isEmpty, !alias.contains(where: { $0.isWhitespace || $0 == "\0" }) else {
                throw ConfigError.invalid("Aliases must be nonempty and contain no whitespace.")
            }
        }
        guard SearchText.normalize(list) != SearchText.normalize(add) else {
            throw ConfigError.invalid("The task list and add task aliases must be different.")
        }
    }
}

import Foundation

public enum TaskStoreError: Error, LocalizedError, Equatable {
    case emptyText
    case textTooLong
    case unavailable(String)
    case notFound

    public var errorDescription: String? {
        switch self {
        case .emptyText: "The task text is empty."
        case .textTooLong: "The task text is longer than \(TaskItem.maximumTextLength) characters."
        case .unavailable(let reason): "Tasks are unavailable: \(reason)"
        case .notFound: "The task no longer exists."
        }
    }
}

/// What the AI enrichment of one task produced. A success applies `title`, and `due` only when it is non-nil.
public enum TaskEnrichmentOutcome: Equatable, Sendable {
    case success(title: String?, due: Date?, dueHasTime: Bool)
    case failure(String)
}

public actor TaskStore {
    static let fileVersion = 1
    static let interruptedMessage = "Interrupted"

    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("tasks.json") }
    public var backupURL: URL { directory.appendingPathComponent("tasks.backup.json") }

    /// Set when `tasks.json` is unreadable or written by a newer version; that file is then left untouched.
    public private(set) var problem: String?
    /// All tasks in insertion order.
    public private(set) var tasks: [TaskItem] = []

    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private var observers: [@Sendable ([TaskItem]) -> Void] = []

    private struct VersionProbe: Decodable { var version: Int }
    private struct Envelope: Codable {
        var version: Int
        var tasks: [TaskItem]
    }

    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .autoupdatingCurrent) {
        self.directory = directory
        self.now = now
        self.calendar = calendar
    }

    /// Reads `tasks.json`; never throws. Tasks still pending were cut off by the last exit and become failed.
    public func load() async {
        problem = nil
        tasks = []
        defer { notify() }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let loaded: [TaskItem]
        do {
            let data = try Data(contentsOf: fileURL)
            let version = try Self.decoder().decode(VersionProbe.self, from: data).version
            guard version <= Self.fileVersion else {
                problem = "tasks.json was written by a newer version of Uficast (format \(version))."
                return
            }
            loaded = try Self.decoder().decode(Envelope.self, from: data).tasks
        } catch {
            problem = "tasks.json cannot be read: \(error.localizedDescription)"
            return
        }
        var changed = false
        tasks = loaded.map { task in
            guard task.enrichment == .pending else { return task }
            changed = true
            var interrupted = task
            interrupted.enrichment = .failed(Self.interruptedMessage)
            return interrupted
        }
        if changed {
            // A failed save keeps the in-memory state; every later change reports its own write error.
            try? persist(tasks)
        }
    }

    @discardableResult
    public func add(text: String) throws -> TaskItem {
        try requireAvailable()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TaskStoreError.emptyText }
        guard trimmed.count <= TaskItem.maximumTextLength else { throw TaskStoreError.textTooLong }
        let task = TaskItem.new(text: trimmed, now: now(), calendar: calendar)
        try commit(tasks + [task])
        return task
    }

    public func complete(_ id: UUID) throws {
        try requireAvailable()
        var updated = tasks
        guard let index = updated.firstIndex(where: { $0.id == id }) else { throw TaskStoreError.notFound }
        guard updated[index].completedAt == nil else { return }
        updated[index].completedAt = now()
        try commit(updated)
    }

    public func reopen(_ id: UUID) throws {
        try requireAvailable()
        var updated = tasks
        guard let index = updated.firstIndex(where: { $0.id == id }) else { throw TaskStoreError.notFound }
        guard updated[index].completedAt != nil else { return }
        updated[index].completedAt = nil
        try commit(updated)
    }

    public func delete(_ id: UUID) throws {
        try requireAvailable()
        guard tasks.contains(where: { $0.id == id }) else { throw TaskStoreError.notFound }
        try commit(tasks.filter { $0.id != id })
    }

    /// Applies the outcome to a task that is still `.pending`; false when it is gone or already settled.
    public func applyEnrichment(id: UUID, outcome: TaskEnrichmentOutcome) throws -> Bool {
        try requireAvailable()
        var updated = tasks
        guard let index = updated.firstIndex(where: { $0.id == id }),
              updated[index].enrichment == .pending else { return false }
        switch outcome {
        case .success(let title, let due, let dueHasTime):
            updated[index].title = title
            if let due {
                updated[index].due = due
                updated[index].dueHasTime = dueHasTime
                updated[index].dueIsDefault = false
            }
            updated[index].enrichment = .done
        case .failure(let message):
            updated[index].enrichment = .failed(message)
        }
        try commit(updated)
        return true
    }

    /// Calls `handler` once with the current tasks, then after every change.
    public func observe(_ handler: @escaping @Sendable ([TaskItem]) -> Void) {
        observers.append(handler)
        handler(tasks)
    }

    private func requireAvailable() throws {
        if let problem { throw TaskStoreError.unavailable(problem) }
    }

    /// Writes first, so a failed write leaves memory and observers unchanged.
    private func commit(_ updated: [TaskItem]) throws {
        try persist(updated)
        tasks = updated
        notify()
    }

    private func notify() {
        let snapshot = tasks
        for observer in observers { observer(snapshot) }
    }

    private func persist(_ updated: [TaskItem]) throws {
        let data = try Self.encoder().encode(Envelope(version: Self.fileVersion, tasks: updated))
        let files = FileManager.default
        try prepareDirectory()
        if files.fileExists(atPath: fileURL.path) {
            try write(Data(contentsOf: fileURL), to: backupURL)
        } else {
            try write(data, to: backupURL)
        }
        try write(data, to: fileURL)
    }

    private func prepareDirectory() throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // ISO 8601 with fractional seconds; keep it stable, it is the on-disk format.
    private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(dateStyle))
        }
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            do { return try dateStyle.parse(string) }
            catch {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date \(string)")
            }
        }
        return decoder
    }
}

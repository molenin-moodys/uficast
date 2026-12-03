import Foundation
import Testing
import UficastCore

private func taskFixtureEntries(taskAliases: TaskAliases = .defaults) -> [LauncherEntry] {
    BuiltInCommand.entries(taskAliases: taskAliases) + [
        LauncherEntry(id: "app:terminal", name: "Terminal", fileURL: URL(fileURLWithPath: "/fixture/Terminal.app")),
        LauncherEntry(id: "app:textedit", name: "TextEdit", fileURL: URL(fileURLWithPath: "/fixture/TextEdit.app")),
        LauncherEntry(id: "app:things", name: "Things", fileURL: URL(fileURLWithPath: "/fixture/Things.app")),
        LauncherEntry(id: "app:tot", name: "Tot", fileURL: URL(fileURLWithPath: "/fixture/Tot.app")),
    ]
}

@Test func defaultAliasesFindTasksAndAddTaskExactly() {
    let index = SearchIndex(entries: taskFixtureEntries())
    #expect(index.search("tt").first?.id == BuiltInCommand.tasks.entry.id)
    #expect(index.search("t").first?.id == BuiltInCommand.addTask.entry.id)
    #expect(index.search("TT").first?.id == BuiltInCommand.tasks.entry.id)
    // Exact-only: a longer query never matches the alias as a prefix.
    #expect(BuiltInCommand.tasks.entry.matchesAliasByPrefix == false)
    #expect(BuiltInCommand.addTask.entry.matchesAliasByPrefix == false)
    #expect(BuiltInCommand.tasks.entry.alias == "tt")
    #expect(BuiltInCommand.addTask.entry.alias == "t")
    // "tas" is not an alias match, so it must not appear in alias tiers; name matching still finds it.
    let tas = index.search("tas")
    #expect(tas.first?.id == BuiltInCommand.tasks.entry.id)
    #expect(index.search("tex").first?.id == "app:textedit")
}

@Test func customAliasesReplaceDefaults() {
    let custom = TaskAliases(list: "tl", add: "ta")
    let index = SearchIndex(entries: taskFixtureEntries(taskAliases: custom))
    #expect(index.search("tl").first?.id == BuiltInCommand.tasks.entry.id)
    #expect(index.search("ta").first?.id == BuiltInCommand.addTask.entry.id)
    #expect(BuiltInCommand.tasks.entry(taskAliases: custom).alias == "tl")
    #expect(BuiltInCommand.addTask.entry(taskAliases: custom).alias == "ta")
    #expect(index.search("tt").first?.id != BuiltInCommand.tasks.entry.id)
}

@Test func userAppAliasBeatsTaskAlias() throws {
    var config = Configuration()
    config.applications["app:custom"] = AppOverride(alias: "t")
    let entry = LauncherEntry(id: "app:custom", name: "Zebra", fileURL: URL(fileURLWithPath: "/fixture/Zebra.app"))
    let index = SearchIndex(entries: try config.validated().entries(catalog: [entry]) + BuiltInCommand.entries)
    #expect(index.search("t").first?.id == "app:custom")
    #expect(index.search("tt").first?.id == BuiltInCommand.tasks.entry.id)
}

@Test func wrongLayoutFindsAliases() {
    let index = SearchIndex(entries: taskFixtureEntries())
    #expect(index.search("ее").first?.id == BuiltInCommand.tasks.entry.id)
    #expect(index.search("е").first?.id == BuiltInCommand.addTask.entry.id)
}

@Test func taskAliasValidation() throws {
    try TaskAliases.defaults.validate()
    try TaskAliases(list: "tl", add: "ta").validate()
    #expect(throws: ConfigError.self) { try TaskAliases(list: "", add: "t").validate() }
    #expect(throws: ConfigError.self) { try TaskAliases(list: "tt", add: "").validate() }
    #expect(throws: ConfigError.self) { try TaskAliases(list: "t t", add: "x").validate() }
    #expect(throws: ConfigError.self) { try TaskAliases(list: "tt", add: "a\0b").validate() }
    #expect(throws: ConfigError.self) { try TaskAliases(list: "tt", add: "tt").validate() }
    #expect(throws: ConfigError.self) { try TaskAliases(list: "TT", add: "tt").validate() }
    var config = Configuration()
    config.taskAliases = TaskAliases(list: "x", add: "X")
    #expect(throws: ConfigError.self) { try config.validated() }
}

@Test func untouchedConfigurationKeepsItsShape() throws {
    let config = Configuration()
    let json = try #require(String(data: try config.encoded(), encoding: .utf8))
    #expect(!json.contains("taskAliases"))
    #expect(config.effectiveTaskAliases == .defaults)

    let decoded = try Configuration.decode(try config.encoded())
    #expect(decoded.taskAliases == nil)
    #expect(decoded.effectiveTaskAliases == TaskAliases.defaults)

    var custom = Configuration()
    custom.taskAliases = TaskAliases(list: "tl", add: "ta")
    let roundTrip = try Configuration.decode(try custom.encoded())
    #expect(roundTrip.taskAliases == TaskAliases(list: "tl", add: "ta"))
    #expect(roundTrip.effectiveTaskAliases.list == "tl")
}

@Test func builtInIDsParse() {
    #expect(BuiltInCommand(entryID: "builtin:tasks") == .tasks)
    #expect(BuiltInCommand(entryID: "builtin:addTask") == .addTask)
    #expect(BuiltInCommand.tasks.keepsAwake == false)
    #expect(BuiltInCommand.addTask.keepsAwake == false)
    #expect(BuiltInCommand.tasks.entry.name == "Tasks")
    #expect(BuiltInCommand.addTask.entry.name == "Add Task")
    #expect(BuiltInCommand.tasks.symbolName == "checklist")
    #expect(BuiltInCommand.addTask.symbolName == "text.badge.plus")
    #expect(LauncherEntry.Kind.task.title == "Task")
    #expect(BuiltInCommand.caffeine.entry.alias == "cafe")
    #expect(BuiltInCommand.decaffeine.entry.alias == "decafe")
    #expect(BuiltInCommand.pullRequests.entry.alias == "gh")
}

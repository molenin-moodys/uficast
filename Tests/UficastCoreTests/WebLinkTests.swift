import Foundation
import Testing
import UficastCore

private let search = "https://search.example.com/find?q={argument}"

@Test func theTypedTextIsPercentEncodedIntoTheTemplate() {
    #expect(WebLink.resolve(template: search, argument: "swift & decimal #1")?.absoluteString
            == "https://search.example.com/find?q=swift%20%26%20decimal%20%231")
    #expect(WebLink.resolve(template: search, argument: "a/b?c=d+e")?.absoluteString
            == "https://search.example.com/find?q=a%2Fb%3Fc%3Dd%2Be")
    #expect(WebLink.resolve(template: search, argument: "привет")?.absoluteString
            == "https://search.example.com/find?q=%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82")
    #expect(WebLink.resolve(template: "https://example.com/wiki/{argument}/history", argument: "Swift")?.absoluteString
            == "https://example.com/wiki/Swift/history")
}

@Test func typedTextCannotChangeTheSchemeOrHost() {
    let url = WebLink.resolve(template: "https://example.com/?q={argument}", argument: "@evil.test/ https://evil.test")
    #expect(url?.host == "example.com")
    #expect(url?.scheme == "https")
}

@Test func surroundingWhitespaceIsDroppedAndEmptyTextGivesNoLink() {
    #expect(WebLink.resolve(template: search, argument: "  swift \n")?.absoluteString == "https://search.example.com/find?q=swift")
    #expect(WebLink.resolve(template: search, argument: "") == nil)
    #expect(WebLink.resolve(template: search, argument: " \n\t ") == nil)
    #expect(WebLink.resolve(template: search, argument: nil) == nil)
}

@Test func aFixedLinkOpensAsWrittenAndIgnoresAnArgument() {
    #expect(WebLink.resolve(template: "https://example.com/dashboard?tab=1", argument: nil)?.absoluteString
            == "https://example.com/dashboard?tab=1")
}

@Test func validationAcceptsWebAddressesWithOrWithoutThePlaceholder() throws {
    try WebLink.validate(template: search, requiresArgument: true)
    try WebLink.validate(template: "https://example.com/dashboard", requiresArgument: false)
    try WebLink.validate(template: "http://localhost:8080/a/{argument}", requiresArgument: true)
    try WebLink.validate(template: "https://example.com?q={argument}#top", requiresArgument: true)
}

@Test func validationRejectsAnythingThatIsNotOneStrictWebAddress() {
    let bad: [(String, Bool)] = [
        ("", false), ("   ", false), ("example.com", false), ("ftp://example.com", false),
        ("file:///tmp/a", false), ("javascript:alert(1)", false), ("https://", false), ("https:///path", false),
        ("https://example.com/a b", false), ("https://example.com/%xx", false),
        ("https://{argument}.example.com/", true), ("https://example.com{argument}", true),
        ("https://user:{argument}@example.com/", true),
        ("https://example.com/", true), // argument enabled but no placeholder
        ("https://example.com/?q={argument}", false), // placeholder but no argument
        ("https://example.com/?q={argument}&r={argument}", true), // exactly one placeholder
    ]
    for (template, requiresArgument) in bad {
        #expect(throws: ConfigError.self, "\(template) must be refused") {
            try WebLink.validate(template: template, requiresArgument: requiresArgument)
        }
    }
}

@Test func aLinkCommandNeedsNoFileAndAppearsAsALinkEntry() throws {
    var config = Configuration()
    config.scripts = [ScriptCommand(name: "Search", alias: "s", path: "", requiresArgument: true, url: search)]
    let validated = try config.validated()
    let entry = try #require(validated.scripts.first?.entry)
    #expect(entry.kind == .link)
    #expect(entry.name == "Search")
    #expect(entry.alias == "s")
    #expect(LauncherEntry.Kind.link.title == "Link")
    #expect(try Configuration.decode(config.encoded()) == config)
}

@Test func aScriptWithoutALinkStaysAScriptAndStillNeedsAPath() throws {
    var config = Configuration()
    config.scripts = [ScriptCommand(name: "Fixture", path: "/fixture/a.sh")]
    #expect(config.scripts[0].entry.kind == .script)
    config.scripts[0].path = ""
    #expect(throws: ConfigError.self) { try config.validated() }
}

@Test func anInvalidLinkTemplateFailsConfigurationValidation() {
    var config = Configuration()
    config.scripts = [ScriptCommand(name: "Bad", path: "", requiresArgument: true, url: "https://example.com/")]
    #expect(throws: ConfigError.self) { try config.validated() }
}

@Test func configurationWrittenBeforeLinksStillLoadsAndKeepsScriptsUnchanged() throws {
    let json = """
    {"schemaVersion":1,"applicationRoots":["/Applications"],"applications":{},
     "scripts":[{"id":"1","name":"Old","isEnabled":true,"path":"/fixture/old.sh","requiresArgument":false,
                 "argumentPlaceholder":"Argument","resultMode":"discard","timeoutSeconds":30,"environment":{}}]}
    """
    let config = try Configuration.decode(Data(json.utf8))
    #expect(config.scripts.first?.url == nil)
    #expect(config.scripts.first?.entry.kind == .script)
    let written = try String(decoding: config.encoded(), as: UTF8.self)
    #expect(!written.contains("\"url\""))
}

@Test func refreshingScriptFoldersKeepsLinkCommands() throws {
    var config = Configuration()
    config.scriptDirectories = [FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path]
    config.scripts = [ScriptCommand(id: "link-1", name: "Search", path: "", requiresArgument: true, url: search)]
    let refreshed = ScriptFolderCatalog.refresh(config)
    #expect(refreshed.configuration.scripts.map(\.id) == ["link-1"])
}

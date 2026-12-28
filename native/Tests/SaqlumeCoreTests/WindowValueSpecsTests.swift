import XCTest

@testable import SaqlumeCore

/// The numbers and the shortcuts that stood in the window's code alone, as
/// settings (task 564).
final class WindowValueSpecsTests: XCTestCase {
    private struct Limits: Decodable {
        let byDefault: JSONValue
        var from: Int?
        var to: Int?
        var options: [String]?
        enum CodingKeys: String, CodingKey { case byDefault = "default", from, to, options }
    }
    private struct Keys: Decodable {
        let defaults: [String: String]
        let taken: [String]
    }

    private static let mac = SettingHost(cores: 8, memoryBytes: 16 << 30)
    private static let linux = SettingHost(cores: 8, memoryBytes: 16 << 30, linux: true)
    private let catalog = SettingCatalog(host: mac)

    private func fixture<Value: Decodable>(_ name: String) throws -> Value {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/\(name).json")
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }

    private func values(_ changed: [String: SettingValue]) -> SettingValues {
        SettingValues(catalog: catalog, changed: changed)
    }

    /// The window's tests read the same file: a limit moved on one side alone
    /// would have the window go by the default of a value the helper took.
    func testTheDefaultsAndLimitsAreThoseOfTheWindow() throws {
        let fixture: [String: Limits] = try fixture("window-values")
        XCTAssertEqual(Set(SettingCatalog.ofWindowValues.map(\.key)), Set(fixture.keys))
        XCTAssertEqual(fixture.count, 42)
        for spec in SettingCatalog.ofWindowValues {
            let said = try XCTUnwrap(fixture[spec.key])
            XCTAssertEqual(spec.byDefault(Self.mac).json, said.byDefault, spec.key)
            switch spec.kind(Self.mac) {
            case let .integer(range): XCTAssertEqual([range.lowerBound, range.upperBound], [said.from, said.to], spec.key)
            case let .choice(options): XCTAssertEqual(options, said.options, spec.key)
            default: XCTFail(spec.key)
            }
        }
    }

    func testTheShortcutsAreThoseOfTheWindow() throws {
        let fixture: [String: Keys] = try fixture("shortcuts")
        for (name, host) in [("mac", Self.mac), ("linux", Self.linux)] {
            let said = try XCTUnwrap(fixture[name])
            XCTAssertEqual(
                SettingCatalog.shortcuts.reduce(into: [:]) { $0[$1.key] = $1.byDefault(host).json },
                said.defaults.mapValues(JSONValue.string))
            XCTAssertEqual(Set(said.defaults.values).count, 15)
            let taken = host.linux ? Shortcut.takenOnLinux : Shortcut.takenOnMac
            XCTAssertEqual(taken.keys.sorted(), said.taken)
            for text in said.taken {
                XCTAssertEqual(Shortcut(text)?.text, text)
                XCTAssertNil(Shortcut.taking(text, linux: host.linux), text)
            }
        }
    }

    func testEveryFoldedGroupHasWordsAndNoWordsAreOfNone() {
        let folded = Set(SettingCatalog.all.filter(\.folded).map { String($0.key.prefix { $0 != "." }) })
        XCTAssertEqual(folded, Set(SettingCatalog.foldedGroups.keys))
    }

    func testTheWindowIsToldOnlyOfWhatIsNotAtItsDefault() {
        XCTAssertEqual(values([:]).windowValues, [:])
        XCTAssertEqual(
            values(["console.font_size": .integer(13), "pointer.tip_wait": .integer(0)]).windowValues,
            ["pointer.tip_wait": .number(0)])
        XCTAssertEqual(
            values(["window.left_least": .integer(500), "keys.overview": .text("cmd+k")]).windowValues,
            ["window.left_least": .number(500), "window.left_most": .number(760), "keys.overview": .string("cmd+k")])
    }

    func testTheOtherHalfOfAPairGoesAsFarAsTheTwoStood() {
        func other(_ key: String, _ value: Int, _ asked: String) -> SettingValue? {
            values([key: .integer(value)]).value(of: asked)
        }
        XCTAssertEqual(other("window.right_most", 240, "window.right_least"), .integer(200))
        XCTAssertEqual(other("window.right_most", 300, "window.right_least"), .integer(260))
        XCTAssertEqual(other("routines.overdue_after", 60, "routines.overdue_alert"), .integer(85))
        XCTAssertEqual(other("limits.dim_after", 2_000, "limits.gone_after"), .integer(3_380))
        XCTAssertEqual(other("agents.asks_of_session", 10, "agents.asks_of_all"), .integer(12))
        XCTAssertEqual(other("agents.asks_of_all", 2, "agents.asks_of_session"), .integer(2))
    }

    func testWhatDoesNotGoTogetherIsSaidInTheEffect() {
        func effect(_ key: String, _ value: Int) -> String {
            catalog[key]?.effect?(.integer(value), values([key: .integer(value)])) ?? ""
        }
        XCTAssertTrue(effect("limits.every", 90).contains("limits.dim_after"))
        XCTAssertFalse(effect("limits.every", 14).contains("limits.dim_after"))
        let short = catalog["panel.charts_span"]?.effect?(
            .integer(12), values(["history.samples_hours": .integer(6)])) ?? ""
        XCTAssertTrue(short.contains("history.samples_hours"), short)
        XCTAssertFalse(effect("panel.charts_span", 24).contains("history.samples_hours"))
    }

    // MARK: - A shortcut

    func testAShortcutIsReadHoweverItIsWrittenAndWrittenOneWay() {
        for (written, text) in [
            ("Cmd+N", "cmd+n"), ("cmd+ctrl+h", "ctrl+cmd+h"), ("shift + alt + ctrl + F12", "ctrl+alt+shift+f12"),
            ("cmd+7", "cmd+7"), ("n", "n"),
        ] { XCTAssertEqual(Shortcut(written)?.text, text) }
        for wrong in ["", "cmd", "cmd+", "cmd+nn", "cmd+cmd+n", "cmd+f0", "cmd+f13", "cmd+f01", "cmd+,", "cmd+н", "+n",
                      "super+n", "cmd+space", "cmd+up"] {
            XCTAssertNil(Shortcut(wrong), wrong)
        }
    }

    func testAShortcutNeedsWhatKeepsItFromTyping() {
        for (text, mac, linux) in [
            ("cmd+k", true, false), ("ctrl+k", false, false), ("ctrl+shift+k", false, true),
            ("ctrl+alt+shift+k", false, true), ("alt+k", false, false), ("ctrl+shift+cmd+k", true, false),
            ("f5", false, false), ("cmd+f5", true, false), ("ctrl+shift+f5", false, true), ("", true, true),
        ] {
            XCTAssertEqual(Shortcut.taking(text, linux: false) != nil, mac, "\(text) on the Mac")
            XCTAssertEqual(Shortcut.taking(text, linux: true) != nil, linux, "\(text) on Linux")
        }
        XCTAssertTrue(
            SettingKind.shortcut(linux: false).allowed(instead: .text("cmd+c")).hasPrefix("not cmd+c, which copies, but"))
    }

    /// The owner's choice comes before a default, which a later version may
    /// bring for an action of its own.
    func testADefaultAnotherWasGivenLeavesItsSettingWithNone() {
        let values = values(["keys.new_session": .text("cmd+t")])
        XCTAssertEqual(values.value(of: "keys.new_terminal"), .text(""))
        XCTAssertEqual(values.leader(of: "keys.new_terminal"), "keys.new_session")
        XCTAssertEqual(values.holder(of: "cmd+t", besides: "keys.overview"), "keys.new_session")
        XCTAssertNil(values.holder(of: "cmd+n", besides: "keys.overview"))
        XCTAssertEqual(values.holder(of: "cmd+y", besides: "keys.overview"), "keys.history")
        XCTAssertEqual(
            values.windowValues, ["keys.new_session": .string("cmd+t"), "keys.new_terminal": .string("")])
    }

    func testOfTwoLinesWithOneShortcutTheFirstSettingKeepsIt() {
        let text = "keys.alerts = \"cmd+k\"\nkeys.overview = \"Cmd+K\"\nkeys.history = \"cmd+c\"\n"
        let settled = SettingsReading.settle(.text(Data(text.utf8)), before: [:], catalog: catalog)
        XCTAssertEqual(settled.changed, ["keys.overview": .text("cmd+k")])
        XCTAssertEqual(settled.reading.problems.map(\.line), [1, 3])
        XCTAssertEqual(settled.reading.problems.first?.kind, .taken(other: "keys.overview"))
        let told = SettingsProblems(settled, values: SettingValues(catalog: catalog, changed: settled.changed), announced: nil)
        XCTAssertEqual([told?.kind, told?.key, told?.other, told?.kept], ["taken", "keys.alerts", "keys.overview", "\"cmd+2\""])
    }
}

/// Shortcuts at the settings desk: one another action has, and the trade.
final class ShortcutDeskTests: XCTestCase {
    private var data: URL!
    private let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
    private let (session, terminal, overview) = ("keys.new_session", "keys.new_terminal", "keys.overview")

    override func setUpWithError() throws {
        data = FileManager.default.temporaryDirectory.appendingPathComponent("shortcuts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: data) }

    private var file: URL { data.appendingPathComponent(SettingsFile.name) }
    private func lines() throws -> [String] {
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
    }
    private func desk() -> SettingsDesk { SettingsDesk(data: data, catalog: catalog) }

    private func change(
        _ desk: SettingsDesk, _ key: String, _ text: String?, swap: String? = nil
    ) async throws -> SettingsDesk.Outcome {
        let value = text.map(SettingValue.text)
        let seen = try await desk.preview(key, to: value, swap: swap)
        let done = try await desk.change(key, to: value, swap: swap) { _ in .window }
        XCTAssertEqual([seen.was, seen.now], [done.was, done.now])
        XCTAssertEqual(seen.also, done.also)
        return done
    }

    private func refused(_ refusal: SettingsDesk.Refusal, line: UInt = #line, _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("not refused", line: line)
        } catch { XCTAssertEqual(error as? SettingsDesk.Refusal, refusal, line: line) }
    }

    func testOneAnotherHasIsRefusedADefaultToo() async throws {
        let desk = desk()
        await refused(.taken(session, .text("cmd+t"), by: terminal)) {
            _ = try await self.change(desk, self.session, "cmd+t")
        }
        _ = try await change(desk, terminal, "cmd+k")
        await refused(.taken(session, .text("cmd+k"), by: terminal)) {
            _ = try await self.change(desk, self.session, "Cmd+K")
        }
        // The one it left is free.
        let done = try await change(desk, session, "cmd+t")
        XCTAssertEqual(done.now, .text("cmd+t"))
        XCTAssertNil(done.also)
        XCTAssertEqual(try lines(), ["\(terminal) = \"cmd+k\"", "\(session) = \"cmd+t\""])
        // Back to a default another has now.
        await refused(.taken(terminal, .text("cmd+t"), by: session)) {
            _ = try await self.change(desk, self.terminal, nil)
        }
    }

    func testTwoTradeInOneWritingAndBack() async throws {
        let desk = desk()
        let done = try await change(desk, session, "cmd+t", swap: terminal)
        XCTAssertEqual(done.also, SettingMove(terminal, was: .text("cmd+t"), now: .text("cmd+n")))
        XCTAssertEqual(try lines(), ["\(session) = \"cmd+t\"", "\(terminal) = \"cmd+n\""])
        let journal = await desk.journal
        XCTAssertEqual(journal.changes.map(\.key), [terminal, session])
        let back = try await change(desk, session, nil, swap: terminal)
        XCTAssertEqual(back.also, SettingMove(terminal, was: .text("cmd+n"), now: .text("cmd+t")))
        XCTAssertEqual(try lines(), [])
        let values = await desk.values
        XCTAssertEqual(values.windowValues, [:])
    }

    func testATradeWithNoShortcutLeavesTheOtherWithNone() async throws {
        let desk = desk()
        _ = try await change(desk, session, "")
        let done = try await change(desk, session, "cmd+t", swap: terminal)
        XCTAssertEqual(done.also?.now, .text(""))
        XCTAssertEqual(try lines().sorted(), ["\(session) = \"cmd+t\"", "\(terminal) = \"\""])
    }

    /// Two may both have none.
    func testNoneIsNobodys() async throws {
        let desk = desk()
        _ = try await change(desk, session, "")
        _ = try await change(desk, terminal, "")
        let values = await desk.values
        XCTAssertEqual([values.value(of: session), values.value(of: terminal)], [.text(""), .text("")])
    }

    func testATradeIsOnlyWithTheOneThatHasIt() async throws {
        let desk = desk()
        await refused(.elsewhere(session, .text("cmd+t"), by: terminal)) {
            _ = try await self.change(desk, self.session, "cmd+t", swap: self.overview)
        }
        await refused(.nothingToSwap(session)) {
            _ = try await self.change(desk, self.session, "cmd+k", swap: self.overview)
        }
        await refused(.nothingToSwap("runs.at_once")) {
            _ = try await desk.change("runs.at_once", to: .integer(3), swap: self.overview) { _ in .window }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// A line that named one in vain would come first once the owner gives that
    /// one to a setting further down.
    func testALineThatNamedItInVainGoes() async throws {
        try Data("\(session) = \"cmd+k\"\n\(overview) = \"cmd+k\"\n".utf8).write(to: file)
        let desk = desk()
        _ = try await change(desk, "keys.history", "cmd+k", swap: session)
        XCTAssertEqual(try lines().sorted(), ["keys.history = \"cmd+k\"", "\(session) = \"cmd+y\""])
        let problems = await desk.problems
        XCTAssertNil(problems)
    }
    /// Nor does a line that named in vain the one the first gives away: it is
    /// the other's now.
    func testALineThatNamedTheGivenOneInVainGoesToo() async throws {
        try Data("\(session) = \"cmd+k\"\n\(overview) = \"cmd+k\"\n".utf8).write(to: file)
        let desk = desk()
        let done = try await change(desk, session, "cmd+y", swap: "keys.history")
        XCTAssertEqual(done.also, SettingMove("keys.history", was: .text("cmd+y"), now: .text("cmd+k")))
        XCTAssertEqual(try lines().sorted(), ["keys.history = \"cmd+k\"", "\(session) = \"cmd+y\""])
        let problems = await desk.problems
        XCTAssertNil(problems)
    }
}

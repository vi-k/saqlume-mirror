import Foundation
import XCTest

@testable import SaqlumeCore

/// `describe_settings` and `set_setting` (task 558): one of the owner's
/// sessions finds a setting and changes it on the owner's words alone.
final class SetSettingTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let first = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    private static let second = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a66"
    private static let window: Int32 = 7_171
    private let runs = Setting.runsAtOnce.key

    private var project = ""
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func setUp() async throws {
        project = testTemporaryRoot + "/ss-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let claude = "/private/home/.local/share/claude/versions/2.1.300"
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true),
            processes: [[
                Self.process(4_141, 1, claude, project), Self.process(4_142, 4_141, "/bin/python3", project),
                Self.process(4_343, 1, claude, project), Self.process(4_344, 4_343, "/bin/python3", project),
                Self.process(4_500, 1, "/usr/bin/node", project),
                Self.process(4_501, 4_500, "/usr/bin/saqlume-mcp", project),
                Self.process(700, 1, "/bin/zsh", project), Self.process(Self.window, 1, DaemonFixture.windowPath, "/"),
            ]], signalsRetireProcesses: false)
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "lead", reportedState: nil, sessionID: Self.first),
            4_343: AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.second),
        ]
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await own(4_141)
        fixture.clock.advance(by: LoadBook.grace + 1)
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        if !project.isEmpty {
            try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
        }
    }

    // MARK: - The owner's words

    func testTheOwnersWordsChangeItAtOnceAndTheSessionIsToldWhatItDoes() async throws {
        try await refused("setting_owner_word") { try await self.set(3) }
        try await hear("Пусть идут\nтри прогона, не два")
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут четыре") }
        XCTAssertNil(try? Data(contentsOf: file))

        let made = try await set(3, quote: "пусть идут три прогона")
        XCTAssertEqual(made.payload["was"], .number(2))
        XCTAssertEqual(made.payload["now"], .number(3))
        XCTAssertEqual(made.payload["changed"], .bool(true))
        XCTAssertEqual(made.payload["in_effect"], .bool(true))
        XCTAssertNotEqual(made.payload["effect_was"], made.payload["effect_now"])
        let places = await running.daemon.loadDeskWiring.desk?.state().places
        XCTAssertEqual(places, 3)
        XCTAssertTrue(String(decoding: try Data(contentsOf: file), as: UTF8.self).hasSuffix("\nruns.at_once = 3\n"))
        let changes = await settings().journal.changes
        XCTAssertEqual(changes.map(\.by), [.session(
            id: "claude \(Self.first)", name: "lead", words: "Пусть идут\nтри прогона, не два",
            wordsAt: Self.now.addingTimeInterval(LoadBook.grace + 6))])
        // The same again needs no words.
        let again = try await set(3)
        XCTAssertEqual(again.payload["changed"], .bool(false))
    }

    /// The journal keeps the part of a long message that asks for the change.
    func testTheWordsKeptOfALongMessageHoldTheQuote() async throws {
        try await hear(String(repeating: "сначала поправь тесты, ", count: 60) + "а потом пусть идут три прогона")
        _ = try await set(3, quote: "пусть идут три прогона")
        let changes = await settings().journal.changes
        guard case let .session(_, _, words, _)? = changes.last?.by else { return XCTFail("\(changes)") }
        XCTAssertTrue(words.hasSuffix("а потом пусть идут три прогона"), words)
        XCTAssertTrue(words.hasPrefix("…"), words)
        XCTAssertLessThanOrEqual(words.count, SettingChange.longestWords)
    }

    /// A session that took the words wrong puts it right on the same ones,
    /// and older ones do not undo what the owner said since.
    func testTheSameWordsServeAgainAndOlderOnesDoNot() async throws {
        try await hear("пусть идут три")
        _ = try await set(4, quote: "пусть идут три")
        _ = try await set(3, quote: "пусть идут три")
        try await hear("верни два")
        let back = try await reset(quote: "верни два")
        XCTAssertEqual(back.payload["now"], .number(2))
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут три") }
        _ = try await set(4, quote: "верни два")
    }

    func testWordsFromBeforeAnEditByHandDoNotUndoIt() async throws {
        try await hear("пусть идут три")
        try Data("runs.at_once = 4\n".utf8).write(to: file)
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут три") }
        let kept = await settings().values[.runsAtOnce]
        XCTAssertEqual(kept, 4, "the edit is in force")
        fixture.clock.advance(by: 1)
        try await hear("нет, всё-таки три")
        _ = try await set(3, quote: "всё-таки три")
    }

    /// The window's question about updates, answered «no» over an off setting,
    /// changes nothing, and is the person's choice all the same (task 520): a
    /// session neither answers it for them nor undoes it on older words.
    func testANoToTheQuestionAboutUpdatesOutweighsEarlierWords() async throws {
        func check(_ on: Bool, _ quote: String?) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(key: "updates.check", value: .bool(on), quote: quote))
        }
        func answered() async -> Bool { await running.daemon.updateMemory.answered }
        try await hear("проверяй обновления")
        let same = try await check(false, nil)
        XCTAssertEqual(same.payload["changed"], .bool(false))
        var said = await answered()
        XCTAssertFalse(said, "a session said it, on nobody's words")

        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.answerUpdateChecks(on: false), context: caller(Self.window))
        said = await answered()
        XCTAssertTrue(said)
        try await refused("setting_owner_word") { try await check(true, "проверяй обновления") }
        try await hear("нет, всё-таки проверяй")
        _ = try await check(true, "всё-таки проверяй")
        let on = await running.daemon.shared.settings().updateChecksEnabled
        XCTAssertTrue(on)
    }

    func testAnotherSessionsWordsAreNotThisOnes() async throws {
        try await own(4_343)
        try await hear("пусть идут три")
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут три", by: 4_344) }
    }

    /// What the owner wrote in the task's feed counts once the session has
    /// taken the task: before, it was said to another.
    func testTheFeedCountsFromWhenTheTaskWasTaken() async throws {
        try await change(["kind": .string("create")])
        try await change(["kind": .string("add_task"), "title": .string("Fix the login")])
        func say(_ words: String) async throws {
            fixture.clock.advance(by: 5)
            try await change([
                "kind": .string("comment"), "number": .number(1), "text": .string(words), "delivered": .bool(false),
            ])
            fixture.clock.advance(by: 5)
        }
        try await say("пусть идут три")
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(kind: .takeTask, payload: ["task": .number(1)]), context: caller(4_142))
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут три") }
        try await say("пусть идут четыре")
        _ = try await set(4, quote: "пусть идут четыре")
    }

    // MARK: - What it may be

    func testWhatMayNotBeIsSaidInWords() async throws {
        try await hear("пусть идут тысячу")
        try await refused("setting_not_allowed") { try await self.set(1_000, quote: "тысячу") }
        try await refused("setting_not_allowed") { try await self.set(json: .string("many"), quote: "тысячу") }
        try await refused("setting_unknown") {
            try await self.ask(SettingChangeRequest(key: "runs.atonce", value: .number(3), quote: "тысячу"))
        }
        try await refused("setting_no_value") {
            try await self.ask(SettingChangeRequest(key: self.runs, quote: "тысячу"))
        }
        try await refused("setting_no_value") {
            try await self.ask(SettingChangeRequest(key: self.runs, value: .number(3), reset: true, quote: "тысячу"))
        }
        XCTAssertNil(try? Data(contentsOf: file))
        // A model that writes the number as a string is understood.
        _ = try await set(json: .string("3"), quote: "тысячу")
    }

    func testAPreviewNeedsNoWordsAndChangesNothing() async throws {
        let told = try await ask(SettingChangeRequest(key: runs, value: .number(4), preview: true))
        XCTAssertEqual(told.payload["was"], .number(2))
        XCTAssertEqual(told.payload["now"], .number(4))
        XCTAssertEqual(told.payload["changed"], .bool(false))
        XCTAssertEqual(told.payload["in_effect"], .bool(false))
        XCTAssertNil(try? Data(contentsOf: file))
        try await refused("setting_not_allowed") {
            try await self.ask(SettingChangeRequest(key: self.runs, value: .number(0), preview: true))
        }
    }

    /// The owner's own hand is later than words said before it, and what
    /// Saqlume did itself takes none of them back.
    func testWordsServeByWhoChangedItLast() async throws {
        let desk = await settings()
        try await hear("пусть идут три")
        try await running.daemon.changeSetting(runs, to: .integer(4), by: .window)
        try await refused("setting_owner_word") { try await self.set(3, quote: "пусть идут три") }
        fixture.clock.advance(by: 1)
        try await hear("нет, три")
        _ = try await set(3, quote: "нет, три")
        _ = try await desk.change(runs, to: nil, by: .helper)
        _ = try await set(3, quote: "нет, три")
        try await refused("setting_owner_word") { try await self.set(4, quote: "пусть идут три") }
    }

    func testAChangeThatDoesNothingSaysWhy() async throws {
        try await hear("пусть будет так")
        func ask(_ key: String, _ value: String) async throws -> [String: JSONValue] {
            try await self.ask(SettingChangeRequest(key: key, value: .string(value), quote: "пусть будет так")).payload
        }
        let alike = try await ask("incidents.helper_stalled", "low")
        XCTAssertEqual(alike["changed"], .bool(true))
        XCTAssertEqual(alike["in_effect"], .bool(false))
        XCTAssertEqual(alike["no_effect"], .string("it acts the same at both"))
        let off = try await ask("incidents.helper_stalled", "off")
        XCTAssertEqual(off["in_effect"], .bool(true))
        XCTAssertNil(off["no_effect"])
        let idle = try await self.ask(SettingChangeRequest(
            key: "telegram.repeat_every", value: .number(30), quote: "пусть будет так")).payload
        XCTAssertEqual(idle["no_effect"], .string("telegram.on is off"))
        try await refused("telegram_token_missing") {
            try await self.ask(SettingChangeRequest(key: "telegram.on", value: .bool(true), quote: "пусть будет так"))
        }
    }

    // MARK: - Who

    func testOnlyTheOwnersSessionsReadAndChange() async throws {
        for (pid, code) in [(Int32(4_344), "foreign_session"), (700, "not_an_agent_session")] {
            try await refused(code) { try await self.set(3, quote: "x", by: pid) }
            try await refused(code) { try await self.describe(by: pid) }
        }
    }

    /// A server under Codex's shared server asks for the thread it names, and
    /// is let in as that thread's window is.
    func testACodexThreadIsLetInAsItsWindowIs() async throws {
        let server = Self.identity(4_500)
        let registry = await running.daemon.sessionRegistry
        registry.replace(with: registry.sessionsAndShape().sessions, shape: ProcessTreeShape(
            detached: [server], threadServers: [server],
            rootByThread: [Self.first: Self.identity(4_141), Self.second: Self.identity(4_343)]))
        func read(_ thread: String) async throws -> HelperRouteResponse {
            try await running.daemon.handle(
                .describeSettings(SettingsQuestion()), context: caller(4_501).naming(thread: thread))
        }
        let own = try await read(Self.first)
        XCTAssertNotNil(own.payload["groups"])
        try await refused("foreign_session") { try await read(Self.second) }
    }

    // MARK: - Reading

    func testASessionReadsEverySettingWithWhatIsWrongInTheFile() async throws {
        try Data("runs.at_once = 3\nruns.atonce = 4\nnonsense\n".utf8).write(to: file)
        let read = try await describe(SettingsQuestion(keys: [runs]))
        guard case let .array(rows)? = read.payload["settings"], case let .object(row)? = rows.first,
              case let .array(problems)? = read.payload["problems"], case let .object(problem)? = problems.first
        else { return XCTFail("\(read.payload)") }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(row["key"], .string(runs))
        XCTAssertEqual(row["value"], .number(3))
        XCTAssertEqual(row["default"], .number(2))
        XCTAssertEqual(row["changed"], .bool(true))
        XCTAssertEqual(row["allowed"], .string("a whole number from 1 to \(fixture.settingHost.cores)"))
        XCTAssertNotNil(row["effect"])
        guard case let .array(changes)? = row["changes"] else { return XCTFail("\(row)") }
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(problems.count, 2)
        XCTAssertEqual(problem["line"], .number(2))
        XCTAssertEqual(problem["kind"], .string("unknown"))
        XCTAssertEqual(read.payload["other"], .array([.string("runs.atonce")]))
        try await refused("setting_unknown") { try await self.describe(SettingsQuestion(keys: ["runs.atonce"])) }
    }

    /// Asked for nothing in particular, it answers with a line a setting, short
    /// enough to be read whole however many there are.
    func testWithNoKeysEverySettingIsALine() async throws {
        try Data("runs.at_once = 3\n".utf8).write(to: file)
        let read = try await describe()
        guard case let .object(groups)? = read.payload["groups"], case let .array(runs)? = groups["runs"] else {
            return XCTFail("\(read.payload)")
        }
        let lines = groups.values.flatMap { group -> [String] in
            guard case let .array(lines) = group else { return [] }
            return lines.compactMap { if case let .string(line) = $0 { line } else { nil } }
        }
        // The numbers of a rule are told of at its own line, and what is seldom
        // changed in one with its group.
        let listed = SettingCatalog.all.filter { $0.rule == nil && !$0.folded }
        XCTAssertEqual(lines.count, listed.count + SettingCatalog.foldedGroups.count)
        for (group, words) in SettingCatalog.foldedGroups {
            let count = SettingCatalog.all.filter { $0.folded && $0.key.hasPrefix(group + ".") }.count
            XCTAssertTrue(lines.contains("\(group).*: \(words) (\(count))"), group)
        }
        XCTAssertTrue(lines.contains { $0.hasPrefix("incidents.battery_low = ") && $0.hasSuffix("; has numbers") })
        XCTAssertFalse(lines.contains { $0.hasPrefix("incidents.memory_pressure = ") && $0.hasSuffix("; has numbers") })
        for spec in listed {
            let named = spec.kind(fixture.settingHost).isList ? spec.key + ": " : spec.key + " = "
            XCTAssertEqual(lines.filter { $0.hasPrefix(named) && $0.contains(spec.brief) }.count, 1, spec.key)
        }
        XCTAssertTrue(runs.contains { if case let .string(line) = $0 {
            line.hasPrefix("runs.at_once = 3 (default 2): ")
        } else { false } })
        XCTAssertTrue(lines.contains { $0.hasPrefix("agents.watch = ") && $0.hasSuffix("; owner confirms") })
        XCTAssertNil(read.payload["settings"])
        let size = try JSONEncoder().encode(JSONValue.object(read.payload)).count
        XCTAssertLessThan(size, 8 * 1_024)
        // Every session that looks for a setting reads it: 57 more made it no
        // longer (task 564), and the new ones of tasks 565, 648,
        // 665 and 645 took a line each.
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(JSONValue.object(groups)).count, 7_800)
    }

    func testAGroupIsListedWholeWhenItIsNamed() async throws {
        try Data("window.left_least = 300\nstatus_bar.right = [\"-heat\"]\n".utf8).write(to: file)
        func groups(_ keys: [String]?) async throws -> [String: JSONValue] {
            guard case let .object(groups)? = try await describe(SettingsQuestion(keys: keys)).payload["groups"] else {
                throw XCTSkip("no groups")
            }
            return groups
        }
        let all = try await groups(nil)
        guard case let .array(window)? = all["window"], case let .string(line)? = window.last,
              case let .array(bar)? = all["status_bar"] else { return XCTFail("\(all)") }
        XCTAssertEqual(window.count, 3)
        XCTAssertTrue(line.hasSuffix("(6); changed: window.left_least = 300 (default 220)"), line)
        XCTAssertTrue(bar.contains(.string("status_bar.right (changed): what stands at the right of the status bar")))
        let one = try await groups(["window.*"])
        guard case let .array(rows)? = one["window"] else { return XCTFail("\(one)") }
        XCTAssertEqual(one.count, 1)
        XCTAssertEqual(rows.count, 8)
        let both = try await describe(SettingsQuestion(keys: ["keys.*", runs]))
        XCTAssertNotNil(both.payload["groups"])
        guard case let .array(details)? = both.payload["settings"] else { return XCTFail("\(both.payload)") }
        XCTAssertEqual(details.count, 1)
        try await refused("setting_unknown") { try await self.describe(SettingsQuestion(keys: ["windows.*"])) }
    }

    /// The owner says that the two are to trade; the session names both.
    func testASessionTradesTwoShortcutsAndTheWindowIsToldOfBoth() async throws {
        try await hear("новую сессию на ⌘T, терминал пусть на ⌘N")
        func ask(_ swap: String?, preview: Bool = false) async throws -> [String: JSONValue] {
            try await self.ask(SettingChangeRequest(
                key: "keys.new_session", value: .string("Cmd+T"), preview: preview, swap: swap, quote: "новую сессию"))
                .payload
        }
        try await refused("setting_taken") { try await self.ask(SettingChangeRequest(
            key: "keys.new_session", value: .string("cmd+t"), quote: "новую сессию")) }
        try await refused("setting_nothing_to_swap") { try await self.ask(SettingChangeRequest(
            key: self.runs, value: .number(3), swap: "keys.overview", quote: "новую сессию")) }
        try await refused("setting_not_allowed") { try await self.ask(SettingChangeRequest(
            key: "keys.new_session", value: .string("cmd+c"), quote: "новую сессию")) }
        _ = try await ask("keys.new_terminal", preview: true)
        XCTAssertNil(try? Data(contentsOf: file))
        let done = try await ask("keys.new_terminal")
        XCTAssertEqual(done["now"], .string("cmd+t"))
        XCTAssertEqual(done["also"], .object([
            "key": .string("keys.new_terminal"), "was": .string("cmd+t"), "now": .string("cmd+n"),
        ]))
        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.windowValues, [
            "keys.new_session": .string("cmd+t"), "keys.new_terminal": .string("cmd+n"),
        ])
        let settled = try await running.daemon.handle(
            .settleWindowSettings(WindowSettingsReport()), context: .inProcess)
        XCTAssertEqual(settled.payload["window_values"], .object(snapshot?.windowValues ?? [:]))
    }

    // MARK: - What it costs and what it goes with

    func testWhatDeletesForGoodIsToldFirst() async throws {
        try await hear("храни историю неделю")
        func ask(_ days: Int, preview: Bool = false, told: Bool = false) async throws -> HelperRouteResponse {
            var asked = SettingChangeRequest(
                key: "history.days", value: .number(Double(days)), preview: preview, quote: "храни историю неделю")
            asked.lossTold = told
            return try await self.ask(asked)
        }
        let seen = try await ask(7, preview: true)
        guard case let .string(lost)? = seen.payload["loses"] else { return XCTFail("\(seen.payload)") }
        XCTAssertTrue(lost.contains("incidents"), lost)
        try await refused("setting_loses") { try await ask(7) }
        XCTAssertNil(try? Data(contentsOf: file))
        _ = try await ask(7, told: true)
        // More loses nothing, and says so by saying nothing.
        let more = try await ask(60, preview: true)
        XCTAssertNil(more.payload["loses"])
        _ = try await ask(60)
        let kept = await running.daemon.tuned[.historyDays]
        XCTAssertEqual(kept, 60)
    }

    /// The charts back to an hour take a week of measurements along, which
    /// the owner named nowhere.
    func testWhatTheOtherHalfDeletesIsToldFirstToo() async throws {
        try await hear("графики за неделю")
        func ask(_ hours: Int, preview: Bool = false, told: Bool = false) async throws -> HelperRouteResponse {
            var asked = SettingChangeRequest(
                key: "panel.charts_span", value: .number(Double(hours)), preview: preview, quote: "графики за неделю")
            asked.lossTold = told
            return try await self.ask(asked)
        }
        let week = try await ask(168)
        XCTAssertNil(week.payload["loses"])
        var kept = await running.daemon.tuned[.samplesHours]
        XCTAssertEqual(kept, 168)
        let seen = try await ask(1, preview: true)
        guard case let .string(lost)? = seen.payload["loses"] else { return XCTFail("\(seen.payload)") }
        XCTAssertTrue(lost.contains("history.samples_hours would go with panel.charts_span, from 168 to 24"), lost)
        let before = try Data(contentsOf: file)
        try await refused("setting_loses") { try await ask(1) }
        XCTAssertEqual(try Data(contentsOf: file), before)
        // Named, what is kept stays, and the charts alone move.
        _ = try await self.ask(SettingChangeRequest(
            key: "history.samples_hours", value: .number(168), quote: "графики за неделю"))
        _ = try await ask(1)
        kept = await running.daemon.tuned[.samplesHours]
        XCTAssertEqual(kept, 168)
    }

    /// The owner is to hear of the number they did not name.
    func testTheOtherHalfOfAPairIsToldOf() async throws {
        let words = "отпускай крышку при 30%"
        try await hear(words)
        let (release, resume) = ("sleep.lid_release_charge", "sleep.lid_resume_charge")
        let went: JSONValue = .object(["key": .string(resume), "was": .number(25), "now": .number(35)])
        let seen = try await ask(SettingChangeRequest(key: release, value: .number(30), preview: true))
        XCTAssertEqual(seen.payload["also"], went)
        XCTAssertNil(try? Data(contentsOf: file))
        let done = try await ask(SettingChangeRequest(key: release, value: .number(30), quote: words))
        XCTAssertEqual(done.payload["also"], went)
        guard case let .string(note)? = done.payload["note"] else { return XCTFail("\(done.payload)") }
        XCTAssertTrue(note.contains("\(resume) went with it, from 25 to 35: tell the owner"), note)
        XCTAssertEqual(running.daemon.tuned[.lidResumeCharge], 35)

        let row = try await describe(SettingsQuestion(keys: [resume]))
        guard case let .array(rows)? = row.payload["settings"], case let .object(fields)? = rows.first
        else { return XCTFail("\(row.payload)") }
        XCTAssertEqual(fields["goes_by"], .string(release))
        XCTAssertEqual(fields["value"], .number(35))
        XCTAssertEqual(fields["changed"], .bool(false))
        guard case let .array(own)? = fields["changes"], case let .object(moved)? = own.first
        else { return XCTFail("its own history says nothing: \(fields)") }
        XCTAssertEqual(moved["also"], went)
        let all = try await describe(SettingsQuestion(changes: true))
        guard case let .array(changes)? = all.payload["changes"], case let .object(last)? = changes.first
        else { return XCTFail("\(all.payload)") }
        XCTAssertEqual(last["also"], went)
    }

    /// «Предупреждай при 60 %»: the number, what goes with it, and what a grade
    /// chosen later takes back (task 563).
    func testANumberOfARuleIsNamedAndTheGradeTakesItBack() async throws {
        let rule = "incidents.host_cpu_sustained"
        let (opens, closes) = ("\(rule).opens_at", "\(rule).closes_at")
        func ask(_ key: String, _ value: JSONValue, _ words: String, keeping: Bool = false) async throws -> [String: JSONValue] {
            try await self.ask(
                SettingChangeRequest(key: key, value: value, keepNumbers: keeping, quote: words)).payload
        }
        func row(_ key: String) async throws -> [String: JSONValue] {
            let read = try await describe(SettingsQuestion(keys: [rule]))
            guard case let .array(rows)? = read.payload["settings"] else { return [:] }
            return rows.lazy.compactMap { if case let .object(row) = $0, row["key"] == .string(key) { row } else { nil } }
                .first ?? [:]
        }
        try await hear("предупреждай о процессоре при 60 %")
        let named = try await ask(opens, .number(60), "при 60 %")
        XCTAssertEqual(named["in_effect"], .bool(true))
        XCTAssertEqual(
            named["also"], .object(["key": .string(closes), "was": .number(75), "now": .number(50)]))
        var (found, half) = (try await row(opens), try await row(closes))
        XCTAssertEqual([found["value"], found["changed"], found["goes_by"]], [.number(60), .bool(true), nil])
        XCTAssertEqual([half["value"], half["changed"], half["goes_by"]], [.number(50), .bool(false), .string(opens)])
        found = try await row("\(rule).holds_for")
        XCTAssertEqual([found["value"], found["goes_by"]], [.number(5), .string(rule)])
        found = try await row(rule)
        XCTAssertEqual([found["value"], found["own_grade"]], [.string("medium"), .string("medium")])
        let all = try await describe()
        guard case let .object(groups)? = all.payload["groups"], case let .array(lines)? = groups["incidents"]
        else { return XCTFail("\(all.payload)") }
        XCTAssertTrue(lines.contains {
            if case let .string(line) = $0 { line.hasPrefix(rule) && line.hasSuffix("; own numbers: opens_at 60") } else { false }
        }, "\(lines)")

        // Off keeps them, says what a number of it does, and on again has them.
        try await hear("выключи процессор")
        _ = try await ask(rule, .string("off"), "выключи")
        try await hear("нет, при 65 %")
        let idle = try await ask(opens, .number(65), "при 65 %")
        XCTAssertEqual(idle["in_effect"], .bool(false))
        guard case let .string(why)? = idle["no_effect"] else { return XCTFail("\(idle)") }
        XCTAssertTrue(why.contains("keep_numbers"), why)
        found = try await row(rule)
        XCTAssertEqual([found["value"], found["own_grade"]], [.string("off"), .string("medium")])
        let on = try await ask(rule, .string("medium"), "при 65 %", keeping: true)
        XCTAssertNil(on["numbers_gone"])
        found = try await row(opens)
        XCTAssertEqual(found["value"], .number(65))

        // The grade, and what it takes back, told to the owner.
        try await hear("верни среднюю")
        let back = try await ask(rule, .string("medium"), "верни среднюю")
        XCTAssertEqual(back["changed"], .bool(true))
        XCTAssertEqual(back["numbers_gone"], .array([
            .object(["key": .string(opens), "was": .number(65), "now": .number(85)]),
            .object(["key": .string(closes), "was": .number(55), "now": .number(75)]),
        ]))
        guard case let .string(note)? = back["note"] else { return XCTFail("\(back)") }
        XCTAssertTrue(note.contains("numbers_gone"), note)
    }

    /// The owner names gibibytes, and the share of the disk would speak first.
    func testNoMeasureOfTheDiskLeftDoesNothing() async throws {
        let words = "о диске не предупреждай ни по гигабайтам, ни по процентам"
        try await hear(words)
        let disk = "incidents.low_disk_space"
        func zero(_ name: String) async throws -> [String: JSONValue] {
            try await ask(SettingChangeRequest(key: "\(disk).\(name)", value: .number(0), quote: words)).payload
        }
        let one = try await zero("warns_percent")
        XCTAssertEqual(one["in_effect"], .bool(true))
        XCTAssertNil(one["also"], "the critical mark was not asked to move")
        XCTAssertEqual(
            one["effect_was"],
            .string("an alert with less than 10 GiB or 10% of the disk free, a critical one under 3 GiB or 3% of the disk"))
        XCTAssertEqual(
            one["effect_now"],
            .string("an alert with less than 10 GiB free, a critical one under 3 GiB or 3% of the disk, never before the first"))
        let warns = try await zero("warns_gib")
        XCTAssertEqual(warns["in_effect"], .bool(true))
        XCTAssertEqual(
            warns["effect_now"], .string("only a critical alert, with less than 3 GiB or 3% of the disk free"))
        _ = try await zero("critical_percent")
        let both = try await zero("critical_gib")
        XCTAssertEqual(both["in_effect"], .bool(false))
        XCTAssertEqual(both["no_effect"], .string("every number of \(disk) is 0"))
    }

    func testTheChangesAreToldTheLatestFirst() async throws {
        try await hear("пусть идут три")
        _ = try await set(3, quote: "пусть идут три")
        try Data("runs.at_once = 4\n".utf8).write(to: file)
        let all = try await describe(SettingsQuestion(changes: true))
        let one = try await describe(SettingsQuestion(keys: [runs]))
        guard case let .array(changes)? = all.payload["changes"], case let .object(hand)? = changes.first,
              case let .object(asked)? = changes.last, case let .array(rows)? = one.payload["settings"],
              case let .object(row)? = rows.first
        else { return XCTFail("\(all.payload)") }
        XCTAssertEqual(row["changes"], .array(changes))
        XCTAssertEqual(hand["by"], .string("file"))
        XCTAssertEqual(hand["was"], .number(3))
        XCTAssertEqual(hand["now"], .number(4))
        XCTAssertEqual(asked["was"], .null)
        XCTAssertEqual(asked["session_name"], .string("lead"))
        XCTAssertEqual(asked["words"], .string("пусть идут три"))
    }

    // MARK: - What the window tells

    func testTheWindowTellsOfAWrongLineOnceAcrossARestart() async throws {
        func shown() async -> SettingsProblems? { await running.daemon.shared.snapshot()?.settingsProblems }
        func edit(_ text: String) async throws {
            try Data(text.utf8).write(to: file)
            // One too fresh to read is read at the next look.
            await running.daemon.runSamplingCycle()
            await running.daemon.runSamplingCycle()
        }
        func announce(_ id: String, by pid: Int32) async throws {
            _ = try await running.daemon.handle(.settingsProblemsAnnounced(id), context: caller(pid))
        }
        try await edit("runs.at_once = 3\n")
        let none = await shown()
        XCTAssertNil(none)
        try await edit("runs.at_once = 4000\nruns.atonce = 3\n")
        let found = await shown()
        let wrong = try XCTUnwrap(found)
        XCTAssertEqual([wrong.kind, wrong.key, wrong.found, wrong.kept], ["not_allowed", runs, "4000", "3"])
        XCTAssertEqual(wrong.count, 2)
        XCTAssertFalse(wrong.announced)
        do {
            try await announce(wrong.id, by: 4_142)
            XCTFail("an agent says it for the window")
        } catch {}
        try await announce(wrong.id, by: Self.window)
        let told = await shown()
        XCTAssertEqual(told?.announced, true)

        // The same mistakes on other lines, after a restart of the helper.
        await running.runtime.shutdown()
        running = try await fixture.start()
        try await edit("# mine\nruns.at_once = 4000\nruns.atonce = 3\n")
        let later = await shown()
        XCTAssertEqual(later?.announced, true)
        XCTAssertEqual(later?.line, 2)
        XCTAssertEqual(later?.kept, "3", "what was in force before stays")

        try await edit("runs.at_once = 3\n")
        let right = await shown()
        XCTAssertNil(right)
        try await edit("runs.at_once = 4000\nruns.atonce = 3\n")
        let again = await shown()
        XCTAssertEqual(again?.announced, false, "made anew, it is told anew")
    }

    // MARK: - The window's own (task 561)

    /// Two sessions read one list: the second would undo what the first was
    /// asked for, and is told what the list is now.
    func testAListIsChangedWholeAndFromWhatItIs() async throws {
        let key = "status_bar.right"
        guard case let .list(shipped)? = SettingCatalog()[key]?.byDefault(fixture.settingHost) else { return XCTFail(key) }
        func hiding(_ parts: String...) -> JSONValue {
            .array(shipped.map { .string((parts.contains($0) ? "-" : "") + $0) })
        }
        func change(_ value: JSONValue, from: JSONValue?, preview: Bool = false) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(
                key: key, value: value, from: from, preview: preview, quote: "убери процессор и память"))
        }
        try await hear("убери процессор и память")
        let asShipped = hiding()
        for value in [JSONValue.array([.string("-processor")]), .string("[\"-processor\"]")] {
            try await refused("setting_not_allowed") { try await change(value, from: asShipped) }
        }
        try await refused("setting_no_from") { try await change(hiding("processor"), from: nil) }
        let made = try await change(hiding("processor"), from: asShipped)
        XCTAssertEqual(made.payload["now"], hiding("processor"))

        for preview in [true, false] {
            do {
                _ = try await change(hiding("memory"), from: asShipped, preview: preview)
                XCTFail("undone")
            } catch let refusal as SettingRefusal {
                XCTAssertEqual(refusal.routeFailureCode, "setting_moved_on")
                XCTAssertTrue(refusal.routeFailureMessage.contains("\"-processor\""), refusal.routeFailureMessage)
            }
        }
        let both = try await change(hiding("processor", "memory"), from: hiding("processor"))
        XCTAssertEqual(both.payload["changed"], .bool(true))
        // Back to the default is made from nothing.
        let back = try await ask(SettingChangeRequest(key: key, reset: true, quote: "убери процессор и память"))
        XCTAssertEqual(back.payload["now"], asShipped)
        // And beside a plain setting it does no harm.
        let plain = try await ask(SettingChangeRequest(
            key: "signs.move", value: .bool(false), from: .bool(true), quote: "убери процессор"))
        XCTAssertEqual(plain.payload["now"], .bool(false))
    }

    /// A list no login of which is shown is asked for by nobody.
    func testHiddenLimitsAreNotCheckedAndTheSettingSaysSo() async throws {
        try Data("status_bar.right = [\"-claude_limits\", \"-codex_limits\"]\n".utf8).write(to: file)
        let told = try await describe(SettingsQuestion(keys: ["limits.check"]))
        guard case let .array(rows)? = told.payload["settings"], case let .object(row)? = rows.first else {
            return XCTFail("\(told.payload)")
        }
        XCTAssertNotNil(row["no_effect"])
    }

    /// Task 565: a login misheard would hide nothing, and the owner would
    /// hear that it did.
    func testOnlyALoginSaqlumeKnowsIsLeftOutOfTheStatusBar() async throws {
        let key = "status_bar.hidden_accounts"
        func change(_ logins: [String], from: [String]) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(
                key: key, value: .array(logins.map(JSONValue.string)), from: .array(from.map(JSONValue.string)),
                quote: "убери лимиты c1"))
        }
        await running.daemon.keepLimits(of: [nil, "c1", "c2"])
        try await hear("убери лимиты c1")
        let told = try await describe(SettingsQuestion(keys: [key]))
        guard case let .array(rows)? = told.payload["settings"], case let .object(row)? = rows.first,
              case let .array(known)? = row["known"] else { return XCTFail("\(told.payload)") }
        XCTAssertTrue(known.contains(.string("/shared")))
        XCTAssertEqual(known.suffix(2), [.string("c1"), .string("c2")])

        do {
            _ = try await change(["c9"], from: [])
            XCTFail("taken")
        } catch let refusal as SettingRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "setting_no_such_name")
            XCTAssertTrue(refusal.routeFailureMessage.contains("/shared, c1, c2"), refusal.routeFailureMessage)
        }
        let made = try await change(["c1"], from: [])
        XCTAssertEqual(made.payload["now"], .array([.string("c1")]))
        // One that signed out since stays where the owner put it.
        await running.daemon.keepLimits(of: [nil, "c2"])
        let both = try await change(["c1", "c2"], from: ["c1"])
        XCTAssertEqual(both.payload["changed"], .bool(true))
    }

    /// Task 565: a session names the colours it changes and no other, and the
    /// answer says of those alone.
    func testAColourIsChangedByItsNameAndTheRestStay() async throws {
        func paint(_ words: [String], preview: Bool = false) async throws -> [String: JSONValue] {
            try await self.ask(SettingChangeRequest(
                key: "panel.block_colours", value: .array(words.map(JSONValue.string)), preview: preview,
                quote: "процессы синим")).payload
        }
        func list(_ words: String...) -> JSONValue { .array(words.map(JSONValue.string)) }
        func standing() async throws -> SettingValue? {
            try await running.daemon.requireFoundation().settings.values.value(of: "panel.block_colours")
        }
        try await hear("процессы синим")
        _ = try await paint(["blue processes", "machine charts"])
        let seen = try await paint(["red processes", "session git"], preview: true)
        XCTAssertEqual(seen["was"], list("blue processes", "grey git"))
        XCTAssertEqual(seen["now"], list("red processes", "session git"))
        let made = try await paint(["red processes"])
        XCTAssertEqual(made["now"], list("red processes"))
        var now = try await standing()
        XCTAssertEqual(now, .list(["machine charts", "red processes"]))
        let gone = try await paint(["grey processes"])
        XCTAssertEqual(gone["now"], list("grey processes"))
        now = try await standing()
        XCTAssertEqual(now, .list(["machine charts"]))
        do {
            _ = try await paint(["machine git"])
            XCTFail("taken")
        } catch let refusal as SettingRefusal {
            XCTAssertTrue(
                refusal.routeFailureMessage.contains("for charts, alerts, processes alone"), refusal.routeFailureMessage)
        }
        let reset = try await ask(SettingChangeRequest(
            key: "panel.block_colours", reset: true, quote: "процессы синим"))
        XCTAssertEqual(reset.payload["now"], .array([]))
    }

    /// A queue is told by its project's folder; one gone keeps its colour.
    func testAQueueIsPaintedByTheNameSaqlumeHasForIt() async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        func paint(_ words: [String]) async throws -> JSONValue? {
            try await self.ask(SettingChangeRequest(
                key: "queues.colours", value: .array(words.map(JSONValue.string)), quote: "очередь зелёным")).payload["now"]
        }
        try await hear("очередь зелёным")
        try await running.daemon.showQueues(named: [(home + "/work/app", "main"), (home + "/play/app", "main"), ("/srv/x", "ci")])
        var now = try await paint(["green \(home)/work/app#main", "red x#ci"])
        XCTAssertEqual(now, .array([.string("green ~/work/app#main"), .string("red /srv/x#ci")]))
        do {
            _ = try await paint(["green app#main"])
            XCTFail("one of two was guessed")
        } catch let refusal as SettingRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "setting_no_such_name")
            XCTAssertTrue(
                refusal.routeFailureMessage.contains("~/play/app#main, ~/work/app#main"), refusal.routeFailureMessage)
        }
        try await running.daemon.showQueues(named: [])
        now = try await paint(["blue /srv/x#ci"])
        XCTAssertEqual(now, .array([.string("blue /srv/x#ci")]))
        let standing = try await running.daemon.requireFoundation().settings.values.value(of: "queues.colours")
        XCTAssertEqual(standing, .list(["blue /srv/x#ci", "green ~/work/app#main"]))
    }

    func testASectionIsPaintedByItsFolder() async throws {
        let key = SectionColours.key
        func paint(_ words: [String]) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(
                key: key, value: .array(words.map(JSONValue.string)), quote: "раздел app красным"))
        }
        try await hear("раздел app красным")
        do {
            _ = try await paint(["red ~/nowhere"])
            XCTFail("taken")
        } catch let refusal as SettingRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "setting_no_such_name")
            XCTAssertTrue(refusal.routeFailureMessage.contains("agents_terminals"), refusal.routeFailureMessage)
        }
        let made = try await paint(["red app"])
        guard case let .array(now)? = made.payload["now"], case let .string(word)? = now.first else {
            return XCTFail("\(made.payload)")
        }
        XCTAssertTrue(word.hasPrefix("red ") && word.hasSuffix("/app"), word)
        let off = try await paint(["parent app"])
        XCTAssertEqual(off.payload["was"], .array([.string(word)]))
        let left = try await running.daemon.requireFoundation().settings.values.value(of: key)
        XCTAssertEqual(left, .list([]))
    }

    func testAFontAndAnEditorAreOnesThisComputerHas() async throws {
        let window = try await answeringWindow()
        defer { window.cancel() }
        try await hear("поставь Fira Code пожирнее и открывай в Zed")
        func set(_ key: String, _ value: JSONValue, preview: Bool = false) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(key: key, value: value, preview: preview, quote: "поставь Fira Code"))
        }
        func note(_ answer: HelperRouteResponse) -> String {
            if case let .string(note)? = answer.payload["note"] { note } else { "" }
        }
        do {
            _ = try await set("console.font", .string("Comic Mono"), preview: true)
            XCTFail("taken")
        } catch let refusal as SettingRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "setting_not_installed")
            XCTAssertTrue(refusal.routeFailureMessage.hasSuffix("It has: Fira Code, Menlo."), refusal.routeFailureMessage)
        }
        // The standard font has two faces, and Fira Code no bold.
        try await refused("setting_not_installed") { try await set("console.weight", .number(300)) }
        _ = try await set("console.bold_weight", .number(700))
        let font = try await set("console.font", .string("fira code"))
        XCTAssertEqual(font.payload["now"], .string("Fira Code"))
        XCTAssertTrue(note(font).contains("console.bold_weight"), note(font))
        let weight = try await set("console.weight", .number(300))
        XCTAssertFalse(note(weight).contains("weight in"), note(weight))
        try await refused("setting_not_installed") { try await set("console.weight", .number(700)) }
        _ = try await set("console.weight", .number(400))
        let editor = try await set("code.editor", .string("Zed"))
        XCTAssertEqual(editor.payload["now"], .string("zed"))
        try await refused("setting_not_installed") { try await set("code.editor", .string("emacs")) }

        let told = try await describe(SettingsQuestion(keys: ["console.weight", "code.editor"]))
        guard case let .object(installed)? = told.payload["installed"], case let .array(fonts)? = installed["fonts"]
        else { return XCTFail("\(told.payload)") }
        XCTAssertEqual(fonts.count, 3)
        XCTAssertNotNil(installed["editors"])
        let whole = try await describe()
        XCTAssertNil(whole.payload["installed"], "the whole list asks the window for nothing")
    }

    /// The standard font lacks a weight as any other may: back to it, by a
    /// reset or by its empty name, the session hears of the weight that stays.
    func testTheStandardFontWithoutTheWeightInForceIsSaid() async throws {
        let window = try await answeringWindow()
        defer { window.cancel() }
        try await hear("поставь Fira Code потоньше, потом верни стандартный")
        func set(_ key: String, _ value: JSONValue?, reset: Bool = false) async throws -> HelperRouteResponse {
            try await self.ask(SettingChangeRequest(key: key, value: value, reset: reset, quote: "верни стандартный"))
        }
        func note(_ answer: HelperRouteResponse) -> String {
            if case let .string(note)? = answer.payload["note"] { note } else { "" }
        }
        for back in [nil, JSONValue.string("")] {
            _ = try await set("console.font", .string("Fira Code"))
            _ = try await set("console.weight", .number(300))
            let told = try await set("console.font", back, reset: back == nil)
            XCTAssertEqual(told.payload["changed"], .bool(true))
            XCTAssertTrue(note(told).contains("the weight in console.weight: it has 400"), note(told))
            _ = try await set("console.weight", nil, reset: true)
        }
        _ = try await set("console.font", .string("Fira Code"))
        let fits = try await set("console.font", nil, reset: true)
        XCTAssertFalse(note(fits).contains("weight in"), note(fits))
    }

    /// With the window closed there is nobody to ask, and the change is made.
    func testWithNoWindowNobodyChecksAndTheSessionIsTold() async throws {
        try await hear("поставь Fira Code")
        let made = try await ask(SettingChangeRequest(
            key: "console.font", value: .string("Fira Code"), quote: "поставь Fira Code"))
        XCTAssertEqual(made.payload["changed"], .bool(true))
        guard case let .string(note)? = made.payload["note"] else { return XCTFail("\(made.payload)") }
        XCTAssertTrue(note.contains("nobody knows whether this computer has it"), note)
        let told = try await describe(SettingsQuestion(keys: ["console.font"]))
        guard case let .object(installed)? = told.payload["installed"], case .string? = installed["fonts"] else {
            return XCTFail("\(told.payload)")
        }
    }

    // MARK: - Parts

    /// A window that has three font families, the standard one first, and two
    /// editors.
    private func answeringWindow() async throws -> Task<Void, Never> {
        func font(_ family: String, _ faces: [Int]) -> JSONValue {
            .object(["family": .string(family), "faces": .array(faces.map {
                .object(["weight": .number(Double($0)), "name": .string("face \($0)")])
            })])
        }
        let answers: [String: [String: JSONValue]] = [
            "fonts": ["fonts": .array([font("", [400, 700]), font("Fira Code", [300, 400, 500]), font("Menlo", [400, 700])])],
            "editors": ["editors": .array(["vscode", "zed"].map { .object(["id": .string($0), "name": .string($0)]) })],
        ]
        let daemon = try XCTUnwrap(running).daemon
        let started = await daemon.socket
        let events = await (try XCTUnwrap(started)).router.appCallEvents()
        return Task {
            for await event in events {
                guard case let .string(call)? = event.payload["call_id"],
                      case let .object(asked)? = event.payload["arguments"],
                      case let .string(kind)? = asked["kind"] else { continue }
                _ = try? await daemon.handle(.appCallDone(callID: call, result: answers[kind], error: nil))
            }
        }
    }

    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }

    private func settings() async -> SettingsDesk { try! await running.daemon.requireFoundation().settings }

    private func own(_ pid: Int32) async throws {
        let rows = await running.daemon.shared.snapshot()?.agents ?? []
        let id = pid == 4_141 ? "lead" : "second"
        let row = try XCTUnwrap(rows.first { $0.name == id }, "\(rows.map(\.name))")
        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
    }

    private func hear(_ words: String) async throws {
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now(), prompt: words)), context: .unknown)
        fixture.clock.advance(by: 5)
    }

    private func change(_ fields: [String: JSONValue]) async throws {
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerChange, payload: ["project": .string(project), "change": .object(fields)]),
            context: caller(Self.window))
    }

    @discardableResult
    private func ask(_ asked: SettingChangeRequest, by pid: Int32 = 4_142) async throws -> HelperRouteResponse {
        try await running.daemon.handle(.setSetting(asked), context: caller(pid))
    }

    @discardableResult
    private func set(_ number: Int, quote: String? = nil, by pid: Int32 = 4_142) async throws -> HelperRouteResponse {
        try await ask(SettingChangeRequest(key: runs, value: .number(Double(number)), quote: quote), by: pid)
    }

    private func set(json: JSONValue, quote: String) async throws -> HelperRouteResponse {
        try await ask(SettingChangeRequest(key: runs, value: json, quote: quote))
    }

    private func reset(quote: String) async throws -> HelperRouteResponse {
        try await ask(SettingChangeRequest(key: runs, reset: true, quote: quote))
    }

    private func describe(
        _ asked: SettingsQuestion = SettingsQuestion(), by pid: Int32 = 4_142
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(.describeSettings(asked), context: caller(pid))
    }

    private func refused(
        _ code: String, line: UInt = #line, _ body: () async throws -> HelperRouteResponse
    ) async throws {
        do {
            let answer = try await body()
            XCTFail("not refused: \(answer.payload)", line: line)
        } catch let refusal as any HelperRouteFailure {
            XCTAssertEqual(refusal.routeFailureCode, code, line: line)
        }
    }

    private func caller(_ pid: Int32) -> RequestContext { RequestContext(callerIdentity: Self.identity(pid)) }

    private static func identity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000), uid: getuid())
    }

    private static func process(_ pid: Int32, _ parent: Int32, _ path: String, _ cwd: String) -> ProcessSnapshot {
        let name = path.contains("/claude/") ? "claude" : (path as NSString).lastPathComponent
        return ProcessSnapshot(
            identity: identity(pid), parentPID: parent, resolvedExecutablePath: path, cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: name)
    }
}

private extension LiveHelperDaemon {
    func showQueues(named queues: [(project: String, name: String)]) throws {
        queuesShown = try queues.map {
            ProjectQueueState(
                try XCTUnwrap(QueueDescription(
                    project: $0.project, name: $0.name, places: 1, purpose: "Merges",
                    allowed: .init(words: "yes", at: Date(timeIntervalSince1970: 0), session: nil, own: nil))),
                desk: LoadDeskState(
                    held: false, places: 1, share: LoadShare(cpus: 1, memoryMB: 1), files: false, holders: [],
                    waiting: [], outside: []))
        }
    }

    func keepLimits(of logins: [String?]) {
        rateLimitBook.entries = logins.map {
            LoginRateLimits(accountSlot: $0, windows: [:], receivedAt: Date(timeIntervalSince1970: 0))
        }
    }
}

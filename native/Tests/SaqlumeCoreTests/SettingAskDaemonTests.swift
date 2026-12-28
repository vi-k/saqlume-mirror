import Foundation
import XCTest

@testable import SaqlumeCore

/// A setting under the owner's lock is changed by their press alone (task
/// 560): a session asks, a line of the file proposes, and what comes of the
/// answer.
final class SettingAskDaemonTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let first = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    private static let second = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a66"
    private static let window: Int32 = 7_171
    private let commands = "agents.run_commands"
    private let pictures = "agents.take_pictures"

    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func setUp() async throws {
        let claude = "/private/home/.local/share/claude/versions/2.1.300"
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true),
            processes: [[
                Self.process(4_141, 1, claude), Self.process(4_142, 4_141, "/bin/python3"),
                Self.process(4_343, 1, claude), Self.process(4_344, 4_343, "/bin/python3"),
                Self.process(Self.window, 1, DaemonFixture.windowPath),
            ]], signalsRetireProcesses: false)
        fixture.sessionMetadataByPID = [
            4_141: AgentSessionMetadata(name: "lead", reportedState: nil, sessionID: Self.first),
            4_343: AgentSessionMetadata(name: "second", reportedState: nil, sessionID: Self.second),
        ]
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        for name in ["lead", "second"] { try await own(name, true) }
        try await turn(goes: true)
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
    }

    // MARK: - A session asks

    func testAnAskChangesNothingTillTheOwnerPresses() async throws {
        let answer = try await ask(commands, .string("allow"), why: "  Нужен запуск\nсборки ")
        XCTAssertEqual(answer.type, "setting_asked")
        XCTAssertEqual(answer.payload["state"], .string("awaiting_owner"))
        XCTAssertEqual(answer.payload["was"], .string("ask"))
        XCTAssertEqual(answer.payload["asked"], .string("allow"))
        XCTAssertNotNil(answer.payload["effect_now"])
        var policy = await policy()
        XCTAssertEqual(policy, .ask)
        XCTAssertNil(try? Data(contentsOf: file))
        var made = try await changes()
        XCTAssertEqual(made, [], "nothing is decided yet")

        let shown = try await shownOne()
        XCTAssertEqual([shown.key, shown.by, shown.why, shown.sessionName], [
            commands, "session", "Нужен запуск сборки", "lead",
        ])
        XCTAssertEqual([shown.now, shown.asked], [.string("ask"), .string("allow")])
        let row = try await row("lead")
        XCTAssertEqual(shown.sessionID, row.id)

        // Again the same is the same ask.
        try await ask(commands, .string("allow"), why: "снова")
        let still = try await shownOne()
        XCTAssertEqual(still, shown)
        let described = try await describe(commands)
        XCTAssertEqual(described["owner_confirms"], .bool(true))
        guard case let .object(waits)? = described["asked"] else { return XCTFail("\(described)") }
        XCTAssertEqual(waits["value"], .string("allow"))

        try await press(shown.id, true)
        policy = await self.policy()
        XCTAssertEqual(policy, .allow)
        XCTAssertEqual(lines, ["agents.run_commands = \"allow\""])
        let left = await asks()
        XCTAssertEqual(left, [])
        made = try await changes()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made.first?.by, .window)
        XCTAssertEqual(made.first?.askedBy, .session(id: "claude \(Self.first)", name: "lead"))
        XCTAssertNil(made.first?.refused)
        let note = try await readNote()
        XCTAssertEqual(
            note, "Saqlume: the owner agreed: agents.run_commands is now \"allow\" (it was \"ask\").")
        try await refused("setting_ask_gone") { try await self.press(shown.id, true) }
    }

    func testOnlyTheWindowAnswers() async throws {
        try await ask(commands, .string("allow"))
        let id = try await shownOne().id
        for pid: Int32 in [4_142, 4_344] {
            do {
                _ = try await running.daemon.handle(.answerSettingAsk(id: id, change: true), context: caller(pid))
                XCTFail("a session answers for the owner")
            } catch { XCTAssertEqual(error as? LiveHelperDaemonError, .ownerOnlySetting) }
        }
        let policy = await policy()
        XCTAssertEqual(policy, .ask)
        let left = await asks()
        XCTAssertEqual(left.count, 1)
    }

    func testWhatIsWrongInAnAskIsSaidAtOnce() async throws {
        try await refused("setting_no_reason") { try await self.ask(self.commands, .string("allow"), why: " \n") }
        try await refused("setting_not_allowed") { try await self.ask(self.commands, .string("yes")) }
        let same = try await ask(commands, .string("ask"), why: nil)
        XCTAssertEqual(same.payload["changed"], .bool(false))
        #if os(Linux)
        // No session has a command run there, whatever the setting says.
        XCTAssertEqual(same.payload["in_effect"], .bool(false))
        XCTAssertNotNil(same.payload["no_effect"])
        #else
        XCTAssertEqual(same.payload["in_effect"], .bool(true))
        XCTAssertNil(same.payload["no_effect"])
        #endif
        let tried = try await running.daemon.handle(
            .setSetting(SettingChangeRequest(key: commands, value: .string("deny"), preview: true)),
            context: caller(4_142))
        XCTAssertEqual(tried.payload["preview"], .bool(true))
        XCTAssertEqual(tried.payload["now"], .string("deny"))
        let left = await asks()
        XCTAssertEqual(left, [])
        try await ask(commands, .string("allow"), why: String(repeating: "ы", count: 400))
        let why = try await shownOne().why
        XCTAssertEqual(why?.count, SettingAsks.longestReason)
        XCTAssertEqual(why?.last, "…")
    }

    // MARK: - Refused

    func testARefusalStandsTillTheOwnerWritesToTheSession() async throws {
        try await ask(commands, .string("allow"))
        try await press(try await shownOne().id, false)
        let policy = await policy()
        XCTAssertEqual(policy, .ask)
        XCTAssertNil(try? Data(contentsOf: file))
        let made = try await changes()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(made.first?.refused, .text("allow"))
        XCTAssertEqual(made.first?.was, made.first?.now)
        XCTAssertEqual(made.first?.askedBy, .session(id: "claude \(Self.first)", name: "lead"))
        let note = try await readNote()
        XCTAssertEqual(note?.contains("the owner chose not to change agents.run_commands: it stays \"ask\""), true)

        try await refused("setting_refused") { try await self.ask(self.commands, .string("allow")) }
        let described = try await describe(commands)
        XCTAssertNotNil(described["refused"])
        guard case let .array(told)? = described["changes"], case let .object(change)? = told.first
        else { return XCTFail("\(described)") }
        XCTAssertEqual(change["refused"], .string("allow"))
        XCTAssertEqual(change["asked_by"], .string("session"))
        XCTAssertEqual(change["session_name"], .string("lead"))
        // Another value, and another session, were refused nothing.
        try await ask(commands, .string("deny"))
        try await ask(commands, .string("allow"), by: 4_344)

        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await refused("setting_refused") { try await self.ask(self.commands, .string("allow")) }
        // What the helper itself types is not the owner's.
        try await hear("Saqlume: the owner chose not to change agents.run_commands")
        try await refused("setting_refused") { try await self.ask(self.commands, .string("allow")) }
        try await hear("попробуй ещё раз")
        let again = try await ask(commands, .string("allow"))
        XCTAssertEqual(again.type, "setting_asked")
    }

    /// The refusals of a session that ended go with it, but not before the
    /// helper has looked who is there.
    func testRefusalsOfASessionThatEndedAreForgotten() async throws {
        try await ask(commands, .string("allow"))
        try await press(try await shownOne().id, false)
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(locks().refused.count, 1)
        fixture.processProvider.list([Self.process(Self.window, 1, DaemonFixture.windowPath)])
        await running.runtime.shutdown()
        XCTAssertEqual(locks().refused.count, 1)
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(locks().refused, [])
    }

    // MARK: - What goes by itself

    func testAnAskGoesWithItsSessionAndWithWhatItAskedFor() async throws {
        try await ask(commands, .string("allow"))
        try await ask(pictures, .string("deny"), by: 4_344)
        var left = await asks()
        XCTAssertEqual(left.map(\.key), [commands, pictures])
        try await running.daemon.changeSetting(commands, to: .text("deny"), by: .window)
        left = await asks()
        XCTAssertEqual(left.first?.now, .string("deny"), "the plaque says what is so now")
        try await running.daemon.changeSetting(commands, to: .text("allow"), by: .window)
        left = await asks()
        XCTAssertEqual(left.map(\.key), [pictures])
        let note = try await readNote()
        XCTAssertEqual(note, "Saqlume: agents.run_commands is already \"allow\": nothing is left to ask.")

        try await own("second", false)
        await running.daemon.runSamplingCycle()
        left = await asks()
        XCTAssertEqual(left, [])
    }

    // MARK: - Monitoring

    /// A session is told not to ask again while one waits, so the ask waits
    /// over a restart of the helper too (task 594).
    func testAnAskWaitsOverARestart() async throws {
        try await ask(commands, .string("allow"), why: "Нужна сборка")
        let shown = try await shownOne()
        await running.runtime.shutdown()

        running = try await fixture.start()
        // Its session is not the owner's till the window has said so.
        for _ in 0..<3 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
            let still = try await shownOne()
            XCTAssertEqual(still, shown)
        }
        try await own("lead", true)
        try await turn(goes: true)
        // The same again is the one that waits, another takes its place.
        try await ask(commands, .string("allow"))
        let same = try await shownOne()
        XCTAssertEqual(same.id, shown.id)

        try await press(shown.id, true)
        let policy = await policy()
        XCTAssertEqual(policy, .allow)
        let note = try await readNote()
        XCTAssertEqual(
            note, "Saqlume: the owner agreed: agents.run_commands is now \"allow\" (it was \"ask\").")
        XCTAssertEqual(locks().waiting, [])
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let left = await asks()
        XCTAssertEqual(left, [], "an answered one is not kept")
    }

    /// An ask that could not be written down is written with the next cycle.
    func testAnAskThatDidNotReachTheDiskIsWrittenAgain() async throws {
        let state = fixture.root.appendingPathComponent(HelperStateFile.name)
        let aside = fixture.root.appendingPathComponent("aside.json")
        try FileManager.default.moveItem(at: state, to: aside)
        try FileManager.default.createDirectory(
            at: state.appendingPathComponent("in-the-way"), withIntermediateDirectories: true)
        try await ask(commands, .string("allow"))
        let waiting = await asks()
        XCTAssertEqual(waiting.count, 1)
        try FileManager.default.removeItem(at: state)
        try FileManager.default.moveItem(at: aside, to: state)
        XCTAssertEqual(locks().waiting, [])

        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(locks().waiting.count, 1)
    }

    /// One whose session ended while no helper ran goes at the first look.
    func testAnAskKeptOverARestartGoesWithItsSession() async throws {
        try await ask(commands, .string("allow"))
        XCTAssertEqual(locks().waiting.count, 1)
        await running.runtime.shutdown()
        fixture.processProvider.list([Self.process(Self.window, 1, DaemonFixture.windowPath)])
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let left = await asks()
        XCTAssertEqual(left, [])
        XCTAssertEqual(locks().waiting, [])
    }

    /// One whose session never comes back as the owner's does not wait for
    /// ever.
    func testAnAskKeptOverARestartWaitsForItsSessionAWhile() async throws {
        try await ask(commands, .string("allow"))
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await own("lead", false)
        await running.daemon.runSamplingCycle()
        var left = await asks()
        XCTAssertEqual(left.count, 1)
        fixture.clock.advance(by: LiveHelperDaemon.recalledAskPatience)
        await running.daemon.runSamplingCycle()
        left = await asks()
        XCTAssertEqual(left, [])
    }

    func testMonitoringIsTurnedOffByThePressAndOnByNoSession() async throws {
        try await ask("agents.watch", .bool(false))
        try await ask(commands, .string("allow"), by: 4_344)
        let id = try await XCTUnwrapAsync(await asks().first { $0.key == "agents.watch" }).id
        try await press(id, true)
        let watched = await running.daemon.shared.settings().monitoringEnabled
        XCTAssertFalse(watched)
        XCTAssertEqual(lines, ["agents.watch = false"])
        let note = try await readNote()
        XCTAssertEqual(note, "Saqlume: the owner agreed: agents.watch is now false (it was true).")
        await running.daemon.runSamplingCycle()
        let left = await running.daemon.settingAsks.all
        XCTAssertEqual(left, [])
        try await refused("monitoring_off") { try await self.ask("agents.watch", .bool(true)) }
        try await refused("monitoring_off") { try await self.ask("app.theme", .string("dark")) }
    }

    /// A session that waits for a permission as monitoring is turned off is
    /// left the answer: no later cycle would find it.
    func testASessionWaitingForAPermissionIsLeftANote() async throws {
        try await ask("agents.watch", .bool(false))
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PermissionRequest", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now(), askedTool: "Bash", askedWhat: "git add *")), context: .inProcess)
        await running.daemon.runSamplingCycle()
        let state = try await row("lead").state
        XCTAssertEqual(state, AgentSessionState.waitingPermission.rawValue)
        try await press(try await shownOne().id, true)
        await running.daemon.runSamplingCycle()
        let note = try await readNote()
        XCTAssertEqual(note, "Saqlume: the owner agreed: agents.watch is now false (it was true).")
    }

    // MARK: - The file

    /// `state.json` says the settings were moved out of `settings.json`: what
    /// the owner refuses before they are writes none (task 559).
    func testARefusalBeforeTheSettingsAreMovedDoesNotEndTheMove() async throws {
        await running.runtime.shutdown()
        let files = HelperStateFile(data: fixture.root)
        var chosen = Settings(sleepMode: .always, monitoringEnabled: true)
        chosen.theme = .light
        try FileManager.default.removeItem(at: files.url)
        try? FileManager.default.removeItem(at: file)
        try JSONEncoder().encode(chosen).write(to: files.formerURL)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        try await own("lead", true)
        try await ask(commands, .string("allow"))
        try await press(try await shownOne().id, false)
        try await refused("setting_refused") { try await self.ask(self.commands, .string("allow")) }
        await running.runtime.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.url.path))

        try FileManager.default.removeItem(at: file)
        running = try await fixture.start()
        let settings = await running.daemon.shared.settings()
        XCTAssertEqual(settings.theme, .light)
        XCTAssertEqual(settings.sleepMode, .always)
    }

    func testALineOfTheFileWaitsForThePress() async throws {
        try await edit("# mine\nagents.run_commands = \"allow\"\n")
        var policy = await policy()
        XCTAssertEqual(policy, .ask)
        let shown = try await shownOne()
        XCTAssertEqual([shown.key, shown.by], [commands, "file"])
        XCTAssertEqual([shown.now, shown.asked], [.string("ask"), .string("allow")])
        XCTAssertNil(shown.sessionID)
        XCTAssertNil(shown.why)

        try await press(shown.id, false)
        XCTAssertEqual(text, "# mine\n")
        var left = await asks()
        XCTAssertEqual(left, [])
        var made = try await changes()
        XCTAssertEqual(made.map(\.refused), [.text("allow")])
        XCTAssertEqual(made.first?.askedBy, .file)

        try await edit("# mine\nagents.run_commands = \"allow\"\n")
        try await press(try await shownOne().id, true)
        policy = await self.policy()
        XCTAssertEqual(policy, .allow)
        XCTAssertEqual(text, "# mine\nagents.run_commands = \"allow\"\n")
        left = await asks()
        XCTAssertEqual(left, [])
        made = try await changes()
        XCTAssertEqual(made.last?.now, .text("allow"))
        XCTAssertEqual(made.last?.askedBy, .file)

        // The line taken out proposes the default.
        try await edit("# mine\n")
        let back = try await shownOne()
        XCTAssertEqual([back.now, back.asked], [.string("allow"), .string("ask")])
    }

    /// The owner agrees to what the plaque says, not to what was written a
    /// moment later.
    func testALineWrittenSinceIsAskedAboutAnew() async throws {
        try await edit("agents.run_commands = \"deny\"\n")
        let shown = try await shownOne()
        try Data("agents.run_commands = \"allow\"\n".utf8).write(to: file)
        try await refused("setting_ask_gone") { try await self.press(shown.id, true) }
        let policy = await policy()
        XCTAssertEqual(policy, .ask)
        let next = try await shownOne()
        XCTAssertEqual(next.asked, .string("allow"))
    }

    // MARK: - The words

    func testASessionAtRestIsToldByTheWindow() async throws {
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
        try await ask(commands, .string("allow"))
        try await turn(goes: false)
        try await press(try await shownOne().id, true)
        await said()
        var calls = await window.calls
        XCTAssertEqual(calls.map(\.name), ["session_say"])
        XCTAssertEqual(calls.first?.arguments["holder"], .string("claude \(Self.first)"))
        guard case let .string(text)? = calls.first?.arguments["text"] else { return XCTFail("\(calls)") }
        XCTAssertTrue(text.hasPrefix("Saqlume: the owner agreed"))
        await running.daemon.runSamplingCycle()
        await said()
        calls = await window.calls
        XCTAssertEqual(calls.count, 1)
        await window.close()
    }

    /// A note the turn ended without reading is typed; read, it is not.
    func testANoteNotReadByTheEndOfTheTurnIsTyped() async throws {
        for wasRead in [false, true] {
            let window = try await FixtureWindow.open(on: running.daemon, answering: [:])
            try await ask(commands, .string(wasRead ? "deny" : "allow"))
            try await press(try await shownOne().id, true)
            if wasRead {
                let note = try await readNote()
                XCTAssertNotNil(note)
            }
            try await turn(goes: false)
            await running.daemon.runSamplingCycle()
            await said()
            let calls = await window.calls
            XCTAssertEqual(calls.count, wasRead ? 0 : 1)
            let words = await running.daemon.ownerAnswers
            XCTAssertEqual(words, [])
            let note = try await readNote()
            XCTAssertNil(note)
            await window.close()
            try await turn(goes: true)
        }
    }

    func testARefusalOfTheWindowIsFollowedByAnotherAskingAMinuteLater() async throws {
        let window = try await FixtureWindow.open(on: running.daemon, answering: [:], refusing: true)
        try await ask(commands, .string("allow"))
        try await turn(goes: false)
        try await press(try await shownOne().id, true)
        await said()
        for (seconds, asked) in [(20.0, 1), (45.0, 2)] {
            fixture.clock.advance(by: seconds)
            await running.daemon.runSamplingCycle()
            await said()
            let calls = await window.calls
            XCTAssertEqual(calls.count, asked)
        }
        await window.close()
    }

    // MARK: - Parts

    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }
    private var text: String? { (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } }
    private var lines: [String] {
        (text ?? "").split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
    }
    private func locks() -> SettingLocks { HelperStateFile(data: fixture.root).readLocks() }
    private func policy() async -> AgentRunPolicy { await running.daemon.shared.settings().agentRunPolicy }
    private func asks() async -> [SettingAskShown] { await running.daemon.shared.snapshot()?.settingAsks ?? [] }
    private func changes() async throws -> [SettingChange] {
        try await running.daemon.requireFoundation().settings.journal.changes
    }

    private func shownOne(line: UInt = #line) async throws -> SettingAskShown {
        let all = await asks()
        XCTAssertEqual(all.count, 1, line: line)
        return try XCTUnwrap(all.first, line: line)
    }

    private func XCTUnwrapAsync<Value>(_ value: Value?) async throws -> Value { try XCTUnwrap(value) }

    private func row(_ name: String) async throws -> AgentSession {
        let rows = await running.daemon.shared.snapshot()?.agents ?? []
        return try XCTUnwrap(rows.first { $0.name == name }, "\(rows.map(\.name))")
    }

    private func own(_ name: String, _ own: Bool) async throws {
        _ = try await running.daemon.handle(
            .setSessionOwn(.session(try await row(name).id), own: own), context: .inProcess)
    }

    private func turn(goes: Bool) async throws {
        fixture.clock.advance(by: 5)
        for session in [Self.first, Self.second] {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: goes ? "PreToolUse" : "Stop", sessionID: session, cwdBasename: "app",
                timestamp: fixture.clock.now())), context: .inProcess)
        }
        // The end of a turn is believed a few seconds later.
        if !goes { fixture.clock.advance(by: 20) }
        await running.daemon.runSamplingCycle()
    }

    private func hear(_ words: String) async throws {
        fixture.clock.advance(by: 5)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "UserPromptSubmit", sessionID: Self.first, cwdBasename: "app",
            timestamp: fixture.clock.now(), prompt: words)), context: .unknown)
    }

    private func said() async {
        for saying in await running.daemon.answerSaying.values { await saying.value }
    }

    private func edit(_ text: String) async throws {
        try Data(text.utf8).write(to: file)
        fixture.clock.advance(by: 5)
        try FileManager.default.setAttributes(
            [.modificationDate: fixture.clock.now().addingTimeInterval(-3)], ofItemAtPath: file.path)
        await running.daemon.runSamplingCycle()
    }

    @discardableResult
    private func ask(
        _ key: String, _ value: JSONValue, why: String? = "для дела", by pid: Int32 = 4_142
    ) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .setSetting(SettingChangeRequest(key: key, value: value, why: why)), context: caller(pid))
    }

    @discardableResult
    private func press(_ id: String, _ change: Bool) async throws -> HelperRouteResponse {
        try await running.daemon.handle(.answerSettingAsk(id: id, change: change), context: caller(Self.window))
    }

    private func describe(_ key: String) async throws -> [String: JSONValue] {
        let read = try await running.daemon.handle(
            .describeSettings(SettingsQuestion(keys: [key])), context: caller(4_142))
        guard case let .array(rows)? = read.payload["settings"], case let .object(row)? = rows.first
        else { throw Unread(answer: "\(read.payload)") }
        return row
    }

    private struct Unread: Error { let answer: String }

    /// The session's next call takes the note.
    private func readNote() async throws -> String? {
        try await XCTUnwrapAsync(await running.daemon.settingNoticeBox).take(vendor: .claude, sessionID: Self.first)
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

    private static func process(_ pid: Int32, _ parent: Int32, _ path: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: identity(pid), parentPID: parent, resolvedExecutablePath: path, cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024,
            basename: path.contains("/claude/") ? "claude" : (path as NSString).lastPathComponent)
    }
}

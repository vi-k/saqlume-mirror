import Foundation
import XCTest

@testable import SaqlumeCore

/// The settings under the owner's lock (task 560): in force is what the
/// owner's press put into the helper's state, and the settings file shows it.
final class LockedSettingTests: XCTestCase {
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!
    private let commands = "agents.run_commands"

    override func setUpWithError() throws {
        fixture = try DaemonFixture(settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true))
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture.remove()
    }

    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }
    private var state: URL { fixture.root.appendingPathComponent(HelperStateFile.name) }

    private func start() async throws { running = try await fixture.start() }

    private func again() async throws {
        await running.runtime.shutdown()
        try await start()
    }

    /// The lines of the file but for the header.
    private var lines: [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix("#") }
    }

    private func edit(_ text: String) throws {
        try Data(text.utf8).write(to: file)
        // Old enough to be read at the first look.
        try FileManager.default.setAttributes(
            [.modificationDate: fixture.clock.now().addingTimeInterval(-60)], ofItemAtPath: file.path)
    }

    /// Gone long enough to be no editor at work.
    private func erase() async throws {
        try FileManager.default.removeItem(at: file)
        await look()
        await look()
    }

    private func look() async { await running.daemon.noticeSettings() }

    private func press(_ key: String, _ value: JSONValue?) async throws {
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: key, value: value, reset: value == nil)), context: .inProcess)
    }

    private func settings() async -> Settings { await running.daemon.shared.settings() }
    private func desk() async throws -> SettingsDesk { try await running.daemon.requireFoundation().settings }
    private func offered() async throws -> [String: SettingValue] { try await desk().offered }
    private func changes() async throws -> [SettingChange] { try await desk().journal.changes }
    private func locks() -> SettingLocks { HelperStateFile(data: fixture.root).readLocks() }

    // MARK: - The file shows what is in force

    func testAPressIsInForceAndInTheFile() async throws {
        try await start()
        try await press(commands, .string("deny"))
        try await press("agents.watch", .bool(false))
        let now = await settings()
        XCTAssertEqual(now.agentRunPolicy, .deny)
        XCTAssertFalse(now.monitoringEnabled)
        XCTAssertEqual(lines, ["agents.run_commands = \"deny\"", "agents.watch = false"])
        XCTAssertEqual(locks().owed, [])
        var waits = try await offered()
        XCTAssertEqual(waits, [:])
        let problems = try await desk().problems
        XCTAssertNil(problems)

        try await again()
        let after = await settings()
        XCTAssertEqual(after, now)
        waits = try await offered()
        XCTAssertEqual(waits, [:])

        try await press(commands, .string("ask"))
        XCTAssertEqual(lines, ["agents.watch = false"], "the default has no line")
        let made = try await changes()
        XCTAssertEqual(made.map(\.key), [commands, "agents.watch", commands])
        XCTAssertEqual(made.map(\.now), [.text("deny"), .flag(false), nil])
        XCTAssertTrue(made.allSatisfy { $0.by == .window && $0.askedBy == nil && $0.refused == nil })
    }

    /// The setting holds though its line cannot be written, and the line comes
    /// as soon as it can, after a restart too.
    func testAFileThatCannotBeWrittenKeepsNoSettingBack() async throws {
        for restarts in [false, true] {
            try? FileManager.default.removeItem(at: file)
            try await start()
            if await settings().agentRunPolicy == .deny { try await press(commands, nil) }
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            try await press(commands, .string("deny"))
            var policy = await settings().agentRunPolicy
            XCTAssertEqual(policy, .deny)
            XCTAssertEqual(locks().owed, [commands])
            let made = try await changes()
            XCTAssertEqual(made.last?.now, .text("deny"))
            if restarts { try await again() }
            try FileManager.default.removeItem(at: file)
            await look()
            await look()
            XCTAssertEqual(lines, ["agents.run_commands = \"deny\""], "restarts: \(restarts)")
            XCTAssertEqual(locks().owed, [])
            policy = await settings().agentRunPolicy
            XCTAssertEqual(policy, .deny)
            await running.runtime.shutdown()
        }
    }

    /// Cut short before the line was written, the state says it is owed: the
    /// old line is no proposal to take the press back.
    func testAPressCutShortBeforeItsLineIsNotTakenBack() async throws {
        try await start()
        try await press(commands, .string("deny"))
        await running.runtime.shutdown()
        var fields = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: state))
        fields["lines_owed"] = .array([.string(commands)])
        try JSONEncoder().encode(fields).write(to: state)
        try edit("agents.run_commands = \"allow\"\n")
        try await start()
        let policy = await settings().agentRunPolicy
        XCTAssertEqual(policy, .deny)
        XCTAssertEqual(lines, ["agents.run_commands = \"deny\""])
        let waits = try await offered()
        XCTAssertEqual(waits, [:])
    }

    // MARK: - The first start

    /// The state of the version before: no word of the lines.
    private func former(_ policy: AgentRunPolicy, file text: String?) async throws {
        try await start()
        try await press(commands, .string(policy.rawValue))
        await running.runtime.shutdown()
        var fields = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: state))
        fields["lines_owed"] = nil
        try JSONEncoder().encode(fields).write(to: state)
        try? FileManager.default.removeItem(at: file)
        if let text { try edit(text) }
        try await start()
    }

    func testTheFirstStartWritesWhatWasChosenBefore() async throws {
        try await former(.deny, file: "app.theme = \"dark\"\n")
        XCTAssertEqual(lines, ["app.theme = \"dark\"", "agents.run_commands = \"deny\""])
        let waits = try await offered()
        XCTAssertEqual(waits, [:])
        XCTAssertEqual(locks().owed, [])
    }

    func testALineTheVersionBeforeDidNotHearIsAProposal() async throws {
        try await former(.deny, file: "agents.run_commands = \"allow\"\n")
        let policy = await settings().agentRunPolicy
        XCTAssertEqual(policy, .deny)
        XCTAssertEqual(lines, ["agents.run_commands = \"allow\""])
        let waits = try await offered()
        XCTAssertEqual(waits, [commands: .text("allow")])
    }

    // MARK: - What the file proposes

    func testALineMovesNothingAndIsAProposal() async throws {
        try await start()
        try edit("agents.run_commands = \"allow\"\nagents.watch = false\napp.theme = \"dark\"\n")
        await look()
        let now = await settings()
        XCTAssertEqual(now.agentRunPolicy, .ask)
        XCTAssertTrue(now.monitoringEnabled)
        XCTAssertEqual(now.theme, .dark)
        let waits = try await offered()
        XCTAssertEqual(waits, [commands: .text("allow"), "agents.watch": .flag(false)])
        let problems = try await desk().problems
        XCTAssertNil(problems, "a proposal is no mistake")
        let made = try await changes()
        XCTAssertEqual(made.map(\.key), ["app.theme"], "nothing under the lock changed")
        // The wrapper of the runs reads no lock out of the file either.
        XCTAssertEqual(SettingsReading.effective(data: fixture.root).changed, ["app.theme": .text("dark")])
        // The page's press is the last word, and it goes into the file.
        try await press(commands, .string("deny"))
        XCTAssertEqual(lines.first, "agents.run_commands = \"deny\"")
        let left = try await offered()
        XCTAssertEqual(left, ["agents.watch": .flag(false)])
    }

    func testALineTakenOutIsAProposalOfTheDefault() async throws {
        try await start()
        try await press(commands, .string("deny"))
        try edit("app.theme = \"dark\"\n")
        await look()
        var waits = try await offered()
        XCTAssertEqual(waits, [commands: .text("ask")])
        try await again()
        waits = try await offered()
        XCTAssertEqual(waits, [commands: .text("ask")], "a restart takes no lock off")
        try await erase()
        waits = try await offered()
        XCTAssertEqual(waits, [commands: .text("ask")])
        let policy = await settings().agentRunPolicy
        XCTAssertEqual(policy, .deny)
    }

    func testAWrongLineIsAMistakeAndNoProposal() async throws {
        try await start()
        try await press(commands, .string("deny"))
        try edit("agents.run_commands = \"always\"\n")
        await look()
        let waits = try await offered()
        XCTAssertEqual(waits, [:])
        let problems = try await desk().problems
        XCTAssertEqual(problems?.kind, "not_allowed")
        XCTAssertEqual(problems?.kept, "\"deny\"", "what stays in force, not the default")
        // A file that does not read says nothing at all.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        await look()
        await look()
        let none = try await offered()
        XCTAssertEqual(none, [:])
    }

    // MARK: - Watching is turned on on the page alone

    func testNoLineAndNoErasedLineProposesToWatch() async throws {
        try await start()
        try await press("agents.watch", .bool(false))
        try edit("agents.watch = true\n")
        await look()
        var waits = try await offered()
        XCTAssertEqual(waits, [:])
        let problems = try await desk().problems
        XCTAssertEqual(problems?.kind, "owner_only")
        XCTAssertEqual(problems?.key, "agents.watch")
        XCTAssertEqual(lines, ["agents.watch = true"])

        // Taken out, it is put back, and the journal says so.
        try edit("app.theme = \"dark\"\n")
        await look()
        XCTAssertEqual(lines, ["app.theme = \"dark\"", "agents.watch = false"])
        try await erase()
        XCTAssertEqual(lines, ["agents.watch = false"])
        waits = try await offered()
        XCTAssertEqual(waits, [:])
        let watched = await settings().monitoringEnabled
        XCTAssertFalse(watched)
        let refused = try await changes().filter { $0.key == "agents.watch" }.dropFirst()
        XCTAssertEqual(refused.count, 2)
        for one in refused {
            XCTAssertEqual([one.was, one.now, one.refused], [.flag(false), .flag(false), .flag(true)])
            XCTAssertEqual(one.by, .helper)
            XCTAssertEqual(one.askedBy, .file)
        }
    }

    // MARK: - The delay of the buttons

    func testTheDelayOfTheButtonsIsTheOwnersAndInItsBounds() async throws {
        try await start()
        let key = HelperSettings.armDelay
        try edit("consent.arm_delay = 400\n")
        await look()
        var delay = await settings().consentArmMilliseconds
        XCTAssertEqual(delay, 700, "a line only proposes")
        let waits = try await offered()
        XCTAssertEqual(waits, [key: .integer(400)])
        try await press(key, .number(1_200))
        XCTAssertEqual(lines, ["consent.arm_delay = 1200"])
        for wrong in [299.0, 5_001] {
            do {
                try await press(key, .number(wrong))
                XCTFail("\(wrong) is taken")
            } catch {}
        }

        // A window of the build before sends the settings whole and knows no
        // delay: the default there is not the owner's word.
        var sent = await settings()
        sent.consentArmMilliseconds = Settings.defaultConsentArmMilliseconds
        sent.theme = .dark
        _ = try await running.daemon.handle(.updateSettings(sent), context: .inProcess)
        try await again()
        let now = await settings()
        XCTAssertEqual(now.theme, .dark)
        XCTAssertEqual(now.consentArmMilliseconds, 1_200)

        await running.runtime.shutdown()
        delay = try JSONDecoder().decode(
            Settings.self, from: Data(#"{"sleepMode":"off","consentArmMs":40}"#.utf8)).consentArmMilliseconds
        XCTAssertEqual(delay, 700, "out of bounds is no word of the owner's")
    }

    // MARK: - The journal

    /// Every way a setting changes leaves one line that says who.
    func testEveryChangeIsInTheJournalOnce() async throws {
        try await start()
        try await press("app.theme", .string("dark"))
        try await press(commands, .string("deny"))
        var sent = await settings()
        sent.agentCapturePolicy = .allow
        sent.language = AppLanguage(rawValue: "ru")!
        _ = try await running.daemon.handle(.updateSettings(sent), context: .inProcess)
        try await running.daemon.changeSetting(commands, to: .text("allow"), by: .window, askedBy: .file)
        try await running.daemon.changeSetting("processes.rows", to: .integer(7), by: .helper)
        let text = try String(contentsOf: file, encoding: .utf8)
        try edit(text.replacingOccurrences(of: "processes.rows = 7", with: "processes.rows = 6"))
        await look()
        let made = try await changes()
        XCTAssertEqual(made.map(\.key).sorted(), [
            commands, commands, "agents.take_pictures", "app.language", "app.theme", "processes.rows", "processes.rows",
        ])
        XCTAssertEqual(made.filter { $0.by == .window }.count, 5)
        XCTAssertEqual(made.filter { $0.key == commands }.map(\.askedBy), [nil, .file])
        XCTAssertEqual(made.filter { $0.key == "processes.rows" }.map(\.by), [.helper, .file])
        // What was written is what is read by the next helper.
        XCTAssertEqual(SettingsJournal(data: fixture.root).changes, made)
    }
}

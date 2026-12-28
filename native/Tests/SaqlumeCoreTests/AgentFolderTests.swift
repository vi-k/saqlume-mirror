import Foundation
import XCTest
@testable import SaqlumeCore

/// Hooks in a folder of settings of its own, `CLAUDE_CONFIG_DIR` or
/// `CODEX_HOME` (task 590).
final class AgentFolderTests: XCTestCase {
    fileprivate var root: URL!
    fileprivate var home: URL { root.appendingPathComponent("home") }
    private var data: URL { root.appendingPathComponent("data") }

    override func setUpWithError() throws {
        let made = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-agent-folders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: try XCTUnwrap(AgentFolderRules.real(made.path)))
        for folder in [home.appendingPathComponent(".claude"), home.appendingPathComponent(".codex"), data] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func rules(temporary: [String] = []) -> AgentFolderRules {
        AgentFolderRules(home: home, data: data, temporary: temporary)
    }

    fileprivate func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url)
    }

    /// The bridge of a build.
    private func bridge(_ text: String) throws -> URL {
        let source = root.appendingPathComponent("saqlume-hook")
        try write(text, to: source)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path)
        return source
    }

    // MARK: - Which folders

    func testAFolderOfItsOwnIsTakenByItsRealPath() throws {
        let other = try folder("claude-2")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)

        XCTAssertEqual(rules().taken(other.path, of: .claude), other.path)
        XCTAssertEqual(rules().taken(link.path, of: .claude), other.path)
        XCTAssertEqual(rules().taken(other.path + "/", of: .codex), other.path)
    }

    func testTheUsualFolderAPassingOneAndTheHelpersOwnAreNotTaken() throws {
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: home.appendingPathComponent(".claude"))
        let probe = data.appendingPathComponent("probe")
        try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        let other = try folder("claude-2")

        XCTAssertNil(rules().taken(home.appendingPathComponent(".claude").path, of: .claude))
        XCTAssertNil(rules().taken(link.path, of: .claude), "a link to the usual one is the usual one")
        XCTAssertNil(rules().taken(probe.path, of: .claude))
        XCTAssertNil(rules().taken(root.appendingPathComponent("gone").path, of: .claude))
        XCTAssertNil(rules().taken("claude-2", of: .claude))
        XCTAssertNil(rules().taken(other.path, of: .agy))
        XCTAssertNil(rules(temporary: [root.path]).taken(other.path, of: .claude))
    }

    /// Its hooks file is the usual one under another name: what is written to
    /// the usual one is read there.
    func testAFolderWhoseHooksFileIsTheUsualOneIsNotTaken() throws {
        let usual = home.appendingPathComponent(".claude/settings.json")
        try write("{}", to: usual)
        let other = try folder("claude-2")
        try FileManager.default.createSymbolicLink(
            at: other.appendingPathComponent("settings.json"), withDestinationURL: usual)

        XCTAssertNil(rules().taken(other.path, of: .claude))
    }

    /// Codex's switch and its trust in a hook are in the folder's own
    /// `config.toml`: hooks behind a link are not at work there by that
    /// alone, and the file they are in is not that folder's to write.
    func testCodexHooksBehindALinkAreJudgedAndNeverWritten() throws {
        let usual = home.appendingPathComponent(".codex/hooks.json")
        let manager = StableHookManager(
            sourceURL: try bridge("one"), destinationURL: data.appendingPathComponent("saqlume-hook"),
            editor: HookConfigurationEditor(homeDirectory: home), prewarm: { _ in 0 })
        try manager.install(vendor: .codex)
        let written = try Data(contentsOf: usual)
        let other = try folder("codex-2")
        try FileManager.default.createSymbolicLink(
            at: other.appendingPathComponent("hooks.json"), withDestinationURL: usual)
        let taken = try XCTUnwrap(rules().taken(other.path, of: .codex))
        let folder = AgentFolder(vendor: .codex, path: taken)

        let found = manager.on(folder).state(vendor: .codex)
        XCTAssertEqual(found.state, .needsRepair)
        XCTAssertTrue(found.reasons.contains(.hooksNotTrusted), "\(found.reasons)")
        XCTAssertFalse(try manager.mend(folder, lagged: true))
        XCTAssertEqual(manager.removeAll(in: [folder]), [])
        XCTAssertEqual(folder.hooksLinkedTo, usual.path)
        XCTAssertEqual(try Data(contentsOf: usual), written)
    }

    // MARK: - What is kept

    func testTheFoldersAndTheOwnersWordOutliveTheHelper() throws {
        let url = data.appendingPathComponent("agent-folders.json")
        let other = try folder("claude-2")
        let book = AgentFolderBook(url: url, rules: rules())
        book.note(other.path, of: .claude)
        book.note(other.path, of: .claude)
        book.settle(try XCTUnwrap(book.folders.first), told: true)
        book.settle(try XCTUnwrap(book.folders.first), declined: true)

        let again = AgentFolderBook(url: url, rules: rules())
        XCTAssertEqual(
            again.folders, [AgentFolder(vendor: .claude, path: other.path, told: true, declined: true)])
    }

    func testAFolderGoneFromTheDiskIsNotShownAndKeepsTheOwnersWord() throws {
        let other = try folder("claude-2")
        let book = AgentFolderBook(url: data.appendingPathComponent("agent-folders.json"), rules: rules())
        book.note(other.path, of: .claude)
        book.settle(try XCTUnwrap(book.folders.first), told: true)
        try FileManager.default.removeItem(at: other)

        XCTAssertEqual(book.present, [])
        XCTAssertThrowsError(try book.folder(other.path, of: .claude))
        _ = try folder("claude-2")
        XCTAssertEqual(book.present.map(\.told), [true])
    }

    func testNoMoreThanTheLimitAreKeptAndOneGoneGivesItsPlace() throws {
        let book = AgentFolderBook(url: data.appendingPathComponent("agent-folders.json"), rules: rules())
        for index in 0..<AgentFolderBook.kept { book.note(try folder("c\(index)").path, of: .claude) }
        try FileManager.default.removeItem(at: root.appendingPathComponent("c5"))
        book.note(try folder("one-more").path, of: .claude)

        XCTAssertEqual(book.folders.count, AgentFolderBook.kept)
        XCTAssertFalse(book.folders.contains { $0.path.hasSuffix("/c5") })
        XCTAssertTrue(book.folders.contains { $0.path.hasSuffix("/c0") })
    }

    // MARK: - The helper

    private static let claudePID: Int32 = 5_252
    private static let codexPID: Int32 = 5_353

    private static func process(_ vendor: AgentVendor, pid: Int32) -> ProcessSnapshot {
        let started = Date().timeIntervalSince1970 - 600
        return ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: UInt64(started) * 1_000_000, uid: getuid()),
            parentPID: 1,
            resolvedExecutablePath: vendor == .claude
                ? "/private/home/.local/share/claude/versions/2.1.335" : "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
            cwd: "/private/work",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: vendor.rawValue
        )
    }

    private func fixture(_ folders: [Int32: URL]) throws -> DaemonFixture {
        let events = FixtureEventLog()
        let fixture = try DaemonFixture(
            events: events,
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [folders.keys.sorted().map { pid in
                Self.process(pid == Self.claudePID ? .claude : .codex, pid: pid)
            }],
            embeddedHookSource: "version-one",
            hookPrewarm: FixturePrewarm(events: events).call
        )
        fixture.argumentReader = FolderArguments(folders: folders.mapValues(\.path))
        return fixture
    }

    private func folders(_ daemon: LiveHelperDaemon) async throws -> [HookState] {
        let answer = try await daemon.handle(.describeHooks)
        return try ProtocolCodec.decodeDomain(HookStates.self, from: answer.payload).folders
    }

    func testASessionsFolderIsFoundAndAPressPutsTheHooksThere() async throws {
        let claude = try folder("claude-2"), codex = try folder("codex-2")
        try write(#"{"model": "opus", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "mine"}]}]}}"#,
                  to: claude.appendingPathComponent("settings.json"))
        let fixture = try fixture([Self.claudePID: claude, Self.codexPID: codex])
        defer { fixture.remove() }
        let running = try await fixture.start()
        let before = try await folders(running.daemon)
        XCTAssertEqual(before, [])

        await running.daemon.runSamplingCycle()
        let found = try await folders(running.daemon)
        XCTAssertEqual(Set(found.compactMap(\.folder)), [claude.path, codex.path])
        XCTAssertEqual(found.map(\.state), [.absent, .absent])
        XCTAssertEqual(found.map(\.told), [false, false])
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: codex.appendingPathComponent("hooks.json").path),
            "nothing is written without a press")

        _ = try await running.daemon.handle(.installHook(.claude, folder: claude.path), context: .inProcess)
        _ = try await running.daemon.handle(.installHook(.codex, folder: codex.path), context: .inProcess)
        let after = try await folders(running.daemon)
        XCTAssertEqual(after.map(\.state), [.ready, .needsRepair])
        XCTAssertEqual(after.map(\.reasons), [[], [.hooksNotTrusted]], "Codex asks for a word in /hooks")
        let settings = try String(contentsOf: claude.appendingPathComponent("settings.json"), encoding: .utf8)
        XCTAssertTrue(settings.contains("\"mine\""), settings)
        XCTAssertTrue(settings.contains("opus"), settings)
        XCTAssertEqual(fixture.hookEditor.installed(), [], "the usual files are not touched")

        _ = try await running.daemon.handle(.removeHook(.claude, folder: claude.path), context: .inProcess)
        let removed = try await folders(running.daemon).first { $0.folder == claude.path }
        XCTAssertEqual(removed?.state, .absent)
        XCTAssertEqual(removed?.declined, true)
        await running.runtime.shutdown()
    }

    /// A script runs agents in folders of its own making: none is offered.
    func testAProgramsRunNamesNoFolder() async throws {
        let claude = try folder("claude-2")
        let fixture = try fixture([Self.claudePID: claude])
        defer { fixture.remove() }
        fixture.argumentReader = FolderArguments(
            folders: [Self.claudePID: claude.path], programs: [Self.claudePID])
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let rows = await running.daemon.shared.snapshot()?.agents.count
        XCTAssertEqual(rows, 1)
        let found = try await folders(running.daemon)
        XCTAssertEqual(found, [])
        await running.runtime.shutdown()
    }

    /// The socket is open to every session: hooks run commands, and only the
    /// owner's press puts them anywhere, only in a folder the helper named.
    func testOnlyTheWindowMayAskAndOnlyOfAFolderTheHelperKnows() async throws {
        let claude = try folder("claude-2"), stranger = try folder("stranger")
        let fixture = try fixture([Self.claudePID: claude])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        for request: HelperRouteRequest in [
            .installHook(.claude, folder: claude.path), .removeHook(.claude, folder: claude.path),
            .settleHookFolder(.claude, folder: claude.path, .declined),
        ] {
            do {
                _ = try await running.daemon.handle(request, context: .unknown)
                XCTFail("a session is not the owner")
            } catch {
                XCTAssertEqual(error as? LiveHelperDaemonError, .ownerOnlySetting)
            }
        }
        for (vendor, path) in [(AgentVendor.claude, stranger.path), (.codex, claude.path)] {
            do {
                _ = try await running.daemon.handle(.installHook(vendor, folder: path), context: .inProcess)
                XCTFail("not one of the folders found")
            } catch {
                XCTAssertEqual(error as? LiveHelperDaemonError, .unknownHookFolder)
            }
        }
        let kept = try await folders(running.daemon)
        XCTAssertEqual(kept.map(\.declined), [false])
        await running.runtime.shutdown()
    }

    /// Codex's `hooks` switch in a folder without hooks of ours is the
    /// user's: taking saqlume out leaves it on.
    func testRemovingSaqlumeTakesItsHooksOutOfTheFoldersAndNothingElse() async throws {
        let claude = try folder("claude-2"), codex = try folder("codex-2")
        let config = "[features]\nhooks = true\n"
        try write(config, to: codex.appendingPathComponent("config.toml"))
        try write(#"{"hooks": {}}"#, to: codex.appendingPathComponent("hooks.json"))
        let fixture = try fixture([Self.claudePID: claude, Self.codexPID: codex])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.installHook(.claude, folder: claude.path), context: .inProcess)

        _ = try await running.daemon.handle(.removeIntegrations, context: .inProcess)

        let left = try await folders(running.daemon)
        XCTAssertEqual(left.map(\.state), [.absent, .absent])
        XCTAssertEqual(
            try String(contentsOf: codex.appendingPathComponent("config.toml"), encoding: .utf8), config)
        await running.runtime.shutdown()
    }

    /// One file nobody can read is not to keep saqlume on the machine, nor
    /// its hooks in the folders after it (review of task 590).
    func testAFolderThatCannotBeReadIsNamedAndDoesNotStopTheRemoval() async throws {
        let claude = try folder("claude-2"), codex = try folder("codex-2")
        let fixture = try fixture([Self.claudePID: claude, Self.codexPID: codex])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.installHook(.claude, folder: claude.path), context: .inProcess)
        _ = try await running.daemon.handle(.installHook(.codex, folder: codex.path), context: .inProcess)
        for (broken, file, other) in [(claude, "settings.json", codex), (codex, "hooks.json", claude)] {
            _ = try await running.daemon.handle(.installHook(
                other == claude ? .claude : .codex, folder: other.path), context: .inProcess)
            let url = broken.appendingPathComponent(file)
            let whole = try String(contentsOf: url, encoding: .utf8)
            try write("{ not json", to: url)

            let answer = try await running.daemon.handle(.removeIntegrations, context: .inProcess)

            XCTAssertEqual(answer.payload["hooks_left"], .array([.string(broken.path)]))
            let states = try await folders(running.daemon)
            XCTAssertEqual(states.first { $0.folder == other.path }?.state, .absent, file)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ not json")
            try write(whole, to: url)
        }
        await running.runtime.shutdown()
    }

    /// A file of another folder is not written, so the window is told where
    /// the link leads and offers no press the helper would refuse.
    func testTheWindowIsToldWhereALinkedHooksFileLeads() async throws {
        let codex = try folder("codex-2")
        let usual = home.appendingPathComponent(".codex/hooks.json")
        try write(#"{"hooks": {}}"#, to: usual)
        try FileManager.default.createSymbolicLink(
            at: codex.appendingPathComponent("hooks.json"), withDestinationURL: usual)
        let fixture = try fixture([Self.codexPID: codex])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let answer = try await running.daemon.handle(.describeHooks)
        guard case let .array(found)? = answer.payload["folders"], case let .object(first)? = found.first else {
            return XCTFail("no folder")
        }
        XCTAssertEqual(first["linked_to"], .string(usual.path))
        XCTAssertEqual(first["state"], .string("absent"))
        await running.runtime.shutdown()
    }

    /// A build with another bridge mends the hooks in the folders as it does
    /// the usual ones, and writes none where there are none.
    func testANewBuildMendsTheHooksInTheFoldersWhereTheyStand() throws {
        let claude = AgentFolder(vendor: .claude, path: try folder("claude-2").path)
        let codex = AgentFolder(vendor: .codex, path: try folder("codex-2").path)
        let source = try bridge("one")
        let manager = StableHookManager(
            sourceURL: source, destinationURL: data.appendingPathComponent("saqlume-hook"),
            editor: HookConfigurationEditor(homeDirectory: home), prewarm: { _ in 0 })
        try manager.on(claude).install(vendor: .claude)
        XCTAssertFalse(manager.bridgeLags)

        _ = try bridge("two")
        XCTAssertTrue(manager.bridgeLags)
        XCTAssertTrue(try manager.mend(claude, lagged: true))
        XCTAssertFalse(try manager.mend(codex, lagged: true))
        XCTAssertFalse(manager.bridgeLags)
        XCTAssertEqual(manager.on(claude).state(vendor: .claude).state, .ready)
        XCTAssertFalse(FileManager.default.fileExists(atPath: codex.path + "/hooks.json"))
    }

    // MARK: - Which session a process runs

    /// Two accounts in one project: each session's own file is in its own
    /// folder, and without it neither row can take an event.
    func testASessionsFileIsReadInItsFolder() throws {
        let other = try folder("claude-2")
        func session(_ identity: ProcessIdentity, _ id: String, in folder: URL) throws {
            let sessions = folder.appendingPathComponent("sessions")
            try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
            try write(
                #"{"pid": \#(identity.pid), "sessionId": "\#(id)", "startedAt": \#(identity.startTime / 1_000)}"#,
                to: sessions.appendingPathComponent("\(identity.pid).json"))
        }
        let start = UInt64(Date().timeIntervalSince1970) * 1_000_000
        let first = ProcessIdentity(pid: 101, startTime: start, uid: 501)
        let second = ProcessIdentity(pid: 102, startTime: start, uid: 501)
        let usual = home.appendingPathComponent(".claude")
        try session(first, "11111111-1111-4111-8111-111111111111", in: usual)
        try session(second, "22222222-2222-4222-8222-222222222222", in: other)
        let reader = SettingsFolderReaders(
            usual: DarwinAgentSessionMetadataReader(
                directories: [.claude: usual.appendingPathComponent("sessions")]),
            arguments: FolderArguments(folders: [102: other.path]))

        XCTAssertEqual(
            reader.metadata(for: first, vendor: .claude)?.sessionIDs, ["11111111-1111-4111-8111-111111111111"])
        XCTAssertEqual(
            reader.metadata(for: second, vendor: .claude)?.sessionIDs, ["22222222-2222-4222-8222-222222222222"])
    }

    /// Codex keeps a server of its own a folder; one that cannot be asked
    /// leaves the others' windows with what they had.
    func testEachServerOfCodexIsAskedInItsFolder() throws {
        let other = try folder("codex-2")
        let made = Date(timeIntervalSince1970: 1_800_000_000)
        let usual = ScriptedThreads([LoadedAgentThread(id: "usual", cwd: "/a", loadedAt: made, name: nil)])
        let own = ScriptedThreads([LoadedAgentThread(id: "own", cwd: "/b", loadedAt: made, name: nil)])
        let reader = SettingsFolderReaders(
            usual: usual, arguments: FolderArguments(folders: [202: other.path]), make: { _, _ in own })
        let servers = [201, 202].map { ProcessIdentity(pid: $0, startTime: 1, uid: 501) }

        XCTAssertEqual(reader.threads(loadedBy: servers, vendor: .codex)?.map(\.id), ["usual", "own"])
        XCTAssertEqual(
            reader.threads(loadedBy: servers, vendor: .codex)?.map(\.folder), [nil, other.path],
            "which account's each is, for the windows of one project")
        XCTAssertEqual(servers.map { reader.settingsFolder(of: $0, vendor: .codex) }, [nil, other.path])
        usual.asked.removeLast()
        own.asked.removeLast()
        XCTAssertEqual(usual.asked, [[201]])
        XCTAssertEqual(own.asked, [[202]])
        own.answer = nil
        XCTAssertEqual(reader.threads(loadedBy: servers, vendor: .codex)?.map(\.id), ["usual", "own"])
        usual.answer = nil
        XCTAssertNil(reader.threads(loadedBy: servers, vendor: .codex))
    }
}

extension AgentFolderTests {
    /// One folder by two names, and the usual one by its name: a window and
    /// the server another window started are in one place.
    func testAFolderIsKnownByItsRealPathAndTheUsualOneIsNone() throws {
        let other = try folder("codex-2")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        let reader = SettingsFolderReaders(
            usual: ScriptedThreads([]),
            arguments: FolderArguments(folders: [
                1: link.path, 2: other.path + "/", 3: home.appendingPathComponent(".codex").path,
            ]),
            home: home, make: { _, _ in nil })

        XCTAssertEqual(
            [1, 2, 3, 4].map {
                reader.settingsFolder(of: ProcessIdentity(pid: $0, startTime: 1, uid: 501), vendor: .codex)
            }, [other.path, other.path, nil, nil])
    }
}

/// The folder of settings each process was started with.
struct FolderArguments: EphemeralArgumentReading {
    let folders: [Int32: String]
    /// The runs that print one answer and exit: a program's, not the owner's.
    var programs: Set<Int32> = []

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        EphemeralArguments(
            namesClaudePrint: programs.contains(identity.pid),
            login: ClaudeLogin(configDirectory: folders[identity.pid]), codexHome: folders[identity.pid])
    }
}

private final class ScriptedThreads: AgentSessionMetadataReading, @unchecked Sendable {
    var answer: [LoadedAgentThread]?
    var asked: [[Int32]] = []

    init(_ answer: [LoadedAgentThread]) { self.answer = answer }

    func metadata(for _: ProcessIdentity, vendor _: AgentVendor) -> AgentSessionMetadata? { nil }

    func threads(loadedBy servers: [ProcessIdentity], vendor _: AgentVendor) -> [LoadedAgentThread]? {
        asked.append(servers.map(\.pid))
        return answer
    }
}

import Foundation
import XCTest

@testable import SaqlumeCore

/// The colours of the sections of the Agents block in the settings file (task
/// 565): a folder is told by its path, and the panel goes on by the hash.
final class SectionColoursTests: XCTestCase {
    private static let app = SectionColours.fold("~/work/app")
    private static let lost = "agents_folder:0123456789abcdef"

    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
    }

    private func start(_ colours: [(String, String)] = []) async throws {
        let settings = Settings(
            sleepMode: .agentsOnly, monitoringEnabled: true, pinnedFolders: ["~/work/app"],
            agentSections: [AgentSectionChoice(id: "s1", folder: "~/work/app", name: "срочное")],
            sectionColours: colours.map { SectionColourEntry(name: $0.0, colour: $0.1) })
        fixture = try DaemonFixture(settings: settings)
        running = try await fixture.start()
    }

    private func restart() async throws {
        await running.runtime.shutdown()
        running = try await fixture.start()
    }

    private func kept() async throws -> [String] {
        let value = try await running.daemon.requireFoundation().settings.values.value(of: SectionColours.key)
        guard case let .list(words)? = value else { return ["not a list"] }
        return words
    }

    /// What the panel is told.
    private func told() async -> [String: String] {
        let entries = await running.daemon.shared.settings().sectionColours
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0.colour) })
    }

    private func paint(_ name: String, _ colour: String?, path: String? = nil) async throws {
        _ = try await running.daemon.handle(.setSectionColour(name: name, colour: colour, path: path), context: .inProcess)
    }

    /// One fixture with `fnv1a64` of the window: a folder painted there and
    /// here is one section.
    func testTheHashIsTheWindows() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/fnv1a64.json")
        let fixture = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(fixture.count, 5)
        for (text, hash) in fixture { XCTAssertEqual(SectionColours.fnv1a64(text), hash, text) }
    }

    func testOneSectionIsPaintedOnceWhateverItIsCalled() throws {
        let kind = SectionColours.spec.kind(.current)
        let colours = try XCTUnwrap(kind.colours)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for words in [
            ["red ~/work/app", "blue \(Self.app)"], ["red ~/work/app", "blue \(home)/work/app"], ["red work/app"],
            ["red agents_folder:85"], ["red agents_section:"], ["session ~/work/app"], ["red "],
        ] { XCTAssertNil(kind.taking(.list(words)), "\(words)") }
        // Grey is a colour of its own: one inside a painted folder would wear
        // the folder's without it.
        XCTAssertEqual(
            colours.merged(["grey ~/work/app"], over: ["blue \(Self.app)", "red ~/x"]), ["grey ~/work/app", "red ~/x"])
        XCTAssertEqual(colours.merged(["parent ~/work/app"], over: ["blue \(Self.app)"]), [])
        XCTAssertEqual(colours.only(["~/work/app", "~/x"], of: ["blue \(Self.app)"]), ["blue ~/work/app", "parent ~/x"])
    }

    func testTheColoursOfBeforeComeByTheirHashAndGetTheirPaths() async throws {
        try await start([
            (Self.app, "mutedRed"), (Self.lost, "green"), ("agents_terminals", "grey"), ("agents_section:s1", "rose"),
        ])
        let before = await told()
        XCTAssertEqual(before, [Self.app: "mutedRed", Self.lost: "green", "agents_terminals": "grey"])

        await running.daemon.runSamplingCycle()
        await running.daemon.noticeSettings()
        var words = try await kept()
        XCTAssertEqual(words, ["green \(Self.lost)", "grey agents_terminals", "muted_red ~/work/app"])
        let after = await told()
        XCTAssertEqual(after, before, "one unknown goes on by its hash")

        // Once ever: what the owner took off since does not come back.
        _ = try await running.daemon.changeSetting(SectionColours.key, to: nil, by: .window)
        try await restart()
        words = try await kept()
        XCTAssertEqual(words, [])
        let none = await told()
        XCTAssertEqual(none, [:])
    }

    func testColoursThatCannotBeWrittenStayAndAreMovedLater() async throws {
        fixture = try DaemonFixture(settings: Settings(
            sleepMode: .agentsOnly, sectionColours: [SectionColourEntry(name: Self.lost, colour: "green")]))
        let file = fixture.root.appendingPathComponent(SettingsFile.name)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        running = try await fixture.start()
        var shown = await told()
        XCTAssertEqual(shown, [Self.lost: "green"])
        try FileManager.default.removeItem(at: file)
        await running.daemon.noticeSettings()
        let words = try await kept()
        XCTAssertEqual(words, ["green \(Self.lost)"])
        shown = await told()
        XCTAssertEqual(shown, [Self.lost: "green"])
    }

    func testAPressIsKeptByThePath() async throws {
        try await start()
        try await paint(Self.app, "mutedRed", path: "~/work/app")
        try await paint("agents_section:s1", "blue")
        // A window of before says no path.
        try await paint(Self.lost, "green")
        var words = try await kept()
        XCTAssertEqual(words, ["green \(Self.lost)", "blue agents_section:s1", "muted_red ~/work/app"])
        var shown = await told()
        XCTAssertEqual(shown, [Self.app: "mutedRed", "agents_section:s1": "blue", Self.lost: "green"])
        do {
            try await paint(Self.app, "red", path: "~/work/other")
            XCTFail("another folder's")
        } catch {}
        try await paint(Self.app, nil, path: "~/work/app")
        _ = try await running.daemon.handle(.deleteAgentSection(id: "s1"))
        words = try await kept()
        XCTAssertEqual(words, ["green \(Self.lost)"])
        shown = await told()
        XCTAssertEqual(shown, [Self.lost: "green"])
    }

    func testOnlyAFolderWithAHeadingIsASection() {
        func headed(_ rows: [String], held: Set<String> = [], unsure: [String] = [], of folders: [String]) -> [String] {
            let headings = SectionHeadings(held: held, rows: rows + unsure, sure: rows)
            return folders.filter(headings.mayHead)
        }
        let folders = ["~", "~/work", "~/work/a", "~/work/b", "~/work/a/x"]
        // One session in each: both stand in the folder they share.
        XCTAssertEqual(headed(["~/work/a", "~/work/b"], of: folders), ["~/work"])
        XCTAssertEqual(headed(["~/work/a", "~/work/a", "~/work/b"], of: folders), ["~/work", "~/work/a"])
        XCTAssertEqual(headed(["~/work/a", "~/work/a"], of: folders), ["~/work/a"])
        XCTAssertEqual(headed(["~/work/a"], of: folders), ["~/work/a"])
        XCTAssertEqual(headed(["~/work/a", "~/work/a/x"], of: folders), ["~/work/a"])
        XCTAssertEqual(headed(["~/work/a", "~/work/b"], held: ["~/work/b"], of: folders), ["~/work", "~/work/b"])
        XCTAssertEqual(headed(["~/work/a", "/opt/b"], of: folders + ["/opt", "/opt/b"]), ["~/work/a", "/opt/b"])
        XCTAssertEqual(headed([], of: folders), [])
        // The window may draw no row for the other one.
        XCTAssertEqual(headed(["~/work/a"], unsure: ["~/work/b"], of: folders), ["~/work", "~/work/a"])
    }

    func testASectionIsFoundByWhatTheOwnerCallsIt() async throws {
        try await start()
        let daemon = running.daemon
        for (said, name) in [
            ("app", "~/work/app"), ("~/work/app/", "~/work/app"), ("~/work/app#срочное", "agents_section:s1"),
            ("app#срочное", "agents_section:s1"), ("agents_terminals", "agents_terminals"), (Self.app, "~/work/app"),
        ] {
            let found = await daemon.sectionNamed(said)
            XCTAssertEqual(found, name, said)
        }
        // `~/work` holds one folder, and the block has no heading for it.
        for said in ["ap", "work", "~/work", "~/play", "app#x", Self.lost, "agents_section:s9"] {
            let found = await daemon.sectionNamed(said)
            XCTAssertNil(found, said)
        }
        // One painted already may be told of, to take its colour off.
        let standing = await daemon.sectionNamed("~/work", standing: ["~/work"])
        XCTAssertEqual(standing, "~/work")
        let known = await daemon.knownSections
        XCTAssertEqual(known, ["agents_terminals", "agents_by_program", "~/work/app", "~/work/app#срочное"])
        let said = await daemon.saidByName(.list(["blue agents_section:s1", "red ~/x"]), of: SectionColours.spec)
        XCTAssertEqual(said, .list(["blue ~/work/app#срочное", "red ~/x"]))
    }
}

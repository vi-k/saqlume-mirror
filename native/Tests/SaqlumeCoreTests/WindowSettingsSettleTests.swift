import Foundation
import XCTest

@testable import SaqlumeCore

/// The window's own settings and the settings file meet (task 561): what the
/// window kept is moved once, what was pressed with no helper is not lost, and
/// an old press takes back nothing newer.
final class WindowSettingsSettleTests: XCTestCase {
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func setUp() async throws {
        fixture = try DaemonFixture(settings: Settings(sleepMode: .agentsOnly, monitoringEnabled: true))
        running = try await fixture.start()
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture.remove()
    }

    private var file: URL { fixture.root.appendingPathComponent(SettingsFile.name) }
    private var mark: URL { fixture.root.appendingPathComponent("window-settings-moved") }
    /// The colours of the sections are marked at the start.
    private func movedOfWindow() -> [String] {
        ((try? String(contentsOf: mark, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            .filter { $0 != SectionColours.key }
    }
    private var now: Date { fixture.clock.now() }

    private func restart(_ between: () throws -> Void = {}) async throws {
        await running.runtime.shutdown()
        try between()
        running = try await fixture.start()
    }

    private func edit(_ text: String, at moment: Date) throws {
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: moment], ofItemAtPath: file.path)
    }

    @discardableResult
    private func settle(
        _ values: [String: JSONValue]? = [:], owed: [WindowSettingsReport.Press] = [],
        as context: RequestContext = .inProcess
    ) async throws -> [String: JSONValue] {
        let answer = try await running.daemon.handle(
            .settleWindowSettings(WindowSettingsReport(values: values, owed: owed)), context: context)
        guard case let .object(values)? = answer.payload["values"] else { return [:] }
        return values
    }

    private func press(_ key: String, _ value: JSONValue, ago: TimeInterval = 0) -> WindowSettingsReport.Press {
        .init(key: key, value: value, at: now.addingTimeInterval(-ago))
    }

    private func changes() async throws -> [SettingChange] {
        try await running.daemon.requireFoundation().settings.journal.changes
    }

    private func onDisk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    // MARK: - The move

    func testWhatTheWindowKeptIsMovedOnceAndDefaultsAreNot() async throws {
        let kept: [String: JSONValue] = [
            "code.editor": .string(""), "signs.style": .string("cups"), "conversation.send_delay": .number(3), "console.weight": .number(300),
            "status_bar.right": .array([.string("-heat")]), "of_a_later_window": .bool(true), "signs.move": .number(7),
        ]
        let answer = try await settle(kept)
        XCTAssertEqual(answer.count, SettingCatalog.ofWindow.count)
        XCTAssertEqual(answer["signs.style"], .string("cups"))
        XCTAssertEqual(answer["signs.move"], .bool(true))
        guard case let .array(right)? = answer["status_bar.right"] else { return XCTFail("\(answer)") }
        XCTAssertEqual(right.last, .string("-heat"))
        XCTAssertEqual(right.count, 11)
        var made = try await changes()
        XCTAssertEqual(Set(made.map(\.key)), ["signs.style", "console.weight", "status_bar.right"])
        XCTAssertTrue(made.allSatisfy { $0.by == .moved })
        XCTAssertFalse(onDisk().contains("send_delay"))

        // Never again, whatever a window says: not after a helper of before
        // wrote its own state, and not after a restart.
        try await restart()
        let later = try await settle(["signs.style": .string("robots"), "code.editor": .string("zed")])
        XCTAssertEqual(later["signs.style"], .string("cups"))
        XCTAssertEqual(later["code.editor"], .string(""))
        made = try await changes()
        XCTAssertEqual(made.count, 3)
    }

    func testALineThatStandsAlreadyIsStrongerThanTheMove() async throws {
        try edit("signs.style = \"cups\"\n", at: now.addingTimeInterval(-60))
        let answer = try await settle(["signs.style": .string("robots"), "console.weight": .number(300)])
        XCTAssertEqual(answer["signs.style"], .string("cups"))
        XCTAssertEqual(answer["console.weight"], .number(300))
    }

    /// The colours came into the catalogue after the move of the others (task
    /// 565): the empty mark of the build before says those alone were moved.
    func testWhatALaterBuildBringsIsMovedAfterTheMoveOfTheOthers() async throws {
        try Data().write(to: mark)
        let painted: JSONValue = .array([.string("machine charts"), .string("blue git")])
        let queue: JSONValue = .array([.string("red ~/work/app#main")])
        var answer = try await settle(["signs.style": .string("cups"), "panel.block_colours": painted])
        XCTAssertEqual(answer["signs.style"], .string("robots"))
        XCTAssertEqual(answer["panel.block_colours"], painted)
        let made = try await changes()
        XCTAssertEqual(made.map(\.key), ["panel.block_colours"])

        // Not said, not marked: a window of a build between the two.
        answer = try await settle([
            "panel.block_colours": .array([]), "queues.colours": queue, "signs.style": .string("cups"),
        ])
        XCTAssertEqual(answer["panel.block_colours"], painted)
        XCTAssertEqual(answer["queues.colours"], queue)
        XCTAssertEqual(answer["signs.style"], .string("robots"))
        try await restart()
        answer = try await settle(["queues.colours": .array([])])
        XCTAssertEqual(answer["queues.colours"], queue)
    }

    /// Cut short before its mark: made anew to the same end.
    func testAMoveCutShortIsMadeAnew() async throws {
        let kept: [String: JSONValue] = ["signs.style": .string("cups")]
        try await settle(kept)
        try FileManager.default.removeItem(at: mark)
        let before = onDisk()
        let answer = try await settle(kept)
        XCTAssertEqual(answer["signs.style"], .string("cups"))
        XCTAssertEqual(onDisk(), before)
        let made = try await changes()
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(movedOfWindow(), ["signs.style"])
    }

    /// A window that could not read its memory has nothing to move, and the
    /// next one still has.
    func testAWindowThatReadNothingMovesNothing() async throws {
        let answer = try await settle(nil, owed: [press("signs.move", .bool(false))])
        XCTAssertEqual(answer["signs.move"], .bool(false))
        XCTAssertEqual(movedOfWindow(), [])
        let later = try await settle(["signs.style": .string("cups")])
        XCTAssertEqual(later["signs.style"], .string("cups"))
    }

    func testAFileThatCannotBeWrittenLeavesTheMoveForLater() async throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        for owed in [[], [press("signs.move", .bool(false))]] {
            do {
                try await settle(["signs.style": .string("cups")], owed: owed)
                XCTFail("answered")
            } catch let refusal as any HelperRouteFailure {
                XCTAssertEqual(refusal.routeFailureCode, "setting_not_written")
            }
        }
        XCTAssertEqual(movedOfWindow(), [])
        try FileManager.default.removeItem(at: file)
        let answer = try await settle(["signs.style": .string("cups")], owed: [press("signs.move", .bool(false))])
        XCTAssertEqual(answer["signs.style"], .string("cups"))
        XCTAssertEqual(answer["signs.move"], .bool(false))
    }

    // MARK: - Presses that waited

    func testPressesMadeWithNoHelperAreWrittenAsTheOwners() async throws {
        let pressed = press("signs.style", .string("cups"), ago: 300)
        let answer = try await settle(
            ["signs.style": .string("cups"), "conversation.send_delay": .number(0)],
            owed: [pressed, press("conversation.send_delay", .number(0), ago: 200), press("gone", .bool(true))])
        XCTAssertEqual(answer["signs.style"], .string("cups"))
        XCTAssertEqual(answer["conversation.send_delay"], .number(0))
        let made = try await changes()
        XCTAssertEqual(made.map(\.by), [.window, .window])
        XCTAssertEqual(
            made.first?.at.timeIntervalSince1970, pressed.at.timeIntervalSince1970.rounded(.down), "when it was pressed")
    }

    func testAPressOlderThanSomebodysChangeIsLate() async throws {
        let pressed = press("signs.style", .string("cups"), ago: 300)
        try edit("signs.style = \"cups\"\n", at: now.addingTimeInterval(-600))
        try await settle()
        try edit("", at: now.addingTimeInterval(-60))
        let answer = try await settle(owed: [pressed])
        XCTAssertEqual(answer["signs.style"], .string("robots"))
        let newer = try await settle(owed: [press("signs.style", .string("cups"))])
        XCTAssertEqual(newer["signs.style"], .string("cups"))
    }

    /// The owner edits the file, then presses, all with no helper: the press
    /// is the later one, and the helper that starts then must see it so.
    func testAnEditFoundAtTheStartIsAsOldAsTheFile() async throws {
        let edited = now.addingTimeInterval(-600)
        try await restart { try edit("console.weight = 300\n", at: edited) }
        let answer = try await settle(owed: [press("console.weight", .number(500), ago: 300)])
        XCTAssertEqual(answer["console.weight"], .number(500))
        let made = try await changes()
        XCTAssertEqual(made.map(\.by), [.file, .window])
        XCTAssertEqual(made.first?.at.timeIntervalSince1970, edited.timeIntervalSince1970.rounded(.down))
    }

    /// When a file of a time to come, or one older than the change before it,
    /// was put there nobody knows: no earlier than this start.
    func testATimeTheFileCannotHaveIsNotBelieved() async throws {
        try await settle(owed: [press("console.weight", .number(500))])
        for (weight, moment) in [(300, now.addingTimeInterval(-3_600)), (200, now.addingTimeInterval(86_400))] {
            fixture.clock.advance(by: 60)
            let started = now
            try await restart { try edit("console.weight = \(weight)\n", at: moment) }
            let last = try await changes().last
            XCTAssertEqual(last?.now, .integer(weight))
            XCTAssertGreaterThanOrEqual(
                last?.at.timeIntervalSince1970 ?? 0, started.timeIntervalSince1970.rounded(.down), "\(weight)")
        }
    }

    // MARK: - The snapshot

    func testAChangeByAnyoneReachesTheWindowAtOnce() async throws {
        await running.daemon.runSamplingCycle()
        var shown = await running.daemon.shared.snapshot()?.windowSettings
        XCTAssertEqual(shown?.count, SettingCatalog.ofWindow.count)
        XCTAssertEqual(shown?["signs.move"], .bool(true))
        try await running.daemon.changeSetting("signs.move", to: .flag(false), by: .window)
        await running.daemon.followingUp?.value
        shown = await running.daemon.shared.snapshot()?.windowSettings
        XCTAssertEqual(shown?["signs.move"], .bool(false))
        let outward = await running.daemon.shared.snapshot()?.outward()
        XCTAssertEqual(outward?.windowSettings, shown)
    }

    func testOnlyTheWindowSettles() async throws {
        do {
            try await settle(as: .unknown)
            XCTFail("answered")
        } catch { XCTAssertEqual(movedOfWindow(), []) }
    }
}

import Foundation
import XCTest

@testable import SaqlumeCore

/// Looking for a new release (task 520): the question, the schedule, the
/// button and what the window is shown.
final class LiveHelperDaemonUpdatesTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)
    private static let window: Int32 = 7_171
    private static let agent: Int32 = 4_142
    private static let feed = URL(string: "https://api.github.com/repos/vi-k/saqlume-mirror/releases/latest")!

    private var fixture: DaemonFixture!
    private var running: RunningDaemon!
    private var github: ScriptedReleases!

    override func setUp() async throws {
        github = ScriptedReleases()
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.start), settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[
                Self.process(Self.window, DaemonFixture.windowPath), Self.process(Self.agent, "/usr/bin/python3"),
            ]], signalsRetireProcesses: false)
        ship("0.6.0")
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
    }

    override func tearDown() async throws {
        await github?.release()
        await running?.runtime.shutdown()
        fixture?.remove()
    }

    // MARK: - The question

    func testNothingIsAskedOfGitHubBeforeThePersonAnswers() async throws {
        for _ in 0..<3 {
            await running.daemon.checkForUpdatesWhenDue()
            fixture.clock.advance(by: 2 * 86_400)
        }
        let asked = await github.asked
        XCTAssertEqual(asked, [])
        let shown = try await shown()
        XCTAssertTrue(shown.ask)
        XCTAssertEqual(shown.currentVersion, "0.6.0")
        XCTAssertNil(shown.newer)
    }

    func testNoIsRememberedThoughItChangesNoSetting() async throws {
        try await answer(false)
        let after = try await shown().ask
        XCTAssertFalse(after)
        let author = await running.daemon.foundation?.settings.journal.lastChosen("updates.check")?.by
        XCTAssertEqual(author, .window)

        try await restart()
        let later = try await shown().ask
        XCTAssertFalse(later)
        await running.daemon.checkForUpdatesWhenDue()
        let asked = await github.asked
        XCTAssertEqual(asked, [])
    }

    func testYesTurnsTheChecksOnAndTheFirstOneGoes() async throws {
        await github.answer(.success("0.6.1"))
        try await answer(true)
        await running.daemon.checkForUpdatesWhenDue()
        let asked = await github.asked
        XCTAssertEqual(asked, ["0.6.0"])
        let shown = try await shown()
        XCTAssertFalse(shown.ask)
        XCTAssertEqual(shown.checkedAt, Self.start)
        XCTAssertEqual(shown.newer, .init(version: "0.6.1", url: ScriptedReleases.page("0.6.1"), dismissed: false))
    }

    func testChecksTurnedOnInTheFileAreAnAnswer() async throws {
        await github.answer(.success("0.6.0"))
        try await edit("updates.check = true\n")
        await running.daemon.checkForUpdatesWhenDue()
        try await edit("")
        let on = await running.daemon.shared.settings().updateChecksEnabled
        XCTAssertFalse(on)
        let ask = try await shown().ask
        XCTAssertFalse(ask)
    }

    func testABuildWithNoAddressAsksThePersonNothing() async throws {
        ship("0.6.0", feed: nil)
        try await restart()
        let ask = try await shown().ask
        XCTAssertFalse(ask)
        let state = try await press().state
        XCTAssertEqual(state, .unavailable)
    }

    // MARK: - The schedule

    func testWhenACheckIsDue() {
        let now = Self.start
        func due(_ tried: TimeInterval?, _ checked: TimeInterval?) -> Bool {
            UpdateSchedule.isDue(
                now: now, triedAt: tried.map { now.addingTimeInterval($0) },
                checkedAt: checked.map { now.addingTimeInterval($0) })
        }
        let day: TimeInterval = 86_400
        XCTAssertTrue(due(nil, nil))
        XCTAssertFalse(due(-day + 1, -day + 1), "answered less than a day ago")
        XCTAssertTrue(due(-day, -day))
        XCTAssertFalse(due(-3_599, nil), "failed less than an hour ago")
        XCTAssertTrue(due(-3_600, nil))
        XCTAssertFalse(due(-3_599, -3 * day), "failed after an answer")
        XCTAssertTrue(due(-3_600, -3 * day))
        XCTAssertTrue(due(60, 60), "the clock went back")
        XCTAssertTrue(due(-60, 60))
    }

    func testAFailureIsTriedAgainInAnHourAndAnAnswerInADay() async throws {
        await github.answer(.failure(.unreachable))
        try await answer(true)
        try await pass(minutes: 59)
        var asked = await github.asked.count
        XCTAssertEqual(asked, 1)
        await github.answer(.success("0.6.0"))
        try await pass(minutes: 1)
        asked = await github.asked.count
        XCTAssertEqual(asked, 2)
        try await pass(minutes: 24 * 60 - 1)
        asked = await github.asked.count
        XCTAssertEqual(asked, 2)
        try await pass(minutes: 1)
        asked = await github.asked.count
        XCTAssertEqual(asked, 3)
    }

    func testAFailureAfterTheClockWentBackWaitsItsHour() async throws {
        await github.answer(.success("0.6.0"))
        try await answer(true)
        await running.daemon.checkForUpdatesWhenDue()
        await github.answer(.failure(.unreachable))
        fixture.clock.advance(by: -7_200)
        try await pass(minutes: 30)
        let asked = await github.asked.count
        XCTAssertEqual(asked, 2)
    }

    func testAnAnswerNobodyWantsAnyMoreIsDropped() async throws {
        await github.answer(.success("0.6.1"))
        try await answer(true)
        await github.hold()
        let check = Task { [running] in await running!.daemon.checkForUpdatesWhenDue() }
        try await waitForAsked(1)
        try await turn(false)
        await github.release()
        await check.value
        let newer = try await shown().newer
        XCTAssertNil(newer)
    }

    // MARK: - The button

    func testThePressAsksWithTheChecksOffAndTheQuestionStays() async throws {
        await github.answer(.success("0.6.1"))
        let status = try await press()
        XCTAssertEqual(status.state, .newer)
        let shown = try await shown()
        XCTAssertEqual(shown.newer?.version, "0.6.1")
        XCTAssertTrue(shown.ask)
    }

    func testTwoPressesAreOneQuestionAndHoldNoOtherRequest() async throws {
        await github.answer(.success("0.6.1"))
        await github.hold()
        let daemon = running.daemon
        let first = Task { try await LiveHelperDaemonUpdatesTests.press(daemon) }
        try await waitForAsked(1)
        let second = Task { try await LiveHelperDaemonUpdatesTests.press(daemon) }
        _ = try await running.daemon.handle(.describeRules, context: caller(Self.window))
        await github.release()
        let states = try await [first.value.state, second.value.state]
        XCTAssertEqual(states, [.newer, .newer])
        let asked = await github.asked.count
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(HelperRouteKind.checkForUpdates.leavesTheLine)
    }

    func testAFailedPressSaysWhy() async throws {
        await github.answer(.failure(.httpStatus(404)))
        do {
            _ = try await press()
            XCTFail("answered")
        } catch {
            XCTAssertEqual(error as? GitHubReleaseCheckerError, .httpStatus(404))
        }
    }

    func testOnlyTheWindowPressesAnswersAndPutsAway() async throws {
        for request in [HelperRouteRequest.checkForUpdates, .answerUpdateChecks(on: true), .dismissRelease(version: "0.6.1")] {
            do {
                _ = try await running.daemon.handle(request, context: caller(Self.agent))
                XCTFail("\(request) from an agent")
            } catch {
                XCTAssertEqual(error as? LiveHelperDaemonError, .ownerOnlySetting)
            }
        }
        let asked = await github.asked
        XCTAssertEqual(asked, [])
        let ask = try await shown().ask
        XCTAssertTrue(ask)
    }

    // MARK: - The line about a release

    func testAReleasePutAwayStaysAwayAndTheNextIsShown() async throws {
        await github.answer(.success("0.6.1"))
        _ = try await press()
        try await dismiss("0.6.1")
        var dismissed = try await shown().newer?.dismissed
        XCTAssertEqual(dismissed, true)
        try await restart()
        dismissed = try await shown().newer?.dismissed
        XCTAssertEqual(dismissed, true, "after a restart")

        await github.answer(.success("0.6.2"))
        _ = try await press()
        try await dismiss("0.6.1")
        let newer = try await shown().newer
        XCTAssertEqual(newer?.version, "0.6.2")
        XCTAssertEqual(newer?.dismissed, false, "a late press is about the earlier one")
    }

    func testAnInstalledReleaseIsNoNews() async throws {
        await github.answer(.success("0.6.1"))
        _ = try await press()
        ship("0.6.1")
        try await restart()
        let shown = try await shown()
        XCTAssertEqual(shown.currentVersion, "0.6.1")
        XCTAssertNil(shown.newer)
    }

    // MARK: - The memory

    func testASpoiledFileIsAnEmptyMemory() async throws {
        try await answer(false)
        try Data("{\"answered\":".utf8).write(to: file)
        try await restart()
        let ask = try await shown().ask
        XCTAssertTrue(ask)
        try await answer(false)
        try await restart()
        let later = try await shown().ask
        XCTAssertFalse(later)
    }

    func testOnlyTheUserReadsTheFileAndAStrangeAddressIsNotTaken() async throws {
        await github.answer(.success("0.6.1"))
        _ = try await press()
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        let text = try String(contentsOf: file, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "https://github.com/", with: "https://example.com/").utf8).write(to: file)
        try await restart()
        let newer = try await shown().newer
        XCTAssertNil(newer)
    }

    /// With no way to remember the try, every minute would be a request.
    func testNothingIsAskedOnScheduleWhileTheTryCannotBeWritten() async throws {
        try await answer(true)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try Data().write(to: file.appendingPathComponent("full"))
        try await pass(minutes: 3)
        var asked = await github.asked.count
        XCTAssertEqual(asked, 0)
        await github.answer(.success("0.6.1"))
        _ = try await press()
        asked = await github.asked.count
        XCTAssertEqual(asked, 1)
    }

    // MARK: - Hands

    private var file: URL { fixture.root.appendingPathComponent("updates.json") }

    private func ship(_ version: String, feed: URL? = LiveHelperDaemonUpdatesTests.feed) {
        fixture.releases = ReleaseSource(
            checker: github, feedURL: { _ in feed }, version: { _ in version },
            sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
    }

    private func restart() async throws {
        await running.runtime.shutdown()
        running = try await fixture.start()
        await running.daemon.runSamplingCycle()
    }

    private func shown() async throws -> UpdatesShown {
        let snapshot = await running.daemon.shared.snapshot()
        return try XCTUnwrap(snapshot?.updates)
    }

    private func answer(_ on: Bool) async throws {
        _ = try await running.daemon.handle(.answerUpdateChecks(on: on), context: caller(Self.window))
    }

    private func turn(_ on: Bool) async throws {
        _ = try await running.daemon.handle(
            .changeSetting(SettingChangeRequest(key: "updates.check", value: .bool(on))), context: caller(Self.window))
    }

    private func press() async throws -> ReleaseStatus { try await Self.press(running.daemon) }

    private static func press(_ daemon: LiveHelperDaemon) async throws -> ReleaseStatus {
        let answer = try await daemon.handle(
            .checkForUpdates, context: RequestContext(callerIdentity: identity(window)))
        return try ProtocolCodec.decodeDomain(ReleaseStatus.self, from: answer.payload)
    }

    private func dismiss(_ version: String) async throws {
        _ = try await running.daemon.handle(.dismissRelease(version: version), context: caller(Self.window))
    }

    private func edit(_ text: String) async throws {
        try Data(text.utf8).write(to: fixture.root.appendingPathComponent(SettingsFile.name))
        await running.daemon.noticeSettings()
    }

    /// The loop's turns, one a minute, the first at once.
    private func pass(minutes: Int) async throws {
        await running.daemon.checkForUpdatesWhenDue()
        for _ in 0..<minutes {
            fixture.clock.advance(by: 60)
            await running.daemon.checkForUpdatesWhenDue()
        }
    }

    private func waitForAsked(_ count: Int) async throws {
        let came = await DaemonFixture.poll { await self.github.asked.count == count }
        XCTAssertTrue(came)
    }

    private static func process(_ pid: Int32, _ path: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: identity(pid), parentPID: 1, resolvedExecutablePath: path, cwd: "/",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: (path as NSString).lastPathComponent)
    }

    private static func identity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64(start.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000), uid: getuid())
    }

    private func caller(_ pid: Int32) -> RequestContext { RequestContext(callerIdentity: Self.identity(pid)) }
}

/// GitHub as a case has it: one answer until it is given another, held back
/// while the case says so.
private actor ScriptedReleases: GitHubReleaseChecking {
    private(set) var asked: [String] = []
    private var next: Result<String, GitHubReleaseCheckerError> = .failure(.unreachable)
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    static func page(_ version: String) -> URL {
        URL(string: "https://github.com/vi-k/saqlume-mirror/releases/tag/v\(version)")!
    }

    func answer(_ next: Result<String, GitHubReleaseCheckerError>) { self.next = next }
    func hold() { held = true }
    func release() {
        held = false
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func check(feedURL: URL, currentVersion: String) async throws -> ReleaseStatus {
        asked.append(currentVersion)
        if held { await withCheckedContinuation { waiting.append($0) } }
        let version = try next.get()
        return ReleaseStatus(
            state: SemanticVersion(version)! > SemanticVersion(currentVersion)! ? .newer : .current,
            currentVersion: currentVersion, latestVersion: version, releaseURL: Self.page(version))
    }
}

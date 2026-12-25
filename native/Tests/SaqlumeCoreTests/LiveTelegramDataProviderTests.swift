import Foundation
import XCTest

@testable import SaqlumeCore

/// The four answers the owner reads on their phone.
///
/// They are the only place where what Saqlume knows leaves the machine as prose,
/// and they had no coverage: what a starting helper says, what an empty machine
/// says, how much of a busy one is shown, and — the one that is a rule rather
/// than a wording — that the name the owner gave a session never goes out.
final class LiveTelegramDataProviderTests: XCTestCase {
    /// The session name is read from the agent's own file for the dashboard, and
    /// the dashboard is on this machine. Telegram is not.
    func testTheNameTheOwnerGaveASessionNeverLeavesTheMachine() async throws {
        let secret = "TT-2359 refactor the billing exporter"
        let provider = makeProvider(agents: [session(id: "a", name: secret)])

        for answer in [
            try await provider.status(),
            try await provider.agents(),
            try await provider.history(),
            try await provider.processes(sessionID: "a"),
        ] {
            XCTAssertFalse(
                answer.contains(secret),
                "a session name reached Telegram: \(answer)"
            )
        }
    }

    /// The bot has to speak the language the alerts speak. A build where the
    /// alarm is Russian and `/status` is English would only look broken.
    func testTheBotAnswersInTheLanguageTheOwnerChose() async throws {
        let provider = LiveTelegramDataProvider(
            shared: LiveHelperSharedState(),
            language: { .ru }
        )

        let status = try await provider.status()
        let agents = try await provider.agents()
        let history = try await provider.history()

        XCTAssertEqual(status, "saqlume запускается.")
        XCTAssertEqual(agents, "Активных агентов нет.")
        XCTAssertEqual(history, "История пока недоступна.")
    }

    /// Numbers decline in Russian, and a summary is mostly numbers.
    func testARussianSummaryDeclinesWhatItCounts() async throws {
        let provider = makeProvider(
            agents: [session(id: "session-1"), session(id: "session-2")],
            language: { .ru }
        )

        let status = try await provider.status()
        XCTAssertEqual(status, "saqlume: 2 активных агента, 0 инцидентов.")
    }

    func testAHelperThatHasNotSampledYetSaysSoRatherThanClaimingNothingIsRunning() async throws {
        let provider = LiveTelegramDataProvider(shared: LiveHelperSharedState(), language: { .en })

        let status = try await provider.status()
        let agents = try await provider.agents()
        let history = try await provider.history()

        // "Zero agents" and "not measured yet" are different answers, and the
        // owner acts differently on them.
        XCTAssertEqual(status, "saqlume is starting.")
        XCTAssertEqual(agents, "No active coding agents.")
        XCTAssertEqual(history, "History is not available yet.")
    }

    func testAnIdleMachineIsReportedAsIdleRatherThanAsUnknown() async throws {
        let provider = makeProvider(agents: [])

        let status = try await provider.status()
        let agents = try await provider.agents()

        XCTAssertEqual(status, "saqlume: 0 active agents, 0 incidents.")
        XCTAssertEqual(agents, "No active coding agents.")
    }

    func testEachAgentIsOneLineOfVendorDirectoryAndState() async throws {
        let provider = makeProvider(agents: [
            session(id: "a", basename: "saqlume", state: "working"),
            session(id: "b", basename: "tez-taxi", state: "waitingInput"),
        ])

        let listing = try await provider.agents()

        XCTAssertEqual(listing, """
        codex: saqlume [working]
        codex: tez-taxi [waitingInput]
        """)
    }

    /// A message has a size limit and a machine can hold more sessions than fit
    /// in one. The listing stops at twenty rather than being cut off by the API.
    func testALongListStopsAtTwentyRatherThanBeingTruncatedByTelegram() async throws {
        let many = (0..<25).map { session(id: "s\($0)", basename: "project\($0)") }
        let provider = makeProvider(agents: many)

        let listing = try await provider.agents()
        let lines = listing.split(separator: "\n")

        XCTAssertEqual(lines.count, 20)
        XCTAssertTrue(lines.first?.hasSuffix("project0 [working]") == true)
        XCTAssertTrue(lines.last?.hasSuffix("project19 [working]") == true)
    }

    /// Linux tells Telegram of the owner's own sessions alone (task 109); the
    /// Mac of every session it sees.
    func testAForeignSessionIsToldOfOnTheMacAlone() async throws {
        let provider = makeProvider(agents: [
            session(id: "a", basename: "mine"),
            session(id: "b", basename: "foreign", own: false),
        ])

        let listing = try await provider.agents()
        let foreign = try await provider.processes(sessionID: "b")

        #if os(Linux)
        XCTAssertEqual(listing, "codex: mine [working]")
        XCTAssertEqual(foreign, "Agent session not found.")
        #else
        XCTAssertEqual(listing, "codex: mine [working]\ncodex: foreign [working]")
        XCTAssertEqual(foreign, "codex: foreign [working]")
        #endif
    }

    func testAskingAboutASessionThatIsGoneSaysSoInsteadOfAnsweringAboutAnother() async throws {
        let provider = makeProvider(agents: [session(id: "a")])

        let missing = try await provider.processes(sessionID: "b")
        let found = try await provider.processes(sessionID: "a")

        XCTAssertEqual(missing, "Agent session not found.")
        XCTAssertEqual(found, "codex: saqlume [working]")
    }

    func testHistoryNamesWhenItWasMeasuredSoAStaleAnswerIsVisible() async throws {
        let provider = makeProvider(agents: [])

        let history = try await provider.history()

        // The timestamp is the point: an answer that is an hour old must be
        // recognisable as one. It is UTC on every machine — `ISO8601DateFormatter`
        // is GMT unless told otherwise — so this reads the same on a runner.
        XCTAssertEqual(history, "Latest aggregate at 2026-04-24T03:06:40Z; 0 incidents.")
    }

    private func makeProvider(
        agents: [AgentSession],
        language: @escaping @Sendable () -> AppLanguage.Resolved = { .en }
    ) -> LiveTelegramDataProvider {
        let shared = LiveHelperSharedState()
        shared.set(snapshot: Snapshot(
            capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
            host: try! HostSample(
                capturedAt: Date(timeIntervalSince1970: 1_777_000_000),
                cpuPercent: MachineCPUShare(percent: 42),
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: agents,
            incidents: [],
            settings: Settings(sleepMode: .agentsOnly),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        ))
        return LiveTelegramDataProvider(shared: shared, language: language)
    }

    private func session(
        id: String,
        basename: String = "saqlume",
        state: String = "working",
        name: String? = nil,
        own: Bool = true
    ) -> AgentSession {
        // The owner's by default: on Linux only those reach Telegram.
        AgentSession(
            id: id,
            vendor: .codex,
            state: state,
            cwdBasename: basename,
            startedAt: Date(timeIntervalSince1970: 1_777_000_000),
            pid: 4_242,
            name: name
        ).with(own: own)
    }
}

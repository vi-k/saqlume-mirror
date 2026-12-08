import Foundation
import XCTest
@testable import SaqlumeCore

/// The owner's two policies over what an agent may ask the window for: a
/// picture of it, and a command run as the application.
///
/// The capture policy is his privacy control — a picture shows the console and
/// everything in it — so how it reads when it is missing, mangled, written by
/// an older build or set to «never» is pinned here on both encodings and along
/// the path a change takes.
final class AgentSettingsTests: XCTestCase {
    /// A settings file, or a window, from before the policies existed is the
    /// owner who never chose: every capture and every session asked.
    func testNoKeyMeansAsk() throws {
        let fromDisk = try JSONDecoder().decode(Settings.self, from: Data(#"{"sleepMode":"off"}"#.utf8))
        let fromWire = try ProtocolCodec.decodeDomain(Settings.self, from: ["sleep_mode": .string("off")])

        for settings in [fromDisk, fromWire] {
            XCTAssertEqual(settings.agentCapturePolicy, .ask)
            XCTAssertEqual(settings.agentRunPolicy, .ask)
            XCTAssertEqual(settings.ownSessions, [])
        }
    }

    /// The old switch on was the default as often as his choice, and the two
    /// cannot be told apart: it becomes the question, never a quiet «allow».
    func testAnOldOnSwitchBecomesAsk() throws {
        let fromDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off","agentCapturesEnabled":true}"#.utf8)
        )
        let fromWire = try ProtocolCodec.decodeDomain(Settings.self, from: [
            "sleep_mode": .string("off"),
            "agent_captures_enabled": .bool(true),
        ])

        XCTAssertEqual(fromDisk.agentCapturePolicy, .ask)
        XCTAssertEqual(fromWire.agentCapturePolicy, .ask)
    }

    /// The old switch off was always his word, and it stays «never».
    func testAnOldOffSwitchBecomesDeny() throws {
        let fromDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off","agentCapturesEnabled":false}"#.utf8)
        )
        let fromWire = try ProtocolCodec.decodeDomain(Settings.self, from: [
            "sleep_mode": .string("off"),
            "agent_captures_enabled": .bool(false),
        ])

        XCTAssertEqual(fromDisk.agentCapturePolicy, .deny)
        XCTAssertEqual(fromWire.agentCapturePolicy, .deny)
    }

    func testThePolicyWinsOverTheOldSwitch() throws {
        let settings = try ProtocolCodec.decodeDomain(Settings.self, from: [
            "sleep_mode": .string("off"),
            "agent_captures_enabled": .bool(true),
            "agent_capture_policy": .string("deny"),
        ])

        XCTAssertEqual(settings.agentCapturePolicy, .deny)
    }

    /// A word from a newer window reads as the question, and the rest of the
    /// payload survives it.
    func testAnUnknownPolicyMeansAsk() throws {
        let unknown: [JSONValue] = [.string("sometimes"), .number(1), .bool(false), .null]
        for value in unknown {
            let settings = try ProtocolCodec.decodeDomain(Settings.self, from: [
                "sleep_mode": .string("off"),
                "theme": .string("dark"),
                "agent_capture_policy": value,
            ])
            XCTAssertEqual(settings.agentCapturePolicy, .ask, "\(value)")
            XCTAssertEqual(settings.theme, .dark, "\(value)")
        }
    }

    /// The old key is read once and never written back: a window of this
    /// build and the file both carry the policy alone.
    func testTheEncodedSettingsCarryNoOldSwitch() throws {
        let settings = Settings(sleepMode: .off, agentCapturePolicy: .deny)

        let wire = try ProtocolCodec.encodeDomain(settings)
        let disk = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(settings)) as? [String: Any]

        XCTAssertNil(wire["agent_captures_enabled"])
        XCTAssertEqual(wire["agent_capture_policy"], .string("deny"))
        XCTAssertNil(disk?["agentCapturesEnabled"])
        XCTAssertEqual(disk?["agentCapturePolicy"] as? String, "deny")
    }

    /// The sessions the owner made Saqlume's go to disk and over the wire and
    /// come back as they were, the moment each was last seen included.
    func testOwnSessionsRoundTrip() throws {
        let seen = Date(timeIntervalSince1970: 2_000_000_000)
        let settings = Settings(sleepMode: .off, ownSessions: [
            OwnSessionEntry(key: "job:0123abcd", seenAt: seen),
            OwnSessionEntry(key: "session:agent-7", seenAt: seen.addingTimeInterval(-86_400)),
        ])

        let wire = try ProtocolCodec.encodeDomain(settings)
        XCTAssertEqual(wire["own_sessions"], .array([
            .object(["key": .string("job:0123abcd"), "seen_at": .string("2033-05-18T03:33:20.000Z")]),
            .object(["key": .string("session:agent-7"), "seen_at": .string("2033-05-17T03:33:20.000Z")]),
        ]))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(Settings.self, from: wire), settings)
        XCTAssertEqual(
            try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings)),
            settings
        )
    }

    /// A word from a newer window, or a value of the wrong kind, reads as the
    /// policy that lends nothing without him — and the rest of the settings in
    /// the same payload survive it.
    func testAPolicyThisBuildCannotNameReadsAsAsking() throws {
        let unknown: [JSONValue] = [.string("sometimes"), .string("ALLOW"), .number(1), .bool(true), .null]
        for value in unknown {
            let settings = try ProtocolCodec.decodeDomain(Settings.self, from: [
                "sleep_mode": .string("off"),
                "theme": .string("dark"),
                "agent_run_policy": value,
            ])
            XCTAssertEqual(settings.agentRunPolicy, .ask, "\(value)")
            XCTAssertEqual(settings.theme, .dark, "\(value)")
        }
    }

    /// «Deny» is the answer that matters, and both encodings carry it back as
    /// written.
    func testDenySurvivesBothEncodings() throws {
        let settings = Settings(sleepMode: .off, agentCapturePolicy: .deny, agentRunPolicy: .deny)

        let wire = try ProtocolCodec.encodeDomain(settings)
        XCTAssertEqual(wire["agent_capture_policy"], .string("deny"))
        XCTAssertEqual(wire["agent_run_policy"], .string("deny"))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(Settings.self, from: wire), settings)
        XCTAssertEqual(
            try JSONDecoder().decode(Settings.self, from: try JSONEncoder().encode(settings)),
            settings
        )
    }

    /// The path a change takes: `update_settings` from the window, through the
    /// router's decoding, into the helper's memory, its settings file, its
    /// answer and the snapshot it publishes. A capture refused after it is
    /// `AgentDeskRouteTests.testDenyRefusesACaptureWithoutTheWindow`: a
    /// capture needs an own session, and this case has none.
    func testDenySurvivesTheSettingsPathTheDaemonTakes() async throws {
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off, monitoringEnabled: true))
        defer { fixture.remove() }
        let running = try await fixture.start()
        // A snapshot to publish the change in: there is none before a cycle.
        await running.daemon.runSamplingCycle()
        let started = await running.daemon.socket
        let socket = try XCTUnwrap(started)

        let response = await socket.router.handle(try RequestEnvelope(
            requestID: "settings-1",
            type: "update_settings",
            payload: [
                "sleep_mode": .string("off"),
                "monitoring_enabled": .bool(true),
                "telegram_enabled": .bool(false),
                "update_checks_enabled": .bool(false),
                "agent_capture_policy": .string("deny"),
                "agent_run_policy": .string("deny"),
            ]
        ), context: .inProcess)

        XCTAssertNil(response.error)
        let answered = try ProtocolCodec.decodeDomain(Settings.self, from: try XCTUnwrap(response.payload))
        let inMemory = await running.daemon.shared.settings()
        let onDisk = try JSONDecoder().decode(
            Settings.self,
            from: Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        let snapshot = await running.daemon.shared.snapshot()
        let published = try XCTUnwrap(snapshot?.settings, "the change was not published")
        for (name, settings) in [
            ("answer", answered), ("memory", inMemory), ("disk", onDisk), ("snapshot", published),
        ] {
            XCTAssertEqual(settings.agentCapturePolicy, .deny, name)
            XCTAssertEqual(settings.agentRunPolicy, .deny, name)
        }
        await running.runtime.shutdown()
    }
}

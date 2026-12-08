import Foundation
import XCTest
@testable import SaqlumeCore

/// The sentence table now exists twice: here for Telegram and on the panel side
/// for the incident cards. Two copies of one piece of knowledge drift apart at
/// the first edit — which is the whole reason a reason exists at all — so both
/// are held to one file, the way both sides are already held to the list of
/// rules.
final class ReasonFixtureTests: XCTestCase {
    func testEveryReasonIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/reasons.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["reasons"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(RuleReasonCode.allCases.map(\.rawValue)),
            "a reason was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The same for what a measurement is of, and for the same reason: three
    /// subjects were added here and forgotten on the panel side, and the owner
    /// read the word for `unknown` where three numbers should have been. Nothing
    /// failed anywhere, because a vocabulary held in two places by hand cannot.
    func testEverySubjectIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/measurement-subjects.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["subjects"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(RuleMeasurementSubject.allCases.map(\.rawValue)),
            "a subject was added on one side and forgotten on the other"
        )
    }

    /// The fourth and fifth, and the ones the panel side asked for last: a unit
    /// it cannot name puts the word for `unknown` where a number should stand on
    /// the disk card, and a role it cannot name drops a line out of the
    /// explanation dialog with nothing to say it is missing. Both were held by
    /// hand on both sides, which is how the first three came to drift.
    func testEveryThresholdUnitIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/threshold-units.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["units"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(RuleThresholdUnit.allCases.map(\.rawValue)),
            "a unit was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    func testEveryThresholdRoleIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/threshold-roles.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["roles"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(RuleThresholdRole.allCases.map(\.rawValue)),
            "a role was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The loudness of an incident, which the panel turns into a coloured light
    /// and the bot into an emoji. It was the last one still carried as a bare
    /// string on the panel's side, compared against the literal `critical` in
    /// six places.
    func testEverySeverityIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/severities.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["severities"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(RuleSeverity.allCases.map(\.rawValue)),
            "a severity was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The third vocabulary held here, and the one that grew last: a status said
    /// whether an incident was over, and nothing said whether the rule was the
    /// one that ended it.
    func testEveryStatusIsInTheFixtureAndTheFixtureInventsNone() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/incident-statuses.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["statuses"] as? [String])

        XCTAssertEqual(
            Set(named),
            Set(IncidentStatus.allCases.map(\.rawValue)),
            "a status was added on one side and forgotten on the other"
        )
    }

    /// What the settings page is allowed to say about a hook. A state added here
    /// and forgotten on the panel's side reaches the owner as a button offering
    /// to repair what is not installed.
    func testEveryHookStateIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "hook-states.json", under: "states")

        XCTAssertEqual(
            Set(named),
            Set(HookInstallationState.allCases.map(\.rawValue)),
            "a hook state was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// What the hooks card is allowed to say about the MCP server.
    func testEveryMCPServerStateIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "mcp-server-states.json", under: "states")

        XCTAssertEqual(
            Set(named),
            Set(MCPServerState.allCases.map(\.rawValue)),
            "a server state was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// What the devices block is allowed to say about a device. A state added on
    /// one side and forgotten on the other reaches the owner as a blank row.
    func testEveryAdbDeviceStateIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "adb-device-states.json", under: "states")

        XCTAssertEqual(
            Set(named),
            Set(AdbDeviceState.allWireNames),
            "an adb device state was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    func testEveryAdbLinkIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "adb-device-states.json", under: "links")

        XCTAssertEqual(Set(named), Set(AdbDeviceLink.allCases.map(\.rawValue)))
    }

    /// Why an action over a device was refused. The panel says each of these in
    /// the owner's language, so a code it has no sentence for is a blank banner.
    func testEveryAdbFailureIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "adb-action-failures.json", under: "failures")
        let produced = AdbActionFailure.everyFailureForFixtures.map(\.routeFailureCode)
            + AdbLaunchFailure.everyFailureForFixtures.map(\.routeFailureCode)

        XCTAssertEqual(
            Set(named),
            Set(produced),
            "an adb failure was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// Why a standing hook still needs a hand. Several hold at once, so the panel
    /// prints them as a list — and a word it has no sentence for prints as
    /// nothing at all, which is why both sides are held to one file.
    func testEveryRepairReasonIsInTheFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "hook-repair-reasons.json", under: "reasons")

        XCTAssertEqual(
            Set(named),
            Set(HookRepairReason.allCases.map(\.rawValue)),
            "a repair reason was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The two vocabularies of a stop, which are not the same vocabulary. The
    /// panel translated both through the table written for the first one, so
    /// seven of the second one's words came out as «the helper refused the
    /// request» and none of them had a sentence of its own.
    func testEveryStopRefusalReasonIsInItsFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "stop-refusal-reasons.json", under: "reasons")

        XCTAssertEqual(
            Set(named),
            Set(StopChallengeReason.allCases.map(\.rawValue)),
            "a refusal reason was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    func testEveryStopResultReasonIsInItsFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "stop-result-reasons.json", under: "reasons")

        XCTAssertEqual(
            Set(named),
            Set(StopResultReason.allCases.map(\.rawValue)),
            "a result reason was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The third vocabulary of a stop, and the last one that had nothing holding
    /// the two sides to it. Nothing had drifted yet; this is what keeps it that
    /// way.
    func testEveryStopExclusionReasonIsInItsFixtureAndTheFixtureInventsNone() throws {
        let named = try fixtureWords(in: "stop-exclusion-reasons.json", under: "reasons")

        XCTAssertEqual(
            Set(named),
            Set(StopExclusionReason.allCases.map(\.rawValue)),
            "an exclusion reason was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
    }

    /// The two lists overlap in exactly one word today. A case that drifts into
    /// naming the same thing twice differently is worth a failure here.
    func testTheTwoStopVocabulariesShareOnlyTheWordTheyMean() throws {
        let refusals = Set(try fixtureWords(in: "stop-refusal-reasons.json", under: "reasons"))
        let results = Set(try fixtureWords(in: "stop-result-reasons.json", under: "reasons"))

        XCTAssertEqual(refusals.intersection(results), ["snapshotUnavailable"])
    }

    private func fixtureWords(in file: String, under key: String) throws -> [String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/\(file)")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        return try XCTUnwrap((payload as? [String: Any])?[key] as? [String])
    }
}

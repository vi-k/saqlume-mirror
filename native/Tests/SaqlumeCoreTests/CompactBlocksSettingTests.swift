import Foundation
import XCTest
@testable import SaqlumeCore

/// What the owner made of the compact panel: which blocks it shows and in what
/// order.
///
/// The helper stores this and never reads it — nothing it writes has blocks. It
/// travels here rather than living in the application's own defaults because
/// there are two windows on two engines, and the helper publishing one snapshot
/// to both is what keeps the window that edits the setting and the window that
/// obeys it from disagreeing.
final class CompactBlocksSettingTests: XCTestCase {
    func testChartSlotsSurviveTheSharedFixtureOnDiskAndWire() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("protocol/fixtures/compact-chart-rows.json"))
        let choices = try JSONDecoder().decode([CompactBlockChoice].self, from: data)
        let encoded = try JSONEncoder().encode(choices)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: encoded) as? NSArray,
                       try JSONSerialization.jsonObject(with: data) as? NSArray)
        let settings = Settings(sleepMode: .off, compactBlocks: choices)
        let wire = try ProtocolCodec.encodeDomain(settings)
        let decoded = try ProtocolCodec.decodeDomain(Settings.self, from: wire)
        XCTAssertEqual(decoded, settings)
        XCTAssertEqual(settings.withTelegramEnabled(true).compactBlocks, choices)
    }

    /// Absent is the owner never having chosen, which is a different thing from
    /// his having hidden everything. One is `nil` and takes the order written in
    /// the code; the other is a list that says so.
    func testAbsentMeansNeverChosenAndEmptyMeansHideEverything() throws {
        let neverChose = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off"}"#.utf8)
        )
        XCTAssertNil(neverChose.compactBlocks)

        let hidEverything = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off","compactBlocks":[]}"#.utf8)
        )
        XCTAssertEqual(hidEverything.compactBlocks, [])
    }

    /// Settings travel back to the helper whole, so a reader that kept only the
    /// blocks it recognised would silently undo an arrangement made in a later
    /// build. The same rule the rule sensitivities are already carried by.
    func testABlockThisBuildCannotNameSurvivesTheRoundTrip() throws {
        let stored = """
        {
          "sleepMode": "off",
          "compactBlocks": [
            {"id": "agents", "shown": true},
            {"id": "a_block_from_a_later_build", "shown": false},
            {"id": "overview", "shown": true}
          ]
        }
        """
        let settings = try JSONDecoder().decode(Settings.self, from: Data(stored.utf8))

        // The order is the setting, so it is asserted as an order.
        XCTAssertEqual(
            settings.compactBlocks?.map(\.id),
            ["agents", "a_block_from_a_later_build", "overview"]
        )
        XCTAssertEqual(settings.compactBlocks?.map(\.shown), [true, false, true])

        let round = try JSONDecoder().decode(
            Settings.self,
            from: try JSONEncoder().encode(settings)
        )
        XCTAssertEqual(round.compactBlocks, settings.compactBlocks)
    }

    /// The wire and the disk are two encodings of one struct: the protocol codec
    /// converts the names, the settings file does not. A field readable in one
    /// and not the other would look like the owner's choice vanishing on its way
    /// to the panel.
    func testTheWireSpellsTheFieldInItsOwnWay() throws {
        let settings = Settings(
            sleepMode: .off,
            compactBlocks: [CompactBlockChoice(id: "overview", shown: false)]
        )

        let payload = try ProtocolCodec.encodeDomain(settings)
        XCTAssertNotNil(payload["compact_blocks"])

        let decoded = try ProtocolCodec.decodeDomain(Settings.self, from: payload)
        XCTAssertEqual(decoded.compactBlocks, settings.compactBlocks)
    }

    /// Every `with…` helper rebuilds the whole struct by hand, and one that
    /// forgot a field would write the owner's choice away behind his back. That
    /// has already happened once here, to the rule sensitivities, on a failed
    /// token change.
    func testMovingTheTelegramFlagLeavesTheArrangementAlone() {
        let chosen = [
            CompactBlockChoice(id: "agents", shown: true),
            CompactBlockChoice(id: "overview", shown: false),
        ]
        let settings = Settings(sleepMode: .off, compactBlocks: chosen)

        XCTAssertEqual(settings.withTelegramEnabled(true).compactBlocks, chosen)
    }

    /// The field-by-field version of the case above kept being written one field
    /// behind the struct: it named the rule sensitivities after they were lost,
    /// then the compact blocks, while the pinned programs were being dropped the
    /// whole time. Comparing the whole value instead means the next field to be
    /// forgotten fails here on the day it is added rather than on the day the
    /// owner notices his choice is gone.
    func testMovingTheTelegramFlagChangesTheFlagAndNothingElse() {
        let settings = Settings(
            sleepMode: .always,
            monitoringEnabled: false,
            telegramEnabled: false,
            updateChecksEnabled: true,
            language: .ru,
            theme: .dark,
            telegramUpdateSeconds: 123,
            compactBlocks: [CompactBlockChoice(id: "agents", shown: false)],
            mutedSessions: ["muted-one"],
            pinnedPrograms: ["Xcode"],
            ruleSensitivities: ["stuck_process": .high],
            compactFolded: ["agents_by_program"]
        )

        let moved = settings.withTelegramEnabled(true)

        XCTAssertTrue(moved.telegramEnabled)
        XCTAssertEqual(moved.withTelegramEnabled(false), settings)
    }

    /// The same guard for the helper's third settings write, the one the compact
    /// panel asks for. Each argument is `nil` for «he did not touch this», and
    /// what he did not touch has to come out the other side unchanged — the
    /// whole reason the panel gets a narrow route instead of the object.
    func testSleepChoicesMoveOnlyWhatIsNamed() {
        let settings = Settings(
            sleepMode: .off,
            lidHoldEnabled: false,
            lidHoldTimeLimitSeconds: 3_600,
            monitoringEnabled: false,
            telegramEnabled: true,
            updateChecksEnabled: true,
            language: .ru,
            theme: .light,
            telegramUpdateSeconds: 45,
            compactBlocks: [CompactBlockChoice(id: "sleep", shown: true)],
            mutedSessions: ["muted-one"],
            pinnedPrograms: ["Xcode"],
            ruleSensitivities: ["stuck_process": .low],
            compactFolded: ["charts"]
        )

        let mode = settings.withSleepChoices(mode: .always, lidHoldEnabled: nil)
        let lid = settings.withSleepChoices(mode: nil, lidHoldEnabled: true)
        let neither = settings.withSleepChoices(mode: nil, lidHoldEnabled: nil)

        XCTAssertEqual(mode.sleepMode, .always)
        XCTAssertFalse(mode.lidHoldEnabled, "the lid was not touched")
        XCTAssertEqual(mode.withSleepChoices(mode: .off, lidHoldEnabled: nil), settings)
        XCTAssertTrue(lid.lidHoldEnabled)
        XCTAssertEqual(lid.sleepMode, .off, "the mode was not touched")
        XCTAssertEqual(lid.withSleepChoices(mode: nil, lidHoldEnabled: false), settings)
        XCTAssertEqual(neither, settings)
    }

    /// The fourth of the narrow writes, and the same guard as the three above:
    /// the owner folds one run of rows away in the panel, and everything else
    /// he has ever chosen has to come out the other side untouched.
    func testFoldingOnePartOfThePanelMovesNothingElse() {
        let settings = Settings(
            sleepMode: .off,
            lidHoldEnabled: true,
            lidHoldTimeLimitSeconds: 3_600,
            monitoringEnabled: false,
            telegramEnabled: true,
            updateChecksEnabled: true,
            language: .ru,
            theme: .light,
            telegramUpdateSeconds: 45,
            compactBlocks: [CompactBlockChoice(id: "agents", shown: true)],
            mutedSessions: ["muted-one"],
            pinnedPrograms: ["Xcode"],
            ruleSensitivities: ["stuck_process": .low]
        )

        let folded = settings.withFold("agents_by_program", folded: true)

        XCTAssertEqual(folded.compactFolded, ["agents_by_program"])
        XCTAssertEqual(folded.withFold("agents_by_program", folded: false), settings)
        // Folding what is already folded is one fold, not two: the panel sends
        // what the owner pressed, and a press can arrive twice.
        XCTAssertEqual(
            folded.withFold("agents_by_program", folded: true).compactFolded,
            ["agents_by_program"]
        )
        XCTAssertEqual(settings.withFold("charts", folded: false), settings)
    }

    /// A fold in the order the owner made it, and one this build cannot place
    /// kept rather than dropped — the rule every list here is carried by.
    func testAFoldFromALaterPanelSurvivesTheRoundTrip() throws {
        let stored = """
        {
          "sleepMode": "off",
          "compactFolded": ["charts", "a_fold_from_a_later_build"]
        }
        """
        let settings = try JSONDecoder().decode(Settings.self, from: Data(stored.utf8))

        XCTAssertEqual(settings.compactFolded, ["charts", "a_fold_from_a_later_build"])
        XCTAssertEqual(
            settings.withFold("agents_not_watched", folded: true).compactFolded,
            ["charts", "a_fold_from_a_later_build", "agents_not_watched"]
        )

        let payload = try ProtocolCodec.encodeDomain(settings)
        XCTAssertNotNil(payload["compact_folded"])
        XCTAssertEqual(
            try ProtocolCodec.decodeDomain(Settings.self, from: payload).compactFolded,
            settings.compactFolded
        )
    }

    /// Absent is nothing folded, and that is the whole of it: unlike the blocks,
    /// an empty list says the same thing, because a panel with everything open
    /// is where every owner starts.
    func testSettingsWrittenBeforeFoldingHaveNothingFolded() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off"}"#.utf8)
        )

        XCTAssertEqual(settings.compactFolded, [])
    }
}

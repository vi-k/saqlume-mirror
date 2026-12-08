import Foundation
import XCTest
@testable import SaqlumeCore

/// The sections the owner makes inside a folder of his sessions, as the
/// settings keep them. See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
final class AgentSectionsSettingTests: XCTestCase {
    private let regress = AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "регресс")

    func testSettingsWrittenBeforeSectionsHaveNone() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off"}"#.utf8)
        )

        XCTAssertEqual(settings.agentSections, [])
        XCTAssertEqual(settings.sessionSections, [:])
        XCTAssertEqual(settings.sectionOrder, [])
    }

    /// A map's keys are keys to the codec too, and the wire converts keys from
    /// snake case: a session id with an underscore or a capital in it must come
    /// back the id it was. Measured 2026-10-12 on this toolchain that the
    /// strategies leave a dictionary's keys alone; this holds it there.
    func testTheSectionsTravelTheWireWithTheirIdsAsWritten() throws {
        let settings = Settings(
            sleepMode: .off,
            agentSections: [regress],
            sessionSections: ["process_X-1": "s1"],
            sectionOrder: ["agents_section:s1"]
        )

        let back = try ProtocolCodec.decodeDomain(
            Settings.self,
            from: try ProtocolCodec.encodeDomain(settings)
        )

        XCTAssertEqual(back.agentSections, [regress])
        XCTAssertEqual(back.sessionSections, ["process_X-1": "s1"])
        XCTAssertEqual(back.sectionOrder, ["agents_section:s1"])
    }

    func testASectionIsMadeOnceAndRenamedInItsOwnFolderOnly() throws {
        let made = try Settings(sleepMode: .off).withAgentSection(regress)

        XCTAssertEqual(try made.withAgentSection(regress), made, "made twice is made once")
        let renamed = try made.withAgentSection(
            AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "срочные")
        )
        XCTAssertEqual(renamed.agentSections.map(\.name), ["срочные"])
        XCTAssertThrowsError(
            try made.withAgentSection(AgentSectionChoice(id: "s1", folder: "~/d/my", name: "x"))
        ) { XCTAssertEqual($0 as? AgentSectionRefusal, .anotherFolder) }
    }

    func testNoMoreSectionsThanTheBoundAllows() throws {
        var settings = Settings(sleepMode: .off)
        for index in 0..<Settings.maximumAgentSections {
            settings = try settings.withAgentSection(
                AgentSectionChoice(id: "s\(index)", folder: "~/d", name: "\(index)")
            )
        }

        XCTAssertThrowsError(
            try settings.withAgentSection(
                AgentSectionChoice(id: "late", folder: "~/d", name: "late")
            )
        ) { XCTAssertEqual($0 as? AgentSectionRefusal, .full) }
        // A rename is not one more.
        XCTAssertNoThrow(
            try settings.withAgentSection(
                AgentSectionChoice(id: "s0", folder: "~/d", name: "renamed")
            )
        )
    }

    func testDeletingASectionSendsItsSessionsBackToTheirFolder() throws {
        let settings = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSessionSection("a", "s1")
            .withSessionSection("b", "s1")
            .withoutAgentSection("s1")

        XCTAssertEqual(settings.agentSections, [])
        XCTAssertEqual(settings.sessionSections, [:])
        XCTAssertEqual(settings.withoutAgentSection("s1"), settings, "deleted twice is deleted once")
    }

    /// A name that places nothing would stay in the file for good, and past
    /// `LiveHelperDaemon.maximumSettingsBytes` every write is refused.
    func testDeletingASectionTakesItsNameOutOfTheOrderAndTheFolds() throws {
        let settings = try Settings(
            sleepMode: .off,
            compactFolded: ["charts", "agents_section:s1", "agents_section:s10"],
            sectionOrder: ["agents_folder:85", "agents_section:s1", "agents_section:s2"]
        )
            .withAgentSection(regress)
            .withoutAgentSection("s1")

        XCTAssertEqual(settings.sectionOrder, ["agents_folder:85", "agents_section:s2"])
        XCTAssertEqual(settings.compactFolded, ["charts", "agents_section:s10"])
    }

    func testASessionMovesInAndOutOfASection() throws {
        let placed = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSessionSection("a", "s1")

        XCTAssertEqual(placed.sessionSections, ["a": "s1"])
        XCTAssertEqual(placed.withSessionSection("a", nil).sessionSections, [:])
    }

    func testARunOfNeighboursStandsWhereTheFirstOfThemStood() {
        let settings = Settings(sleepMode: .off, sectionOrder: ["x", "a", "y", "b"])

        XCTAssertEqual(
            settings.withSectionOrder(["b", "a", "c"]).sectionOrder,
            ["x", "b", "a", "c", "y"]
        )
        XCTAssertEqual(
            Settings(sleepMode: .off).withSectionOrder(["a", "b"]).sectionOrder,
            ["a", "b"]
        )
    }

    func testAWholeWriteKeepsTheSectionsTheHelperHas() throws {
        let current = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSessionSection("a", "s1")
            .withSectionOrder(["agents_section:s1"])
        let sent = Settings(sleepMode: .always, theme: .dark)

        let kept = sent.keepingAgentSections(of: current)

        XCTAssertEqual(kept.sleepMode, .always)
        XCTAssertEqual(kept.theme, .dark)
        XCTAssertEqual(kept.agentSections, current.agentSections)
        XCTAssertEqual(kept.sessionSections, current.sessionSections)
        XCTAssertEqual(kept.sectionOrder, current.sectionOrder)
    }

    func testThePlacesOfSessionsThatAreGoneAreForgotten() throws {
        let settings = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSessionSection("a", "s1")
            .withSessionSection("b", "s1")

        XCTAssertEqual(
            settings.forgettingSections(ofSessionsGone: ["a", "z"]).sessionSections,
            ["b": "s1"]
        )
        XCTAssertEqual(settings.forgettingSections(ofSessionsGone: ["z"]), settings)
    }

    func testEveryOtherRebuilderCarriesTheSections() throws {
        let settings = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSessionSection("a", "s1")
            .withSectionOrder(["agents_section:s1"])

        for rebuilt in [
            settings.withTelegramEnabled(true),
            settings.withSession("a", muted: true),
            settings.withSleepChoices(mode: .always, lidHoldEnabled: true),
            settings.withProgram("Xcode", pinned: true),
            settings.withFold("charts", folded: true),
            settings.withProcessRows(7),
            settings.withSectionColour("agents_folder:85", "rose"),
        ] {
            XCTAssertEqual(rebuilt.agentSections, settings.agentSections)
            XCTAssertEqual(rebuilt.sessionSections, settings.sessionSections)
            XCTAssertEqual(rebuilt.sectionOrder, settings.sectionOrder)
        }
    }

    // MARK: - Section colours

    func testSettingsWithoutSectionColoursReadAsNone() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"{"sleepMode":"off","sectionOrder":["agents_folder:85"]}"#.utf8)
        )

        XCTAssertEqual(settings.sectionColours, [])
        XCTAssertEqual(settings.sectionOrder, ["agents_folder:85"])
    }

    func testSectionColoursTravelTheWire() throws {
        let settings = Settings(sleepMode: .off)
            .withSectionColour("agents_folder:85", "rose")

        let data = try ProtocolCodec.encodeDomain(settings)
        let back = try ProtocolCodec.decodeDomain(Settings.self, from: data)

        XCTAssertEqual(
            back.sectionColours,
            [SectionColourEntry(name: "agents_folder:85", colour: "rose")]
        )
        // The wire is snake case, and the panel reads it so.
        XCTAssertEqual(data["section_colours"], .array([.object([
            "name": .string("agents_folder:85"),
            "colour": .string("rose"),
        ])]))
    }

    /// A second pick replaces the first, and `nil` takes it away.
    func testASectionHasOneColourAtMost() {
        let name = "agents_folder:85"
        let first = Settings(sleepMode: .off).withSectionColour(name, "rose")

        XCTAssertEqual(
            first.withSectionColour(name, "blue").sectionColours,
            [SectionColourEntry(name: name, colour: "blue")]
        )
        XCTAssertEqual(first.withSectionColour(name, nil).sectionColours, [])
    }

    /// The panel once gave sections colours of its own; a file from then
    /// reads with the owner's picks alone.
    func testTheColoursThePanelOnceGaveAreNotRead() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"""
            {"sleepMode":"off","sectionColours":[
              {"name":"agents_folder:85","colour":"rose","byOwner":false},
              {"name":"agents_folder:85","colour":"sea","byOwner":true},
              {"name":"agents_top:ab","colour":"olive","byOwner":false},
              {"name":"agents_section:s1","colour":"red"}
            ]}
            """#.utf8)
        )

        XCTAssertEqual(settings.sectionColours, [
            SectionColourEntry(name: "agents_folder:85", colour: "sea"),
            SectionColourEntry(name: "agents_section:s1", colour: "red"),
        ])
    }

    /// His word of 2026-10-23: «сделай единый механизм, чтобы не было разных
    /// мест в разных случаях». The block's own folder went by `agents_top:`
    /// and had a second place under `agents_folder:`; a file from then reads
    /// with one name a folder, at the first of its two places.
    func testTheTopFolderReadsAsItsFolder() throws {
        let settings = try JSONDecoder().decode(
            Settings.self,
            from: Data(#"""
            {"sleepMode":"off",
             "sectionOrder":["agents_terminals","agents_top:ab","agents_folder:6d",
               "agents_top:af","agents_folder:ab","agents_section:s1"],
             "compactFolded":["charts","agents_top:ab","agents_folder:ab",
               "agents_hidden:agents_top:af","agents_apart:ab"],
             "sectionColours":[
               {"name":"agents_top:ab","colour":"red"},
               {"name":"agents_folder:ab","colour":"sea"}
             ]}
            """#.utf8)
        )

        XCTAssertEqual(settings.sectionOrder, [
            "agents_terminals", "agents_folder:ab", "agents_folder:6d",
            "agents_folder:af", "agents_section:s1",
        ])
        XCTAssertEqual(settings.compactFolded, [
            "charts", "agents_folder:ab", "agents_hidden:agents_folder:af",
            "agents_apart:ab",
        ])
        XCTAssertEqual(settings.sectionColours, [
            SectionColourEntry(name: "agents_folder:ab", colour: "red"),
        ])
    }

    func testKeepingAgentSectionsKeepsColours() {
        let current = Settings(sleepMode: .off)
            .withSectionColour("agents_section:s1", "olive")
        let sent = Settings(sleepMode: .always)

        XCTAssertEqual(
            sent.keepingAgentSections(of: current).sectionColours,
            current.sectionColours
        )
    }

    func testWithoutAgentSectionForgetsItsColours() throws {
        let settings = try Settings(sleepMode: .off)
            .withAgentSection(regress)
            .withSectionColour("agents_section:s1", "sea")
            .withSectionColour("agents_folder:85", "rose")
            .withoutAgentSection("s1")

        XCTAssertEqual(
            settings.sectionColours,
            [SectionColourEntry(name: "agents_folder:85", colour: "rose")]
        )
    }

    /// Clamped at every door, the copy included: a number off the end means
    /// the same thing whichever way it came in.
    func testTheLengthOfTheProcessListIsClampedOnTheWayIn() {
        let settings = Settings(sleepMode: .off)

        XCTAssertEqual(settings.withProcessRows(0).compactProcessRows, 1)
        XCTAssertEqual(
            settings.withProcessRows(500).compactProcessRows,
            Settings.maximumCompactProcessRows
        )
    }
}

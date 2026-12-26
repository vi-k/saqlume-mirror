import Foundation
import XCTest

@testable import SaqlumeCore

/// The project's setup in its `workflow.md` (task 533): the short name set by
/// the window, and the sections an order of work leaves as they are.
final class TrackerWorkflowSetupTests: XCTestCase {
    private static let mark = TrackerWorkflowDocument.extendsMark

    private func named(_ text: String?, _ name: String?, _ language: AppLanguage.Resolved = .en)
        -> TrackerWorkflowSetup.Edit
    {
        TrackerWorkflowSetup.naming(text, name: name, language: language)
    }

    // MARK: The rule of a name

    /// The cases the window's `trackerShortNameFits` is held to as well.
    func testAShortNameIsALetterThenLettersDigitsAndDashes() throws {
        struct Cases: Decodable {
            let fits: [String]
            let does_not_fit: [String]
        }
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/tracker-short-names.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: file))
        for name in cases.fits { XCTAssertTrue(TrackerSessionNaming.isShortName(name), name.debugDescription) }
        for name in cases.does_not_fit { XCTAssertFalse(TrackerSessionNaming.isShortName(name), name.debugDescription) }
    }

    // MARK: The name set

    func testAProjectWithNoFileGetsAnAdditionOfTheNameAlone() {
        XCTAssertEqual(named(nil, "sq"), .text(Self.mark + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(named(nil, "sq", .ru), .text(Self.mark + "\n# Сессии {name: sq}\n"))
        XCTAssertEqual(named(nil, nil), .same)
    }

    /// The other tags, the text under the heading and the rest of the file
    /// stay as they are written.
    func testTheTagAloneChanges() {
        let before = "Intro.\n\n#  Сессии   {field: tickets mr,name: tez}\nWords.\n\n# Task\n\n## Do {id: do}\n"
        XCTAssertEqual(
            named(before, "sq"),
            .text("Intro.\n\n#  Сессии {field: tickets mr, name: sq}\nWords.\n\n# Task\n\n## Do {id: do}\n"))
        XCTAssertEqual(
            named(before, nil),
            .text("Intro.\n\n#  Сессии {field: tickets mr}\nWords.\n\n# Task\n\n## Do {id: do}\n"))
        XCTAssertEqual(named("# Sessions {name: sq}\n", "sq"), .same)
        XCTAssertEqual(named("# Sessions {field: mr}\n", nil), .same)
        XCTAssertEqual(named("# Sessions\n", "sq"), .text("# Sessions {name: sq}\n"))
        // A name off the rule, written by hand, goes away too.
        XCTAssertEqual(named("Intro.\n# Sessions {name: my app}\n", nil), .text("Intro.\n"))
    }

    func testAFileWithoutTheHeadingGetsItAtItsEnd() {
        let file = Self.mark + "\n\nBe brief.\n"
        XCTAssertEqual(named(file, "sq"), .text(file + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(named(Self.mark + "\n\nBe brief.", "sq"), .text(file + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(named(file + "\n\n", "sq"), .text(file + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(named(Self.mark, "sq"), .text(Self.mark + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(named(file, nil), .same)
    }

    /// Windows line ends and the byte order mark stay.
    func testTheEndsOfTheLinesStay() {
        let file = "\u{FEFF}" + Self.mark + "\r\n\r\nBe brief.\r\n"
        let with = file + "\r\n# Sessions {name: sq}\r\n"
        XCTAssertEqual(named(file, "sq"), .text(with))
        XCTAssertEqual(
            named("\u{FEFF}" + Self.mark + "\r\n\r\nBe brief.", "sq"), .text(with), "the last line had no end")
        XCTAssertEqual(named(with, "app"), .text(file + "\r\n# Sessions {name: app}\r\n"))
        XCTAssertEqual(named(with, nil), .text(file))
    }

    /// The heading goes with its name when it says nothing else, and so does
    /// a file of it alone.
    func testAHeadingLeftWithNothingGoes() {
        XCTAssertEqual(named(Self.mark + "\n# Sessions {name: sq}\n", nil), .remove)
        XCTAssertEqual(named(Self.mark + "\n\n# Sessions {name: sq}\n\n", nil), .remove)
        let list = "# Repositories\n\n- ../api {main: develop}\n"
        XCTAssertEqual(
            named(Self.mark + "\n# Sessions {name: sq}\n\n" + list, nil), .text(Self.mark + "\n" + list))
        // A text of the owner's under it keeps it.
        XCTAssertEqual(
            named(Self.mark + "\n# Sessions {name: sq}\nAs we call it.\n", nil),
            .text(Self.mark + "\n# Sessions\nAs we call it.\n"))
        // A comment of the owner's keeps the file.
        XCTAssertEqual(
            named(Self.mark + "\n<!-- mine -->\n# Sessions {name: sq}\n", nil),
            .text(Self.mark + "\n<!-- mine -->\n"))
    }

    /// The second heading is ignored, and does not come into force when the
    /// first loses its name (review of the design, round 1).
    func testTheSecondHeadingStaysIgnored() throws {
        let two = Self.mark + "\n# Sessions {name: tez}\n# Sessions {field: tickets}\n"
        guard case .text(let after) = named(two, nil) else { return XCTFail("no text") }
        XCTAssertEqual(after, Self.mark + "\n# Sessions\n# Sessions {field: tickets}\n")
        XCTAssertEqual(try TrackerWorkflowOverlay.parse(after).get().sessions?.fields, [])
        XCTAssertEqual(
            named(two, "sq"), .text(Self.mark + "\n# Sessions {name: sq}\n# Sessions {field: tickets}\n"))
    }

    func testAHeadingWithACommentIsLeftToTheOwner() {
        let file = Self.mark + "\n# Sessions {name: tez} <!-- ours -->\n"
        XCTAssertEqual(named(file, "sq"), .commented)
        XCTAssertEqual(named(file, nil), .commented)
    }

    /// A heading in a code block or a comment is none.
    func testAHeadingInACodeBlockIsNone() {
        let file = Self.mark + "\n```\n# Sessions {name: no}\n```\n<!--\n# Sessions {name: no}\n-->\n"
        XCTAssertEqual(named(file, "sq"), .text(file + "\n# Sessions {name: sq}\n"))
        XCTAssertEqual(TrackerWorkflowSetup.sections(of: file), [])
    }

    // MARK: The setup alone

    func testAFileOfTheSetupAlone() {
        let list = "# Репозитории\n\n- ../api {main: develop}\n"
        for text in [
            Self.mark, Self.mark + "\n\n", Self.mark + "\n# Сессии {name: hb}\n",
            Self.mark + "\r\n\r\n# Sessions {name: hb}\r\nWords.\r\n", "\u{FEFF}" + Self.mark + "\n" + list,
            Self.mark + "\n# Сессии {name: hb}\n\n" + list,
        ] { XCTAssertTrue(TrackerWorkflowSetup.isAlone(text), text.debugDescription) }
        for text in [
            "", list, Self.mark + "\nBe brief.\n" + list, Self.mark + "\n<!-- mine -->\n" + list,
            Self.mark + "\n" + list + "\n# Task {types: bug}\n", Self.mark + "\n# Сессии {task}\n",
            TrackerWorkflowStandard.copyText(.ru) + "\n" + list,
        ] { XCTAssertFalse(TrackerWorkflowSetup.isAlone(text), text.debugDescription) }
    }

    /// The sections as written go to the end of an order of work, whose own
    /// ones, of the owner's file for every project, go first (review of the
    /// design, round 1).
    func testTheSetupIsCarriedIntoAnOrderOfWork() throws {
        let project = Self.mark + "\n# Sessions {name: tez, field: mr}\nOurs.\n\n\n# Repositories\n- ../api {main: develop}\n"
        let sections = TrackerWorkflowSetup.sections(of: project)
        XCTAssertEqual(
            sections, [["# Sessions {name: tez, field: mr}", "Ours."], ["# Repositories", "- ../api {main: develop}"]])
        XCTAssertEqual(
            TrackerWorkflowSetup.alone(sections),
            Self.mark + "\n# Sessions {name: tez, field: mr}\nOurs.\n\n# Repositories\n- ../api {main: develop}\n")
        XCTAssertNil(TrackerWorkflowSetup.alone([]))

        let owners = "# Sessions {name: mine}\n\n# Task\n\n## Do {id: do, gate}\nDo it.\n\n# Repositories\n- ../x {main: main}\n"
        let copy = TrackerWorkflowSetup.adding(sections, to: owners)
        XCTAssertEqual(
            copy,
            "# Task\n\n## Do {id: do, gate}\nDo it.\n\n# Sessions {name: tez, field: mr}\nOurs.\n\n"
                + "# Repositories\n- ../api {main: develop}\n")
        XCTAssertEqual(TrackerWorkflowSetup.adding([], to: owners), owners)
        XCTAssertEqual(try TrackerWorkflowOverlay.parse(project).get().sessions?.name, "tez")
    }
}

import Foundation
import XCTest

@testable import SaqlumeCore

/// How a project names its sessions (task 496): the heading `# Sessions` of
/// its workflow, where it is heeded, and the names it makes.
final class TrackerSessionNamingTests: XCTestCase {
    private var root: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = testTemporaryRoot + "/names-" + String(UUID().uuidString.prefix(8).lowercased()) + "/tez-taxi-monorepo"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        try super.tearDownWithError()
    }

    // MARK: The heading

    private func full(_ heading: String) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(
            "# Epic\n## Work {id: work, gate}\n# Task\n## Do {id: do, gate}\nDo it.\n" + heading + "\n"
        ).get()
    }

    private func addition(_ heading: String) throws -> TrackerWorkflowOverlay {
        try TrackerWorkflowOverlay.parse(TrackerWorkflowDocument.extendsMark + "\n" + heading + "\n").get()
    }

    func testBothKindsOfFileReadTheHeading() throws {
        for heading in [
            "# Сессии {name: tez, field: tickets mr}", "# sessions {name: tez, field: tickets mr}",
            "# Names {sessions, name: tez, field: tickets mr}",
        ] {
            let file = try full(heading)
            XCTAssertEqual(file.sessions, TrackerSessionNaming(name: "tez", fields: ["tickets", "mr"], line: 6), heading)
            XCTAssertEqual(file.warnings, [], heading)
            let over = try addition(heading)
            XCTAssertEqual(over.sessions, TrackerSessionNaming(name: "tez", fields: ["tickets", "mr"], line: 2), heading)
            XCTAssertEqual(over.warnings, [], heading)
        }
        XCTAssertEqual(try full("# Sessions {name: tez}").sessions?.fields, [])
        XCTAssertNil(try full("# Sessions {field: tickets}").sessions?.name)
        XCTAssertNil(try full("").sessions)
    }

    /// A heading that names a cycle by its tag is the cycle, whatever it is
    /// called; the text and the `##` of this one are nobody's.
    func testACyclesTagStandsAboveTheName() throws {
        let file = try TrackerWorkflow.parse("# Сессии {task}\n\n## Do {id: do, gate}\nDo it.\n").get()
        XCTAssertNil(file.sessions)
        XCTAssertEqual(file.cycles[.task]?.stages.map(\.id), ["do"])

        let text = try full("# Sessions {name: tez}\nWords.\n\n## Not a stage\nMore.\n\n# Release\n\n## Check {id: check, gate}\n## Ship {id: ship}\n")
        XCTAssertFalse(text.warnings.contains { $0.message.contains("Not a stage") }, "\(text.warnings)")
        XCTAssertEqual(text.cycles[.task]?.stages.map(\.id), ["do"])
    }

    /// A part that does not do goes alone, with a warning.
    func testEachPartThatDoesNotDoWarnsAndGoesAlone() throws {
        for bad in ["a#b", "a@b", "a·b", "a/b", "-tez", "2tez", "Тез 2", "#", String(repeating: "x", count: 21)] {
            let file = try full("# Sessions {name: \(bad), field: tickets}")
            XCTAssertNil(file.sessions?.name, bad)
            XCTAssertEqual(file.sessions?.fields, ["tickets"], bad)
            XCTAssertEqual(file.warnings.count, 1, bad)
        }
        let longest = String(repeating: "x", count: 20)
        XCTAssertEqual(try full("# Sessions {name: \(longest)}").sessions?.name, longest)
        XCTAssertEqual(try full("# Sessions {name: Тез-2}").sessions?.name, "Тез-2")

        let fields = try full("# Sessions {name: tez, field: tickets Not_a_key tickets mr a b c d}")
        XCTAssertEqual(fields.sessions, TrackerSessionNaming(name: "tez", fields: ["tickets", "mr", "a", "b", "c"], line: 6))
        XCTAssertEqual(fields.warnings.count, 3, "\(fields.warnings)")
        XCTAssertEqual(try full("# Sessions {field}").warnings.count, 1)
        XCTAssertEqual(try full("# Sessions {name: tez, colour: red}").warnings.count, 1)
    }

    func testTheSecondHeadingIsIgnored() throws {
        let two = "# Sessions {name: tez}\n# Сессии {name: other}"
        for (sessions, warnings) in [
            (try full(two).sessions, try full(two).warnings), (try addition(two).sessions, try addition(two).warnings),
        ] {
            XCTAssertEqual(sessions?.name, "tez")
            XCTAssertEqual(warnings.map(\.message), [TrackerSessionNaming.describedTwice])
        }
    }

    func testAWrittenFileKeepsTheHeading() throws {
        for language in AppLanguage.Resolved.allCases {
            for heading in ["# Sessions {name: tez, field: tickets mr}", "# Sessions {name: tez}", "# Sessions {field: mr}"] {
                let read = try full(heading)
                let back = try TrackerWorkflow.parse(
                    TrackerWorkflowMarkdown.render(read, language: language, note: nil)
                ).get()
                XCTAssertEqual(back.sessions?.name, read.sessions?.name)
                XCTAssertEqual(back.sessions?.fields, read.sessions?.fields)
                XCTAssertEqual(back.warnings, [])
            }
        }
    }

    /// The hint of a new addition names the heading to a project alone.
    func testTheHintNamesTheHeadingToAProjectAlone() {
        for language in AppLanguage.Resolved.allCases {
            let base = TrackerWorkflowStandard.workflow(language)
            for forProject in [true, false] {
                let text = TrackerWorkflowMarkdown.overlayTemplate(over: base, forProject: forProject, language: language)
                XCTAssertEqual(text.contains(language == .ru ? "# Сессии {" : "# Sessions {"), forProject)
            }
        }
    }

    // MARK: Where it is heeded

    /// A type of two text fields and a date.
    private static let work = """
        # Work

        ### Tickets {field: tickets, text}
        - TT-{n}: https://jira.example/browse/TT-{n}
        ### MR {field: mr, text}
        ### Day {field: day, date}

        ## Do {id: do}
        Do it.

        ## Out {id: out, gate}
        Hand it over.
        """

    private func choice(_ heading: String, user: String? = nil) throws -> TrackerWorkflowChoice {
        if let user {
            try FileManager.default.createDirectory(atPath: root + "/user", withIntermediateDirectories: true)
            try Data(user.utf8).write(to: URL(fileURLWithPath: root + "/user/workflow.md"))
        }
        return try TrackerTypedProject.choice(
            in: root, workflow: TrackerTypedProject.list("work bug") + heading + "\n", types: ["work": Self.work])
    }

    func testTheProjectsFileNamesItsSessions() throws {
        let choice = try choice("# Sessions {name: tez, field: tickets mr}")
        XCTAssertEqual(choice.sessions?.name, "tez")
        XCTAssertEqual(choice.sessions?.fields, ["tickets", "mr"])
        XCTAssertEqual(choice.files.flatMap(\.warnings), [])
    }

    /// A field no type has, or that is no text, is left out and said of the
    /// project's file.
    func testAFieldOfNoTypeOrNoTextIsLeftOut() throws {
        let choice = try choice("# Sessions {name: tez, field: day nowhere mr}")
        XCTAssertEqual(choice.sessions?.fields, ["mr"])
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings.count, 2)
    }

    /// The owner's own file is every project's: no short name there.
    func testTheOwnersFileNamesNoSessions() throws {
        let user = TrackerWorkflowDocument.extendsMark + "\n# Sessions {name: mine, field: tickets}\n"
        let choice = try choice("", user: user)
        XCTAssertNil(choice.sessions)
        XCTAssertEqual(choice.files.first { $0.origin == .user }?.warnings.count, 1)
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])
        XCTAssertEqual(try self.choice("# Sessions {name: tez}", user: user).sessions?.name, "tez")

        try FileManager.default.removeItem(atPath: root + "/.saqlume/tracker/workflow.md")
        let alone = TrackerWorkflowSource(userFile: URL(fileURLWithPath: root + "/user/workflow.md"))
            .choose(project: URL(fileURLWithPath: root), language: .en)
        XCTAssertEqual(alone.origin, .user)
        XCTAssertNil(alone.sessions)
    }

    // MARK: The names

    private func item(_ fields: [String: String], isEpic: Bool = false, type: String? = "work") -> TrackerItem {
        var item = TrackerItem(
            number: 35, folder: "35-t", isEpic: isEpic, epic: nil, title: "T", status: .open, order: 35, created: nil,
            closed: nil, entries: 0, images: 0, headerBroken: false, duplicate: false, session: nil, mode: .interactive)
        item.type = type.flatMap { TrackerTaskType(rawValue: $0) }
        item.fields = fields
        return item
    }

    private func names(_ heading: String) throws -> TrackerSessionNames {
        TrackerSessionNames(project: root, choice: try choice(heading))
    }

    func testAnItemGoesByItsFieldElseByItsNumber() throws {
        let names = try names("# Sessions {name: tez, field: tickets mr}")
        let long = String(repeating: "x", count: 61)
        for (fields, name) in [
            (["tickets": "TT-3386", "mr": "!2432"], "TT-3386"),
            (["tickets": " , TT-3386 , TT-3390"], "TT-3386"),
            (["tickets": "https://jira.example/browse/TT-3386"], "TT-3386"),
            (["mr": "!2432"], "!2432"),
            (["mr": "api!3362, !2432"], "api!3362"),
            (["tickets": "-x, --resume", "mr": "!2432"], "!2432"),
            (["tickets": long], "tez#35"),
            (["tickets": long + ", fix   the  login"], "fix the login"),
            (["tickets": ""], "tez#35"),
            ([:], "tez#35"),
        ] {
            XCTAssertEqual(names.name(of: item(fields)), name, "\(fields)")
        }
        XCTAssertEqual(names.name(of: item(["tickets": "TT-1"], isEpic: true)), "tez#35")
        XCTAssertEqual(names.name(of: item(["tickets": "TT-1"], type: "bug")), "tez#35", "a type with no such field")
    }

    /// With no heading the names are as before the task; with a name alone
    /// the number stays.
    func testWithoutTheHeadingTheNameIsTheFoldersAndTheNumber() throws {
        XCTAssertEqual(try names("").name(of: item(["tickets": "TT-1"])), "tez-taxi-monorepo#35")
        XCTAssertEqual(try names("").run("check-3"), "tez-taxi-monorepo@check·3")
        XCTAssertEqual(try names("# Sessions {name: tez}").name(of: item(["tickets": "TT-1"])), "tez#35")
        XCTAssertEqual(try names("# Sessions {name: tez}").run("check-3"), "tez@check·3")
        XCTAssertEqual(try names("# Sessions {name: tez}").run("7-3"), "tez#7·3")
        XCTAssertEqual(try names("# Sessions {field: tickets}").base, "tez-taxi-monorepo")
    }

    func testWhichTitlesSayTheItem() throws {
        let names = try names("# Sessions {name: tez, field: tickets mr}")
        let ticketed = item(["tickets": "TT-3386, TT-3390", "mr": "!2432"])
        for (title, fits) in [
            ("TT-3386", true), ("TT-3386 ревью", true), ("TT-3386-2", true), ("TT-3390", true), ("!2432", true),
            ("TT-338", false), ("TT-33861", false), ("TT-3386b", false), ("tez#35", false), ("tez", false),
        ] {
            XCTAssertEqual(names.fits(title, ticketed), fits, title)
        }
        for (title, fits) in [("tez#35", true), ("tez#35 design", true), ("tez#35a", true), ("tez#351", false)] {
            XCTAssertEqual(names.fits(title, item([:])), fits, title)
        }
    }

    /// A session's name comes as the feed signs it, with no `·` and no two
    /// spaces in a row: the name the item gives still fits it.
    func testANameFitsAsTheFeedSignsIt() throws {
        func signed(_ name: String) -> String {
            LiveHelperDaemon.trackerAuthorName(name, vendor: .claude, sessionID: "9f574dea")
        }
        // A folder may have two spaces, which a short name may not.
        let names = TrackerSessionNames(
            project: "/Users/owner/dev/my  tez", choice: try choice("# Sessions {field: tickets mr}"))
        let api = item(["tickets": "API · 2432"])
        XCTAssertEqual(names.name(of: api), "API · 2432")
        XCTAssertTrue(names.fits(signed("API · 2432"), api))
        XCTAssertTrue(names.fits(signed("API · 2432 ревью"), api))
        XCTAssertFalse(names.fits(signed("API · 24321"), api))
        XCTAssertEqual(names.name(of: item([:])), "my  tez#35")
        XCTAssertTrue(names.fits(signed("my  tez#35"), item([:])))
    }
}

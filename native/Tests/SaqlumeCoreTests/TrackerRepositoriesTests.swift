import Foundation
import XCTest

@testable import SaqlumeCore

/// A project's other repositories (task 469): the heading `# Repositories`
/// of its workflow, the list under it and where it is heeded.
final class TrackerRepositoriesTests: XCTestCase {
    private var root: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = testTemporaryRoot + "/repos-" + String(UUID().uuidString.prefix(8).lowercased()) + "/app"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
        try super.tearDownWithError()
    }

    private func full(_ part: String) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(
            "# Epic\n## Work {id: work, gate}\n# Task\n## Do {id: do, gate}\nDo it.\n" + part + "\n"
        ).get()
    }

    private func addition(_ part: String) throws -> TrackerWorkflowOverlay {
        try TrackerWorkflowOverlay.parse(TrackerWorkflowDocument.extendsMark + "\n" + part + "\n").get()
    }

    private typealias Row = TrackerRepositories.Row

    func testBothKindsOfFileReadTheList() throws {
        for heading in ["# Репозитории", "# repositories", "# Код {repositories}"] {
            let part = heading + "\n\nWords for people.\n\n- ../api {main: develop}\n- `~/work/site/` {main: feature/x}\n"
            let file = try full(part)
            XCTAssertEqual(
                file.repositories,
                TrackerRepositories(
                    rows: [
                        Row(line: 10, path: "../api", main: "develop"),
                        Row(line: 11, path: "~/work/site", main: "feature/x"),
                    ], line: 6), heading)
            XCTAssertEqual(file.warnings, [], heading)
            let over = try addition(part)
            XCTAssertEqual(over.repositories?.rows.map(\.line), [6, 7], heading)
            XCTAssertEqual(over.warnings, [], heading)
        }
        XCTAssertNil(try full("").repositories)
    }

    /// A cycle's tag stands above the name; what follows the list is read on.
    func testTheListEndsAtTheNextHeading() throws {
        let cycle = try TrackerWorkflow.parse("# Repositories {task}\n\n## Do {id: do, gate}\nDo it.\n").get()
        XCTAssertNil(cycle.repositories)
        XCTAssertEqual(cycle.cycles[.task]?.stages.map(\.id), ["do"])

        let file = try full("# Repositories\n- ../api {main: develop}\n# Sessions {name: tez}\n- ../not {main: one}")
        XCTAssertEqual(file.repositories?.rows.map(\.path), ["../api"])
        XCTAssertEqual(file.sessions?.name, "tez")
        XCTAssertEqual(file.cycles[.task]?.stages.map(\.id), ["do"])
        XCTAssertEqual(file.warnings, [])
    }

    func testAnExampleInACodeBlockIsNoRow() throws {
        let file = try full("# Repositories\n```\n- ../no {main: main}\n```\n- ../api {main: develop}")
        XCTAssertEqual(file.repositories?.rows.map(\.path), ["../api"])
    }

    /// A row that does not do stays, with its reason and a warning on its
    /// line: a copy of its repository is refused with it.
    func testARowThatDoesNotDoStaysWithItsReason() throws {
        for row in ["- ../api", "- ../api {main}", "- ../api {main: -x}", "- ../api {main: a..b}", "- {main: develop}"] {
            let file = try full("# Repositories\n\(row)\n- ../site {main: main}")
            XCTAssertEqual(file.repositories?.rows.count, 2, row)
            XCTAssertNotNil(file.repositories?.rows.first?.problem, row)
            XCTAssertNil(file.repositories?.rows.last?.problem, row)
            XCTAssertEqual(file.warnings.map(\.line), [7], row)
            XCTAssertEqual(file.warnings.first?.message, file.repositories?.rows.first?.problem, row)
        }
        let twice = try full("# Repositories\n- ../api {main: develop}\n- ../api/ {main: master}")
        XCTAssertNil(twice.repositories?.rows.first?.problem)
        XCTAssertNotNil(twice.repositories?.rows.last?.problem)
        XCTAssertEqual(try full("# Repositories\n- ../api {main: develop, colour: red}").warnings.map(\.line), [7])
        XCTAssertEqual(try full("# Repositories\nNone yet.").warnings.map(\.line), [6])
    }

    func testTheListEndsAtItsMost() throws {
        let rows = (1...12).map { "- ../r\($0) {main: main}" }.joined(separator: "\n")
        let file = try full("# Repositories\n" + rows)
        XCTAssertEqual(file.repositories?.rows.count, TrackerRepositories.mostRows)
        XCTAssertEqual(file.warnings.map(\.line), [17])
    }

    func testTheSecondHeadingIsIgnored() throws {
        let two = "# Repositories\n- ../api {main: develop}\n# Репозитории\n- ../site {main: main}"
        XCTAssertEqual(try full(two).repositories?.rows.map(\.path), ["../api"])
        XCTAssertEqual(try full(two).warnings.map(\.message), [TrackerRepositories.describedTwice])
        XCTAssertEqual(try addition(two).repositories?.rows.map(\.path), ["../api"])
        XCTAssertEqual(try addition(two).warnings.map(\.message), [TrackerRepositories.describedTwice])
    }

    func testAWrittenFileKeepsTheList() throws {
        for language in AppLanguage.Resolved.allCases {
            let read = try full("# Repositories\n- ../api {main: develop}\n- ~/my work/site {main: main}")
            let back = try TrackerWorkflow.parse(
                TrackerWorkflowMarkdown.render(read, language: language, note: nil)
            ).get()
            XCTAssertEqual(back.repositories?.rows.map(\.path), ["../api", "~/my work/site"])
            XCTAssertEqual(back.repositories?.rows.map(\.main), ["develop", "main"])
            XCTAssertEqual(back.warnings, [])
        }
    }

    func testTheHintNamesTheListToAProjectAlone() {
        for language in AppLanguage.Resolved.allCases {
            let base = TrackerWorkflowStandard.workflow(language)
            for forProject in [true, false] {
                let text = TrackerWorkflowMarkdown.overlayTemplate(over: base, forProject: forProject, language: language)
                XCTAssertEqual(text.contains(language == .ru ? "# Репозитории" : "# Repositories"), forProject)
            }
        }
    }

    // MARK: Where it is heeded

    private func write(_ text: String, to path: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    private func choice() -> TrackerWorkflowChoice {
        TrackerWorkflowSource(userFile: URL(fileURLWithPath: root + "/user/workflow.md"))
            .choose(project: URL(fileURLWithPath: root), language: .en)
    }

    /// The project's own file alone lists them; the owner's own is every
    /// project's, and is told so.
    func testTheProjectsFileAloneListsThem() throws {
        let mark = TrackerWorkflowDocument.extendsMark + "\n"
        try write(mark + "# Repositories\n- ../mine {main: main}\n", to: root + "/user/workflow.md")
        XCTAssertNil(choice().repositories)
        XCTAssertEqual(choice().files.first { $0.origin == .user }?.warnings.count, 1)

        try write(mark + "# Repositories\n- ../api {main: develop}\n", to: root + "/.saqlume/tracker/workflow.md")
        XCTAssertEqual(choice().origin, .project)
        XCTAssertEqual(choice().repositories?.rows.map(\.path), ["../api"])
        XCTAssertEqual(choice().files.first { $0.origin == .project }?.warnings, [])

        try write(mark + "# Sessions {name: tez}\n", to: root + "/.saqlume/tracker/workflow.md")
        XCTAssertNil(choice().repositories)
    }
}

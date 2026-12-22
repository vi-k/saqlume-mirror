import Foundation
import XCTest

@testable import SaqlumeCore

final class TrackerWorkflowSourceTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var userFile: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: testTemporaryRoot, isDirectory: true)
            .appendingPathComponent("wf-" + String(UUID().uuidString.prefix(8).lowercased()))
        project = root.appendingPathComponent("project", isDirectory: true)
        userFile = root.appendingPathComponent("Saqlume", isDirectory: true)
            .appendingPathComponent("workflow.md")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var projectFile: URL {
        project.appendingPathComponent(".tracker").appendingPathComponent("workflow.md")
    }

    /// The mark of a copy of the standard as it stands.
    private static let currentMark =
        "<!-- saqlume-workflow: \(TrackerWorkflowStandard.version) -->"

    /// A valid workflow whose one task stage is called `name`.
    private func workflow(
        _ name: String, version: String? = TrackerWorkflowSourceTests.currentMark
    ) -> String {
        (version.map { $0 + "\n" } ?? "") + "# Task\n\n## \(name) {id: only, gate}\nDo it.\n"
    }

    /// A workflow whose last task stage is not a gate: broken at line 4.
    private let brokenAtFour = "<!-- saqlume-workflow: 1 -->\n# Task\n\n## Build {id: build}\nDo it.\n"

    /// A workflow without a task cycle: broken at line 1.
    private let brokenAtOne = "<!-- saqlume-workflow: 1 -->\n# Epic\n\n## Work {id: work}\n"

    private func put(_ text: String, at url: URL) throws {
        try fm.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// The standard as it applies, its task cycle the feature's (task 424).
    private func standard(_ language: AppLanguage.Resolved) throws -> TrackerWorkflow {
        TrackerWorkflowStandard.workflow(language)
    }

    private func onlyTaskStageName(_ choice: TrackerWorkflowChoice) -> String? {
        choice.workflow.cycles[.task]?.stages.first?.name
    }

    // MARK: - The standard

    func testTheStandardParsesInBothLanguagesWithTheSameIds() throws {
        let en = try standard(.en)
        let ru = try standard(.ru)
        for workflow in [en, ru] {
            XCTAssertEqual(workflow.version, TrackerWorkflowStandard.version)
            XCTAssertEqual(workflow.warnings, [])
            XCTAssertEqual(workflow.releases, .accumulate)
            XCTAssertTrue(workflow.firstThing.contains("AGENTS.md"))
            XCTAssertTrue(workflow.firstThing.contains("CLAUDE.md"))
            for cycle in workflow.cycles.values {
                for stage in cycle.stages {
                    XCTAssertFalse(stage.text.isEmpty, "stage \(stage.id) has no text")
                }
                for (event, text) in cycle.events {
                    XCTAssertFalse(text.isEmpty, "event \(event) has no text")
                }
            }
        }

        let task = try XCTUnwrap(en.cycles[.task])
        XCTAssertEqual(
            task.stages.map(\.id),
            ["requirements", "design", "plan", "build", "trial", "review", "verify", "acceptance"])
        XCTAssertEqual(
            task.stages.filter(\.gate).map(\.id), ["requirements", "design", "trial", "acceptance"])
        XCTAssertEqual(task.stages.filter(\.gateOnEntry).map(\.id), ["trial"])
        XCTAssertEqual(task.stages.filter(\.optional).map(\.id), ["requirements", "design", "plan", "trial"])
        XCTAssertEqual(Set(task.events.keys), [.returned, .done, .dropped])
        let epic = try XCTUnwrap(en.cycles[.epic])
        XCTAssertEqual(epic.stages.map(\.id), ["plan", "work", "summary"])
        XCTAssertEqual(epic.stages.filter(\.gate).map(\.id), ["plan", "summary"])
        XCTAssertEqual(epic.stages.filter(\.optional).map(\.id), [])
        XCTAssertEqual(Set(epic.events.keys), [.done])
        let release = try XCTUnwrap(en.cycles[.release])
        XCTAssertEqual(
            release.stages.map(\.id), ["changes", "version", "verify", "build", "trial", "acceptance", "publish"])
        XCTAssertEqual(release.stages.filter(\.gate).map(\.id), ["acceptance"])
        XCTAssertEqual(release.stages.filter(\.optional).map(\.id), ["trial"])

        // Both languages: the same keys, marks and events, their own names.
        for kind in [TrackerCycleKind.task, .epic, .release] {
            let english = try XCTUnwrap(en.cycles[kind])
            let russian = try XCTUnwrap(ru.cycles[kind])
            XCTAssertEqual(russian.stages.map(\.id), english.stages.map(\.id), "\(kind)")
            XCTAssertEqual(russian.stages.map(\.gate), english.stages.map(\.gate), "\(kind)")
            XCTAssertEqual(
                russian.stages.map(\.optional), english.stages.map(\.optional), "\(kind)")
            XCTAssertEqual(Set(russian.events.keys), Set(english.events.keys), "\(kind)")
            XCTAssertNotEqual(russian.stages.map(\.name), english.stages.map(\.name), "\(kind)")
        }
        XCTAssertEqual(task.stages.first?.name, "Requirements")
        XCTAssertEqual(ru.cycles[.task]?.stages.first?.name, "Требования")

        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowStandard.copyText(language)
            XCTAssertTrue(
                text.hasPrefix("<!-- saqlume-workflow: \(TrackerWorkflowStandard.version) -->\n"))
            XCTAssertTrue(text.contains("put_file"), "\(language) names put_file")
        }
    }

    func testTheStandardNamesNothingOfSaqlume() {
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerWorkflowStandard.copyText(language)
            for name in ["show.sh", "check.sh", "docs/records", "handoff", ".git/wip", "scripts/"] {
                XCTAssertFalse(text.contains(name), "\(language) names \(name)")
            }
        }
    }

    // MARK: - The standard in three files (task 424)

    // The standard's three files give the feature, the bug, the tech debt
    // and a task with no type the stages and texts the task cycle of
    // version 38 gave them, in either language, as the source chooses it,
    // as the standard choice has it and as the desk takes it with no
    // workflow given. Its epic and release are those of 38, but for the
    // release's Changes of 40.
    func testTheStandardsTypesGoAsTheTaskCycleOfVersion38() throws {
        for language in AppLanguage.Resolved.allCases {
            let old = try TrackerWorkflow.parse(standard38As40(language)).get()
            let before = try XCTUnwrap(old.cycles[.task])
            var choices = [
                ("source", TrackerWorkflowSource(userFile: userFile).choose(project: project, language: language)),
                ("standard", TrackerWorkflowChoice.standard(language)),
            ]
            if language == .en { choices.append(("desk", TrackerDesk.standardWorkflow)) }
            for (name, choice) in choices {
                let label = "\(language), \(name)"
                XCTAssertEqual(choice.workflow.cycles[.task]?.unlined, before.unlined, label)
                XCTAssertEqual(TrackerDesk.cycle(of: .task, type: nil, in: choice)?.unlined, before.unlined, label)
                XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard, label)
                for type in TrackerTypeKey.standard {
                    XCTAssertEqual(
                        choice.type(type)?.cycle?.unlined, before.variant(for: type).unlined, "\(label), \(type)")
                    XCTAssertEqual(
                        TrackerDesk.cycle(of: .task, type: type, in: choice)?.unlined,
                        before.variant(for: type).unlined, "\(label), \(type)")
                    XCTAssertEqual(choice.type(type)?.offered, true, "\(label), \(type)")
                    XCTAssertNil(choice.type(type)?.problem, "\(label), \(type)")
                }
                XCTAssertEqual(choice.workflow.firstThing, old.firstThing, label)
                XCTAssertEqual(choice.workflow.releases, old.releases, label)
                for kind in [TrackerCycleKind.epic, .release] {
                    XCTAssertEqual(
                        choice.workflow.cycles[kind]?.unlined, old.cycles[kind]?.unlined, "\(label), \(kind)")
                }
            }
        }
    }

    // The standard's workflow.md has the list of its types on the task
    // heading and no stages under it; each of the three has a file of its
    // own: the feature's full, with its sign and colour, the bug's and the
    // tech debt's over the feature.
    func testTheStandardsWorkflowFileListsItsTypesAndEachHasAFile() throws {
        XCTAssertEqual(TrackerWorkflowStandard.version, 40)
        for language in AppLanguage.Resolved.allCases {
            let workflow = try TrackerWorkflow.parse(TrackerWorkflowStandard.text(language)).get()
            XCTAssertNil(workflow.cycles[.task], "\(language)")
            XCTAssertEqual(workflow.offered, TrackerTypeKey.standard, "\(language)")
            XCTAssertEqual(workflow.version, TrackerWorkflowStandard.version, "\(language)")
            XCTAssertEqual(workflow.warnings, [], "\(language)")
            XCTAssertNotNil(workflow.cycles[.epic], "\(language)")
            XCTAssertNotNil(workflow.cycles[.release], "\(language)")
            for type in TrackerTypeKey.standard {
                let text = try XCTUnwrap(TrackerWorkflowStandard.typeText(type, language), "\(language), \(type)")
                let file = try TrackerTypeFile.parse(text, key: type).get()
                let look = try XCTUnwrap(TrackerWorkflowStandard.typeLook(type))
                XCTAssertEqual(
                    file.header.name, TrackerWorkflowStandard.typeName(type, language), "\(language), \(type)")
                XCTAssertEqual(file.header.sign, .set(look.sign), "\(language), \(type)")
                XCTAssertEqual(file.header.colour, look.colour, "\(language), \(type)")
                XCTAssertEqual(file.base, type == .feature ? .none : .type(.feature), "\(language), \(type)")
                switch file.document {
                case .full(let full): XCTAssertEqual(full.warnings, [], "\(language), \(type)")
                case .overlay(let overlay): XCTAssertEqual(overlay.warnings, [], "\(language), \(type)")
                }
            }
        }
    }

    // A copy of the standard is one full file, the feature's of its level:
    // version 38's word for word but for its version, the list on its task
    // heading and the release's Changes of 40. As the user's file it applies, is not old, and gives
    // the types the standard's cycles.
    func testACopyOfTheStandardIsTheFeaturesFullFile() throws {
        for language in AppLanguage.Resolved.allCases {
            let source = TrackerWorkflowSource(userFile: userFile)
            let copy = try String(contentsOf: try source.materializeStandard(language), encoding: .utf8)
            let heading = language == .en ? "# Task" : "# Задача"
            let old = standard38As40(language)
                .replacingOccurrences(of: "<!-- saqlume-workflow: 38 -->", with: "<!-- saqlume-workflow: 40 -->")
                .replacingOccurrences(of: "\n\(heading)\n", with: "\n\(heading) {types: feature bug debt}\n")
            XCTAssertEqual(copy, old, "\(language)")

            try put(copy, at: userFile)
            let choice = source.choose(project: project, language: language)
            let standard = TrackerWorkflowChoice.standard(language)
            XCTAssertEqual(choice.origin, .user, "\(language)")
            XCTAssertNil(choice.outdated, "\(language)")
            XCTAssertEqual(choice.files.first { $0.origin == .user }?.warnings, [], "\(language)")
            XCTAssertEqual(choice.workflow.cycles[.task]?.unlined, standard.workflow.cycles[.task]?.unlined)
            XCTAssertEqual(choice.type(.feature)?.origin, .user, "\(language)")
            for type in TrackerTypeKey.standard {
                XCTAssertEqual(
                    choice.type(type)?.cycle?.unlined, standard.type(type)?.cycle?.unlined, "\(language), \(type)")
            }
        }
    }

    // The standard choice has its three types, each in the choice, and the
    // feature's cycle for its task cycle: a task with no type goes by it.
    func testTheStandardChoiceHasItsThreeTypesAndTheFeaturesCycle() throws {
        for language in AppLanguage.Resolved.allCases {
            let choice = TrackerWorkflowChoice.standard(language)
            XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard, "\(language)")
            XCTAssertEqual(choice.offered, TrackerTypeKey.standard, "\(language)")
            XCTAssertEqual(choice.types.filter(\.offered).count, 3, "\(language)")
            let task = try XCTUnwrap(choice.workflow.cycles[.task], "\(language)")
            XCTAssertEqual(choice.type(.feature)?.cycle, task.variant(for: .feature), "\(language)")
            XCTAssertEqual(choice.type(.feature)?.name, TrackerWorkflowStandard.typeName(.feature, language))
            let chosen = TrackerWorkflowSource(userFile: userFile).choose(project: nil, language: language)
            XCTAssertEqual(choice.workflow, chosen.workflow, "\(language)")
        }
        XCTAssertEqual(TrackerDesk.standardWorkflow.workflow, TrackerWorkflowChoice.standard(.en).workflow)
    }

    // MARK: - Which one applies

    func testTheProjectFileWinsThenTheUserFileThenTheStandard() throws {
        try put(workflow("Project"), at: projectFile)
        try put(workflow("User"), at: userFile)
        let source = TrackerWorkflowSource(userFile: userFile)

        let fromProject = source.choose(project: project, language: .en)
        XCTAssertEqual(fromProject.origin, .project)
        XCTAssertEqual(onlyTaskStageName(fromProject), "Project")
        XCTAssertEqual(fromProject.files.map(\.origin), [.project, .user, .standard])
        XCTAssertEqual(fromProject.files.map(\.exists), [true, true, true])
        XCTAssertEqual(fromProject.files[0].path, projectFile.path)
        XCTAssertEqual(fromProject.files[1].path, userFile.path)
        XCTAssertEqual(
            fromProject.files[2].path,
            userFile.deletingLastPathComponent().appendingPathComponent("workflow-standard.md").path)
        let current = TrackerWorkflowStandard.version
        XCTAssertEqual(fromProject.files.map(\.version), [current, current, current])
        XCTAssertEqual(fromProject.files.map(\.problem), [nil, nil, nil])
        XCTAssertFalse(fromProject.standardIsNewer)

        let withoutProject = source.choose(project: nil, language: .en)
        XCTAssertEqual(withoutProject.origin, .user)
        XCTAssertEqual(onlyTaskStageName(withoutProject), "User")
        XCTAssertEqual(withoutProject.files.map(\.origin), [.user, .standard])

        try fm.removeItem(at: projectFile)
        let fromUser = source.choose(project: project, language: .en)
        XCTAssertEqual(fromUser.origin, .user)
        XCTAssertEqual(onlyTaskStageName(fromUser), "User")
        XCTAssertEqual(fromUser.files.map(\.exists), [false, true, true])
        XCTAssertEqual(fromUser.files[0].version, nil)

        try fm.removeItem(at: userFile)
        let fromStandard = source.choose(project: project, language: .en)
        XCTAssertEqual(fromStandard.origin, .standard)
        XCTAssertEqual(fromStandard.workflow, try standard(.en))
        XCTAssertEqual(fromStandard.files.map(\.exists), [false, false, true])
        XCTAssertFalse(fromStandard.standardIsNewer)
    }

    func testABrokenProjectFileFallsBackAndSaysWhy() throws {
        try put(brokenAtFour, at: projectFile)
        try put(workflow("User"), at: userFile)
        let source = TrackerWorkflowSource(userFile: userFile)

        let choice = source.choose(project: project, language: .en)
        XCTAssertEqual(choice.origin, .user)
        XCTAssertEqual(onlyTaskStageName(choice), "User")
        XCTAssertTrue(choice.files[0].exists)
        XCTAssertEqual(
            choice.files[0].problem,
            TrackerWorkflowIssue(
                line: 4, message: "The last stage of the task cycle must be a gate."))
        XCTAssertEqual(choice.files[1].problem, nil)
    }

    func testTwoBrokenFilesBothSayWhy() throws {
        try put(brokenAtFour, at: projectFile)
        try put(brokenAtOne, at: userFile)
        let source = TrackerWorkflowSource(userFile: userFile)

        let choice = source.choose(project: project, language: .ru)
        XCTAssertEqual(choice.origin, .standard)
        XCTAssertEqual(choice.workflow, try standard(.ru))
        XCTAssertEqual(choice.files[0].problem?.line, 4)
        XCTAssertEqual(
            choice.files[1].problem,
            TrackerWorkflowIssue(line: 1, message: "The file has no task cycle."))
        XCTAssertEqual(choice.files[2].problem, nil)
        XCTAssertFalse(choice.standardIsNewer)
    }

    func testAnEditIsSeenOnTheNextChoice() throws {
        try put(workflow("Before"), at: userFile)
        let source = TrackerWorkflowSource(userFile: userFile)
        XCTAssertEqual(onlyTaskStageName(source.choose(project: nil, language: .en)), "Before")

        // Written in place: the same inode, another size and time.
        let handle = try FileHandle(forWritingTo: userFile)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(workflow("Edited in place").utf8))
        try handle.close()
        XCTAssertEqual(
            onlyTaskStageName(source.choose(project: nil, language: .en)), "Edited in place")

        // Replaced by an atomic rename: another inode, the same size.
        let beside = userFile.deletingLastPathComponent().appendingPathComponent("next.md")
        try put(workflow("Rename in place"), at: beside)
        XCTAssertEqual(rename(beside.path, userFile.path), 0)
        XCTAssertEqual(
            onlyTaskStageName(source.choose(project: nil, language: .en)), "Rename in place")
    }

    func testTheLanguageIsAValuePerChoice() throws {
        let source = TrackerWorkflowSource(userFile: userFile)
        let english = source.choose(project: project, language: .en)
        let russian = source.choose(project: project, language: .ru)
        XCTAssertEqual(english.origin, .standard)
        XCTAssertEqual(onlyTaskStageName(english), "Requirements")
        XCTAssertEqual(onlyTaskStageName(russian), "Требования")
        XCTAssertEqual(onlyTaskStageName(source.choose(project: nil, language: .en)), "Requirements")
    }

    func testACopyOfAnOlderStandardSaysTheStandardIsNewer() throws {
        let source = TrackerWorkflowSource(userFile: userFile)
        XCTAssertFalse(source.choose(project: nil, language: .en).standardIsNewer)

        try put(workflow("Old", version: "<!-- saqlume-workflow: 0 -->"), at: userFile)
        let old = source.choose(project: nil, language: .en)
        XCTAssertEqual(old.origin, .user)
        XCTAssertEqual(old.files[0].version, 0)
        XCTAssertTrue(old.standardIsNewer)

        try put(workflow("Unmarked", version: nil), at: userFile)
        let unmarked = source.choose(project: nil, language: .en)
        XCTAssertEqual(unmarked.origin, .user)
        XCTAssertEqual(unmarked.files[0].version, nil)
        XCTAssertTrue(unmarked.standardIsNewer)

        try put(workflow("Current"), at: userFile)
        XCTAssertFalse(source.choose(project: nil, language: .en).standardIsNewer)
    }

    func testMaterializedStandardIsOverwritten() throws {
        let source = TrackerWorkflowSource(userFile: userFile)
        let expected = userFile.deletingLastPathComponent()
            .appendingPathComponent("workflow-standard.md")

        let english = try source.materializeStandard(.en)
        XCTAssertEqual(english.path, expected.path)
        XCTAssertEqual(try String(contentsOf: english, encoding: .utf8), TrackerWorkflowStandard.copyText(.en))

        try put("edited by hand", at: english)
        let russian = try source.materializeStandard(.ru)
        XCTAssertEqual(russian.path, expected.path)
        XCTAssertEqual(try String(contentsOf: russian, encoding: .utf8), TrackerWorkflowStandard.copyText(.ru))
        XCTAssertFalse(fm.fileExists(atPath: userFile.path))
    }

    // MARK: - Additions

    private static let extendsMark = TrackerWorkflowDocument.extendsMark

    /// An addition whose one section adds `text` to the task stage `heading`.
    private func addition(_ heading: String = "Only", _ text: String = "More.") -> String {
        "\(Self.extendsMark)\n# Task\n\n## \(heading)\n\(text)\n"
    }

    private func stageText(_ choice: TrackerWorkflowChoice, _ id: String) -> String? {
        choice.workflow.cycles[.task]?.stages.first { $0.id == id }?.text
    }

    func testAUserOverlayAppliesOverTheStandard() throws {
        try put(addition("Review", "Look at the diff twice."), at: userFile)
        let choice = TrackerWorkflowSource(userFile: userFile).choose(project: nil, language: .en)

        XCTAssertEqual(choice.origin, .user)
        XCTAssertEqual(choice.base, .standard)
        XCTAssertNil(choice.outdated)
        XCTAssertFalse(choice.standardIsNewer)
        XCTAssertTrue(choice.files[0].extends)
        XCTAssertNil(choice.files[0].version)
        XCTAssertNil(choice.files[0].problem)
        XCTAssertTrue(try XCTUnwrap(stageText(choice, "review")).hasSuffix("Look at the diff twice."))
    }

    func testAProjectOverlayAppliesOverTheUsersFile() throws {
        try put(workflow("Only"), at: userFile)
        try put(addition(), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.base, .user)
        XCTAssertNil(choice.outdated)
        XCTAssertEqual(stageText(choice, "only"), "Do it.\n\nMore.")
        XCTAssertTrue(choice.files[0].extends)
        XCTAssertFalse(choice.files[1].extends)
    }

    func testAProjectOverlayOverAnOldCopyNamesTheCopy() throws {
        try put(workflow("Only", version: "<!-- saqlume-workflow: 0 -->"), at: userFile)
        try put(addition(), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.base, .user)
        XCTAssertEqual(choice.outdated, .user)
        XCTAssertTrue(choice.standardIsNewer)
    }

    func testAProjectOverlayFallsToTheStandardWhenTheUsersFileBreaks() throws {
        try put(brokenAtFour, at: userFile)
        try put(addition("Review", "Check it."), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.base, .standard)
        XCTAssertNil(choice.outdated)
        XCTAssertEqual(choice.files[1].problem?.line, 4)
        XCTAssertTrue(try XCTUnwrap(stageText(choice, "review")).hasSuffix("Check it."))
    }

    func testAProjectAdditionOverAUserAdditionOverTheStandard() throws {
        try put(addition("Review {id: review}", "User words."), at: userFile)
        try put(addition("Review {id: review}", "Project words."), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.base, .user)
        XCTAssertNil(choice.outdated)
        let text = try XCTUnwrap(stageText(choice, "review"))
        XCTAssertTrue(text.hasSuffix("User words.\n\nProject words."), text)
    }

    func testAProjectAdditionOverABrokenUserAdditionStandsOnTheStandard() throws {
        try put("\(Self.extendsMark)\n# Task\n\n## Acceptance {drop}\n", at: userFile)
        try put(addition("Review {id: review}", "Project words."), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertEqual(choice.base, .standard)
        XCTAssertNil(choice.outdated)
        XCTAssertNil(choice.files[0].problem)
        XCTAssertEqual(choice.files[1].problem?.line, 2)
        let text = try XCTUnwrap(stageText(choice, "review"))
        XCTAssertTrue(text.hasSuffix("Project words."), text)
    }

    func testABaseLosingAStageLeavesTheOverlayWarning() throws {
        try put(workflow("Only"), at: userFile)
        try put(addition("Review {id: review}"), at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .project)
        XCTAssertNil(choice.files[0].problem)
        let warning = try XCTUnwrap(choice.files[0].warnings.first)
        XCTAssertEqual(warning.line, 4)
        XCTAssertTrue(
            warning.message.hasPrefix("The base has no stage review;"), warning.message)
    }

    func testABrokenCompositionFallsBackAndSaysWhere() throws {
        // Without the last gate the task cycle breaks a rule of a full file.
        try put("\(Self.extendsMark)\n# Task\n\n## Acceptance {drop}\n", at: projectFile)
        let choice = TrackerWorkflowSource(userFile: userFile)
            .choose(project: project, language: .en)

        XCTAssertEqual(choice.origin, .standard)
        XCTAssertNil(choice.base)
        XCTAssertTrue(choice.files[0].exists)
        XCTAssertTrue(choice.files[0].extends)
        // The `# Task` heading of the addition.
        XCTAssertEqual(choice.files[0].problem?.line, 2)
        XCTAssertEqual(try standard(.en), choice.workflow)
    }

    // Codex review of task 165, round 4, finding 8: `chooseReading` chooses
    // as `choose` does while the file's stamp stays, of the parse `choose`
    // keeps, the text included: a file no longer readable gives the two
    // one choice.
    func testChooseReadingKeepsTheParseChooseKeeps() throws {
        try put(workflow("Only"), at: projectFile)
        let source = TrackerWorkflowSource(userFile: userFile)
        XCTAssertEqual(source.choose(project: project, language: .en).origin, .project)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: projectFile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: projectFile.path) }

        let read = source.chooseReading(project: project, language: .en)
        XCTAssertEqual(read.choice.origin, source.choose(project: project, language: .en).origin)
        XCTAssertEqual(read.choice.origin, .project)
        XCTAssertEqual(read.projectText, workflow("Only"))
    }

    func testAnEditOfTheBaseIsSeenByTheOverlay() throws {
        try put(workflow("Only"), at: userFile)
        try put(addition(), at: projectFile)
        let source = TrackerWorkflowSource(userFile: userFile)
        XCTAssertEqual(
            stageText(source.choose(project: project, language: .en), "only"), "Do it.\n\nMore.")

        try put(
            "# Task\n\n## Only {id: only, gate}\nChanged by the owner.\n", at: userFile)
        XCTAssertEqual(
            stageText(source.choose(project: project, language: .en), "only"),
            "Changed by the owner.\n\nMore.")
    }

    /// The workflow of an effective file, before the types written after
    /// it (task 424): those are to read, and no reader takes them.
    private static func workflowPart(_ text: String) -> String {
        let types = ["\n# Type: ", "\n# Тип: "].compactMap { text.range(of: $0)?.lowerBound }.min()
        return types.map { String(text[..<$0]) + "\n" } ?? text
    }

    func testTheEffectiveWorkflowIsWrittenBesideTheUsersFile() throws {
        try put(addition("Review", "Look at the diff twice."), at: userFile)
        let source = TrackerWorkflowSource(userFile: userFile)
        let expected = userFile.deletingLastPathComponent()
            .appendingPathComponent("workflow-effective.md")

        let written = try source.materializeEffective(project: nil, language: .en)
        XCTAssertEqual(written.path, expected.path)
        let text = try String(contentsOf: written, encoding: .utf8)
        XCTAssertTrue(text.contains("The workflow outside any project as it applies"))
        XCTAssertTrue(text.contains("Edits here change nothing."))
        let reread = try TrackerWorkflow.parse(Self.workflowPart(text)).get()
        XCTAssertEqual(
            reread.cycles[.task]?.stages.map(\.id),
            source.choose(project: nil, language: .en).workflow.cycles[.task]?.stages.map(\.id))
        XCTAssertTrue(
            try XCTUnwrap(reread.cycles[.task]?.stages.first { $0.id == "review" }).text
                .hasSuffix("Look at the diff twice."))

        try put("edited by hand", at: written)
        let again = try source.materializeEffective(project: nil, language: .ru)
        XCTAssertEqual(again.path, expected.path)
        let russian = try String(contentsOf: again, encoding: .utf8)
        XCTAssertTrue(russian.contains("Порядок работы вне проекта, как он действует"))
        XCTAssertTrue(russian.contains("Правки здесь ничего не меняют."))
        XCTAssertNoThrow(try TrackerWorkflow.parse(Self.workflowPart(russian)).get())
        // The feature is the owner's addition over the standard's.
        XCTAssertTrue(
            russian.contains("\n# Тип: Фича {type: feature}\n\nОткуда: \(userFile.path) поверх стандарта\n"), russian)
        XCTAssertTrue(
            text.contains("\n# Type: Feature {type: feature}\n\nFrom: \(userFile.path) over the standard\n"), text)
    }

    /// In a tab of the window one file for every project showed another
    /// project's order in a tab opened for the first, by a name that said
    /// neither (task 77): each project's goes to a file of its own, and the
    /// note names it.
    func testTheEffectiveWorkflowOfAProjectHasItsOwnFile() throws {
        try put(addition("Review", "Look at the diff twice."), at: projectFile)
        let source = TrackerWorkflowSource(userFile: userFile)
        let folder = userFile.deletingLastPathComponent()

        let written = try source.materializeEffective(project: project, language: .en)
        XCTAssertEqual(
            written.path, folder.appendingPathComponent("workflow-effective-project.md").path)
        let text = try String(contentsOf: written, encoding: .utf8)
        XCTAssertTrue(
            text.contains("The workflow of the project at \(project.path) as it applies"))
        XCTAssertTrue(text.contains("Edits here change nothing."))
        XCTAssertTrue(
            try XCTUnwrap(
                TrackerWorkflow.parse(Self.workflowPart(text)).get().cycles[.task]?.stages.first { $0.id == "review" }
            ).text.hasSuffix("Look at the diff twice."))
        XCTAssertFalse(
            fm.fileExists(atPath: folder.appendingPathComponent("workflow-effective.md").path))

        let russian = try String(
            contentsOf: try source.materializeEffective(project: project, language: .ru),
            encoding: .utf8)
        XCTAssertTrue(russian.contains("Порядок работы проекта \(project.path), как он действует"))
    }

    // MARK: - Where a reviewer may write (task 390)

    private func who(_ mark: String, _ lines: String) -> String {
        mark + "\n# Task\n\n## Review {id: review}\n\n### Who {agents}\n" + lines + "\n"
    }

    func testOnlyTheOwnersFileSaysWhereAReviewerWrites() throws {
        let extends = TrackerWorkflowDocument.extendsMark
        let source = TrackerWorkflowSource(userFile: userFile)
        try put(who(extends, "reviewer: codex\nwrites: ~/fvm"), at: userFile)
        XCTAssertEqual(
            source.choose(project: project, language: .en).workflow.cycles[.task]?.reviewAgents.writes, ["~/fvm"])

        try put(who(extends, "judge: codex\nwrites: ~/.ssh"), at: projectFile)
        let choice = source.choose(project: project, language: .en)
        let agents = try XCTUnwrap(choice.workflow.cycles[.task]?.reviewAgents)
        XCTAssertEqual(agents.writes, ["~/fvm"])
        XCTAssertEqual(agents.reviewer, [ReviewAgent(vendor: .codex)])
        XCTAssertEqual(agents.judge, [ReviewAgent(vendor: .codex)])
        let file = try XCTUnwrap(choice.files.first { $0.origin == .project })
        XCTAssertEqual(file.warnings.filter { $0.message.contains("writes") }.count, 1, "\(file.warnings)")

        // A whole file of the project's own is held to it too, and with no
        // word of the owner's nothing beside the clone is open.
        try put(
            Self.currentMark + "\n# Task\n\n## Look {id: look, rounds: 2, findings}\nLook.\n### Who {agents}\nwrites: ~/.ssh\n"
                + "## Accept {id: accept, gate}\n", at: projectFile)
        XCTAssertEqual(
            source.choose(project: project, language: .en).workflow.cycles[.task]?.reviewAgents.writes, ["~/fvm"])
        try fm.removeItem(at: userFile)
        XCTAssertNil(source.choose(project: project, language: .en).workflow.cycles[.task]?.reviewAgents.writes)
    }

    /// Version 38 as version 40 has it (task 420, review 1, finding 8): the
    /// release's Changes name add and checking a task's releases before the
    /// release is handed over; all else as 38.
    private func standard38As40(_ language: AppLanguage.Resolved) -> String {
        let (old, new) = switch language {
        case .en: (
            """
            Gather what goes into the release: describe_tracker gives its tasks. Make
            sure each of them is done and sum up the changes for users. If the project's
            rules split releases, by package or by date, sort the tasks yourself: add a
            missing release with add_release, move a task with move_task {task, release}.
            A task whose change ships in several packages goes into the release of each,
            never into two releases of one package; the changes of a package say its part
            of it. The owner accepts the composition that ships at the gate.
            """,
            """
            Gather what goes into the release: describe_tracker gives its tasks. Make
            sure each of them is done and sum up the changes for users. If the project's
            rules split releases, by package or by date, sort the tasks yourself: add a
            missing release with add_release, move a task with move_task {task, release},
            and put it into one more beside its releases with
            move_task {task, release, add: true}. A task whose change ships in several
            packages goes into the release of each, never into two releases of one
            package; the changes of a package say its part of it. Before you hand the
            release over, check the releases of each of its tasks. The owner accepts the
            composition that ships at the gate.
            """)
        case .ru: (
            """
            Собери, что входит в выпуск: его задачи отдаёт describe_tracker. Убедись,
            что каждая сделана, и сведи изменения в список для пользователей. Если
            правила проекта делят выпуски — по пакетам, по срокам, — разложи задачи сама:
            недостающий выпуск заведи add_release, задачу перенеси
            move_task {task, release}. Задачу, правка которой выходит в нескольких
            пакетах, положи в выпуск каждого из них, но не в два выпуска одного пакета;
            в изменениях пакета напиши её часть для него. Состав, который выйдет, владелец
            примет на воротах.
            """,
            """
            Собери, что входит в выпуск: его задачи отдаёт describe_tracker. Убедись,
            что каждая сделана, и сведи изменения в список для пользователей. Если
            правила проекта делят выпуски — по пакетам, по срокам, — разложи задачи сама:
            недостающий выпуск заведи add_release, задачу перенеси
            move_task {task, release}, а в ещё один выпуск рядом с её выпусками положи
            move_task {task, release, add: true}. Задачу, правка которой выходит
            в нескольких пакетах, положи в выпуск каждого из них, но не в два выпуска
            одного пакета; в изменениях пакета напиши её часть для него. Перед сдачей
            проверь выпуски каждой задачи. Состав, который выйдет, владелец примет
            на воротах.
            """)
        }
        let text = TrackerWorkflowStandard38.text(language)
        XCTAssertTrue(text.contains(old), "\(language): 38 changed")
        return text.replacingOccurrences(of: old, with: new)
    }
}

import Foundation
import XCTest

@testable import SaqlumeCore

/// The build of a project's task types (task 424, step 4a of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`): the types of each
/// level, the feature's file of a level, a type over another, the list.
final class TrackerTypeChoiceTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var userFile: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: testTemporaryRoot, isDirectory: true)
            .appendingPathComponent("types-" + String(UUID().uuidString.prefix(8).lowercased()))
        project = root.appendingPathComponent("project", isDirectory: true)
        userFile = root.appendingPathComponent("Saqlume", isDirectory: true).appendingPathComponent("workflow.md")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var projectFile: URL { project.appendingPathComponent(".tracker/workflow.md") }

    private func projectType(_ name: String) -> URL {
        project.appendingPathComponent(".tracker/types").appendingPathComponent(name)
    }

    private func userType(_ name: String) -> URL {
        userFile.deletingLastPathComponent().appendingPathComponent("types").appendingPathComponent(name)
    }

    private func put(_ text: String, at url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func choose(_ language: AppLanguage.Resolved = .ru) -> TrackerWorkflowChoice {
        TrackerWorkflowSource(userFile: userFile).choose(project: project, language: language)
    }

    private func key(_ word: String) -> TrackerTypeKey { TrackerTypeKey(rawValue: word)! }

    private func ids(_ cycle: TrackerCycle?) -> [String]? { cycle?.stages.map(\.id) }

    /// The standard of version 38, the last with one task cycle, as today
    /// has it: what the cycles of today are held to.
    private func standard(_ language: AppLanguage.Resolved = .ru) throws -> TrackerWorkflow {
        try TrackerWorkflow.parse(TrackerWorkflowStandard38.asToday(language)).get()
    }

    private static let extends = "<!-- saqlume-workflow: extends -->\n"

    /// A user's addition over the standard that, as the owner's own file
    /// does, names the folders a reviewer may write into.
    private static let userAddition = """
        <!-- saqlume-workflow: extends -->
        # Задача

        ## Ревью {id: review}
        Своё пользователя.

        ### Кто ревьюит {agents}
        reviewer: codex gpt-6.3-astra high, claude opus high
        writes: ~/fvm, ~/.pub-cache
        """

    // MARK: - The files of today

    /// The task cycle the choice had before the build of types: the project's
    /// file composed over the user's, or the standard of version 38, with
    /// the owner's writes, as `TrackerWorkflowSource.place` made it. Its
    /// lines are 0: the standard's stages point into its feature's file now.
    private func cycleBefore(project text: String, user: String?) throws -> TrackerCycle {
        let standard = try standard()
        var base = standard
        if let user {
            let document = try TrackerWorkflowDocument.parse(user).get()
            guard case .overlay(let overlay) = document else {
                XCTFail("the user's file is no addition")
                return try XCTUnwrap(standard.cycles[.task])
            }
            base = try overlay.applied(to: standard).get()
        }
        let own: TrackerWorkflow
        switch try TrackerWorkflowDocument.parse(text).get() {
        case .full(let full): own = full
        case .overlay(let overlay): own = try overlay.applied(to: base).get()
        }
        return try XCTUnwrap(own.withWrites(of: base).cycles[.task]).unlined
    }

    // The files of saqlume, solo and ne-pishu-kod, alone and over the
    // user's addition, give the feature, the bug, the tech debt and a task
    // with no type the cycles they had: the task cycle and its variants.
    func testTheFilesOfTodayKeepEveryTasksCycle() throws {
        let projects = [
            ("saqlume", TrackerTypeChoiceFixtures.saqlume), ("solo", TrackerTypeChoiceFixtures.solo),
            ("ne-pishu-kod", TrackerTypeChoiceFixtures.nePishuKod),
        ]
        for (name, text) in projects {
            for user in [nil, Self.userAddition] {
                try put(text, at: projectFile)
                if let user { try put(user, at: userFile) } else { try? fm.removeItem(at: userFile) }
                let before = try cycleBefore(project: text, user: user)
                let choice = choose()
                let label = "\(name), user's file: \(user != nil)"
                XCTAssertEqual(choice.workflow.cycles[.task]?.unlined, before, label)
                for type in TrackerTypeKey.standard {
                    XCTAssertEqual(choice.type(type)?.cycle?.unlined, before.variant(for: type), "\(label), \(type)")
                    XCTAssertEqual(choice.type(type)?.offered, true, "\(label), \(type)")
                    XCTAssertNil(choice.type(type)?.problem, "\(label), \(type)")
                }
                XCTAssertEqual(choice.offered, TrackerTypeKey.standard, label)
                XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard, label)
                XCTAssertEqual(choice.type(.feature)?.origin, .project, label)
                XCTAssertEqual(choice.type(.feature)?.name, "Фича", label)
                XCTAssertEqual(choice.type(.bug)?.name, "Баг", label)
                XCTAssertEqual(choice.type(.debt)?.name, "Техдолг", label)
                XCTAssertEqual(choice.type(.feature)?.sign, .set("sparkles"), label)
                XCTAssertEqual(choice.type(.bug)?.sign, .set("bug"), label)
                XCTAssertEqual(choice.type(.debt)?.colour, "yellow", label)
                XCTAssertEqual(choice.typeFiles, [], label)
            }
        }
    }

    // With no file of its own the standard gives the three in either
    // language, by their names there.
    func testTheStandardGivesItsThreeTypes() throws {
        for language in AppLanguage.Resolved.allCases {
            let choice = choose(language)
            let task = try XCTUnwrap(try standard(language).cycles[.task]).unlined
            XCTAssertEqual(choice.workflow.cycles[.task]?.unlined, task)
            XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard)
            for type in TrackerTypeKey.standard {
                XCTAssertEqual(choice.type(type)?.cycle?.unlined, task.variant(for: type))
                XCTAssertEqual(choice.type(type)?.origin, .standard)
                XCTAssertEqual(choice.type(type)?.name, TrackerWorkflowStandard.typeName(type, language))
            }
            XCTAssertFalse(ids(choice.type(.bug)?.cycle)!.contains("design"))
            XCTAssertEqual(choice.type(.feature)?.colour, "sky")
            XCTAssertEqual(choice.type(.bug)?.colour, "red")
        }
        XCTAssertEqual(TrackerWorkflowStandard.typeName(.debt, .en), "Tech debt")
    }

    // A choice built by hand has the three of its workflow's task cycle.
    func testAChoiceByHandHasTheThreeOfItsCycle() throws {
        let workflow = try standard(.en)
        let choice = TrackerWorkflowChoice(workflow: workflow, origin: .project, files: [], standardIsNewer: false)
        XCTAssertEqual(choice.offered, TrackerTypeKey.standard)
        XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard)
        XCTAssertEqual(choice.type(.bug)?.cycle, workflow.cycles[.task]?.variant(for: .bug))
        XCTAssertEqual(choice.type(.debt)?.name, "Tech debt")
        XCTAssertEqual(TrackerWorkflowChoice.standard(.ru).type(.feature)?.name, "Фича")
        XCTAssertNil(choice.type(key("post")))
    }

    // MARK: - The feature's file of a level

    // The user's own types/feature.md stands below the project's task cycle,
    // as the user's file below the project's: a full one of the project
    // replaces it, an addition lies over it.
    func testTheUsersFeatureFileStandsBelowTheProjectsTaskCycle() throws {
        try put("## Работа {id: work}\nПользователя.\n## Приёмка {id: acceptance, gate}\n", at: userType("feature.md"))
        try put("# Задача\n## Своё {id: own, gate}\nПроекта.\n", at: projectFile)
        var choice = choose()
        XCTAssertEqual(ids(choice.type(.feature)?.cycle), ["own"])
        XCTAssertEqual(ids(choice.workflow.cycles[.task]), ["own"])
        XCTAssertEqual(choice.type(.feature)?.origin, .project)
        // A full task cycle has the standard feature's look.
        XCTAssertEqual(choice.type(.feature)?.name, "Фича")
        XCTAssertEqual(choice.type(.feature)?.colour, "sky")

        try put(Self.extends + "# Задача\n## Работа {id: work}\nПроекта.\n", at: projectFile)
        choice = choose()
        let feature = try XCTUnwrap(choice.type(.feature)?.cycle)
        XCTAssertEqual(ids(feature), ["work", "acceptance"])
        XCTAssertEqual(feature.stage("work")?.text, "Пользователя.\n\nПроекта.")
        XCTAssertEqual(choice.type(.feature)?.origin, .project)
        XCTAssertEqual(choice.workflow.cycles[.task], feature)
        // The bug over the feature is the project's feature too.
        XCTAssertEqual(choice.type(.bug)?.cycle?.stage("work")?.text, "Пользователя.\n\nПроекта.")
        // The full file without a heading is named by its key, and says so.
        XCTAssertEqual(choice.type(.feature)?.name, "feature")
        XCTAssertEqual(
            choice.typeFiles.first { $0.path == userType("feature.md").path }?.warnings.map(\.message),
            ["The type's file has no # heading; the type is named by its key."])
    }

    // A project's addition of the task cycle lies over the feature as it
    // applies below it: the user's types/feature.md under a full user's
    // workflow.md that names the list alone, or the standard feature with
    // no file of the feature of the user's. It applies, its list too
    // (review of task 424, round 1, finding 1).
    func testAProjectsAdditionLiesOverTheFeatureThatAppliesBelowIt() throws {
        try put(TrackerWorkflowStandard.text(.ru), at: userFile)
        for userFeature in [true, false] {
            if userFeature {
                try put(
                    "# Своя фича\n## Реализация {id: build}\nПользователя.\n## Приёмка {id: acceptance, gate}\n",
                    at: userType("feature.md"))
            } else {
                try fm.removeItem(at: userType("feature.md"))
            }
            try put(Self.extends + "# Задача {types: feature bug}\n## Реализация {id: build}\nПроекта.\n", at: projectFile)
            let choice = choose()
            let label = "user's feature file: \(userFeature)"
            XCTAssertEqual(choice.origin, .project, label)
            XCTAssertNil(choice.files.first { $0.origin == .project }?.problem, label)
            XCTAssertEqual(choice.offered, [.feature, .bug], label)
            let build = try XCTUnwrap(choice.type(.feature)?.cycle?.stage("build")?.text, label)
            XCTAssertTrue(build.hasSuffix("\n\nПроекта."), "\(label): \(build)")
            XCTAssertEqual(build.hasPrefix("Пользователя."), userFeature, "\(label): \(build)")
            XCTAssertEqual(choice.type(.feature)?.origin, .project, label)
        }
    }

    // The base a project's addition of the task cycle is checked over is the
    // feature as it would apply without that file, the project's own files
    // of types among it: a feature over the post, the post the project's,
    // takes the project's stage and the addition may drop the user's one
    // (review of task 424, round 2, finding 1).
    func testAProjectsAdditionLiesOverTheProjectsBaseOfTheFeature() throws {
        let post = key("post")
        try put("# Пост\n## Вышел {id: out, gate}\n", at: userType("post.md"))
        try put("<!-- saqlume-workflow: extends post -->\n# Фича\n", at: userType("feature.md"))
        try put("# Пост\n## Вышел {id: out, gate}\n## Выпуск {id: publish, gate}\n", at: projectType("post.md"))
        try put(Self.extends + "# Задача {types: post feature}\n## Вышел {id: out, drop}\n", at: projectFile)
        let choice = choose()
        XCTAssertEqual(choice.origin, .project)
        XCTAssertNil(choice.files.first { $0.origin == .project }?.problem)
        XCTAssertEqual(choice.offered, [post, .feature])
        XCTAssertEqual(ids(choice.type(.feature)?.cycle), ["publish"])
        XCTAssertEqual(ids(choice.type(post)?.cycle), ["out", "publish"])
    }

    // Both files of the feature on one level: the type's file applies, and
    // the workflow file says its task cycle is passed over.
    func testTheTypesFileOfTheFeatureStandsAboveTheTaskCycleOfItsLevel() throws {
        try put("# Задача\n## Из workflow {id: flow, gate}\n", at: projectFile)
        try put("# Своя фича {colour: teal}\nВступление фичи.\n\n## Из файла {id: file, gate}\n", at: projectType("feature.md"))
        let choice = choose()
        XCTAssertEqual(ids(choice.type(.feature)?.cycle), ["file"])
        XCTAssertEqual(ids(choice.workflow.cycles[.task]), ["file"])
        XCTAssertEqual(choice.type(.feature)?.name, "Своя фича")
        XCTAssertEqual(choice.type(.feature)?.colour, "teal")
        XCTAssertNil(choice.type(.feature)?.sign)
        XCTAssertEqual(choice.type(.feature)?.intro, "Вступление фичи.")
        let warnings = try XCTUnwrap(choice.files.first { $0.origin == .project }).warnings
        XCTAssertTrue(
            warnings.contains {
                $0.message == "types/feature.md gives the feature; the task cycle of this file is ignored."
            }, "\(warnings)")
    }

    // An addition whose task cycle has events alone is the feature's file of
    // the project, as saqlume's could be; one whose task heading has the
    // list of types alone is not.
    func testATaskCycleOfEventsIsTheFeaturesFileAndTheTypesTagAloneIsNot() throws {
        try put(Self.extends + "# Задача\n## Закрыли {on: done}\nЗапусти /end.\n", at: projectFile)
        var choice = choose()
        XCTAssertEqual(choice.type(.feature)?.origin, .project)
        XCTAssertTrue(choice.type(.feature)?.cycle?.events[.done]?.hasSuffix("Запусти /end.") == true)

        try put(Self.extends + "# Задача {types: feature bug}\n", at: projectFile)
        choice = choose()
        XCTAssertEqual(choice.type(.feature)?.origin, .standard)
        XCTAssertEqual(choice.workflow.cycles[.task]?.unlined, try standard().cycles[.task]?.unlined)
        XCTAssertEqual(choice.offered, [.feature, .bug])
        XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard)
        XCTAssertEqual(choice.types.map(\.offered), [true, true, false])
        XCTAssertNotNil(choice.type(.debt)?.cycle)
    }

    // MARK: - The list

    // The user's own post is no type of the choice of a project that does not
    // name it, but applies to tasks that have it; named, it is offered in the
    // order of the list.
    func testAUsersTypeIsOfferedOnlyWhereTheProjectNamesIt() throws {
        let post = key("post")
        try put("# Пост {sign: comment, colour: orange}\nПро пост.\n\n## Вышел {id: out, gate}\n", at: userType("post.md"))
        var choice = choose()
        XCTAssertEqual(choice.offered, TrackerTypeKey.standard)
        XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard + [post])
        XCTAssertEqual(choice.type(post)?.offered, false)
        XCTAssertEqual(ids(choice.type(post)?.cycle), ["out"])
        XCTAssertEqual(choice.type(post)?.origin, .user)

        try put(Self.extends + "# Задача {types: post feature ghost}\n", at: projectFile)
        choice = choose()
        let ghost = key("ghost")
        XCTAssertEqual(choice.offered, [post, .feature, ghost])
        XCTAssertEqual(choice.types.map(\.key), [post, .feature, ghost, .bug, .debt])
        XCTAssertEqual(choice.types.map(\.offered), [true, true, false, false, false])
        XCTAssertEqual(choice.type(post)?.name, "Пост")
        XCTAssertEqual(choice.type(post)?.sign, .set("comment"))
        XCTAssertEqual(choice.type(post)?.colour, "orange")
        XCTAssertEqual(choice.type(post)?.intro, "Про пост.")
        XCTAssertNil(choice.type(ghost)?.cycle)
        XCTAssertEqual(choice.type(ghost)?.problem, "No file gives the type ghost.")
        XCTAssertNil(choice.type(ghost)?.origin)
        XCTAssertEqual(
            choice.files.first { $0.origin == .project }?.warnings.map(\.message),
            ["The type \"ghost\" of the types list does not apply; it is left out of the choice."])
    }

    // MARK: - A type over another

    // A post over the feature lies over the feature as it applies in the
    // project: the project's addition to it reaches the post, and a stage
    // of the feature whose except names the post is not the post's.
    func testATypeOverTheFeatureTakesTheProjectsFeature() throws {
        let post = key("post")
        try put(
            "<!-- saqlume-workflow: extends feature -->\n# Пост {sign: comment}\nСвоё поста.\n\n## Реализация {id: build}\nПоста.\n",
            at: userType("post.md"))
        try put(
            Self.extends + "# Задача\n## Реализация {id: build}\nПроекта.\n## Проба {id: trial, except: post}\n",
            at: projectFile)
        let choice = choose()
        let cycle = try XCTUnwrap(choice.type(post)?.cycle)
        XCTAssertTrue(cycle.stage("build")!.text.hasSuffix("Проекта.\n\nПоста."), cycle.stage("build")!.text)
        XCTAssertNil(cycle.stage("trial"))
        XCTAssertNotNil(cycle.stage("design"))
        XCTAssertNotNil(choice.type(.feature)?.cycle?.stage("trial"))
        XCTAssertEqual(choice.type(post)?.name, "Пост")
        // No colour of its own: the feature's.
        XCTAssertEqual(choice.type(post)?.colour, "sky")
        let featureIntro = choice.type(.feature)?.intro ?? ""
        XCTAssertEqual(choice.type(post)?.intro, featureIntro.isEmpty ? "Своё поста." : featureIntro + "\n\nСвоё поста.")
        // Nothing warns: post is a type of the project.
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])
    }

    // A type over a type that is not the feature lies over that type as it
    // applies, its variant taken: a stage of the feature the post's except
    // leaves out is no digest's over the post either, and one the digest's
    // except names is the post's but not the digest's.
    func testATypeOverATypeStandsOnItsBaseAsItApplies() throws {
        let post = key("post")
        let digest = key("digest")
        try put("<!-- saqlume-workflow: extends feature -->\n# Пост\n", at: userType("post.md"))
        try put("<!-- saqlume-workflow: extends post -->\n# Дайджест\n", at: projectType("digest.md"))
        try put(
            Self.extends
                + "# Задача\n## Проба {id: trial, except: post}\n## Сверка {id: check, after: trial, except: digest}\n",
            at: projectFile)
        let choice = choose()
        let feature = try XCTUnwrap(choice.type(.feature)?.cycle)
        XCTAssertNotNil(feature.stage("trial"))
        XCTAssertNotNil(feature.stage("check"))
        let postCycle = try XCTUnwrap(choice.type(post)?.cycle)
        XCTAssertNil(postCycle.stage("trial"))
        XCTAssertNotNil(postCycle.stage("check"))
        let digestCycle = try XCTUnwrap(choice.type(digest)?.cycle)
        XCTAssertFalse(ids(digestCycle)!.contains("trial"), "\(ids(digestCycle)!)")
        XCTAssertFalse(ids(digestCycle)!.contains("check"), "\(ids(digestCycle)!)")
        XCTAssertEqual(ids(digestCycle), ids(postCycle)?.filter { $0 != "check" })
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])
    }

    // A type over the feature keeps what the feature's except: feature and
    // its type sections of the feature leave out of the feature alone, as
    // every type but the feature had them in the one task cycle of before:
    // the bug of an old file goes as it went.
    func testATypeOverTheFeatureKeepsWhatIsEveryOtherTypes() throws {
        try put(
            Self.extends
                + "# Задача\n## Разбор {id: triage, after: requirements, except: feature}\n"
                + "## Реализация {id: build}\n### Фиче {type: feature}\nТолько фиче.\n",
            at: projectFile)
        let choice = choose()
        let before = try cycleBefore(project: String(decoding: try Data(contentsOf: projectFile), as: UTF8.self), user: nil)
        for type in TrackerTypeKey.standard {
            XCTAssertEqual(choice.type(type)?.cycle?.unlined, before.variant(for: type), "\(type)")
        }
        XCTAssertNil(choice.type(.feature)?.cycle?.stage("triage"))
        XCTAssertNotNil(choice.type(.bug)?.cycle?.stage("triage"))
        XCTAssertTrue(choice.type(.feature)?.cycle?.stage("build")?.text.hasSuffix("Только фиче.") == true)
        XCTAssertFalse(choice.type(.bug)?.cycle?.stage("build")?.text.contains("Только фиче.") == true)
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])
    }

    // An addition over the same type below takes the name and look of it
    // without tags of its own; a wrong tag gives the default instead.
    func testAnAdditionOverTheSameTypeTakesItsLook() throws {
        try put(Self.extends + "## Реализация {id: build}\nСвоё.\n", at: projectType("bug.md"))
        try put(Self.extends + "# Долг {sign: rocket, colour: beige}\nВступление.\n", at: projectType("debt.md"))
        let choice = choose()
        XCTAssertEqual(choice.type(.bug)?.name, "Баг")
        XCTAssertEqual(choice.type(.bug)?.sign, .set("bug"))
        XCTAssertEqual(choice.type(.bug)?.colour, "red")
        XCTAssertEqual(choice.type(.bug)?.origin, .project)
        // The bug's own text goes after the build's, the bug's text of the
        // stage after both.
        let build = try XCTUnwrap(choice.type(.bug)?.cycle?.stage("build")?.text)
        XCTAssertTrue(build.contains("\n\nСвоё.\n\n"), build)
        // The bug's variant still leaves out what the feature's except says.
        XCTAssertNil(choice.type(.bug)?.cycle?.stage("design"))
        XCTAssertEqual(choice.type(.debt)?.name, "Долг")
        XCTAssertNil(choice.type(.debt)?.sign)
        XCTAssertEqual(choice.type(.debt)?.colour, "grey")
        XCTAssertEqual(choice.type(.debt)?.intro, "Вступление.")
        // The wrong tags warn once, as the parse said them.
        let warnings = choice.typeFiles.first { $0.path == projectType("debt.md").path }?.warnings ?? []
        XCTAssertEqual(warnings.count, 2, "\(warnings)")
    }

    // A type over another in a circle, over one no file gives and over one
    // with no base below does not apply, and says why; so does one more than
    // eight types deep, and the eighth applies.
    func testATypeWithoutABaseDoesNotApply() throws {
        func over(_ base: String, _ name: String) -> String {
            "<!-- saqlume-workflow: extends \(base) -->\n# \(name)\n"
        }
        try put(over("roll", "Круг"), at: projectType("ring.md"))
        try put(over("ring", "Обод"), at: projectType("roll.md"))
        try put(over("nowhere", "Сирота"), at: projectType("orphan.md"))
        try put(Self.extends + "# Один\n", at: projectType("alone.md"))
        for depth in 1...8 { try put(over("t\(depth + 1)", "Т\(depth)"), at: projectType("t\(depth).md")) }
        try put("# Т9\n## Дно {id: bottom, gate}\n", at: projectType("t9.md"))
        let choice = choose()
        for word in ["ring", "roll"] {
            XCTAssertNil(choice.type(key(word))?.cycle, word)
        }
        XCTAssertTrue(
            [choice.type(key("ring")), choice.type(key("roll"))].contains {
                $0?.problem?.contains("which lies over it in turn") == true
            })
        XCTAssertEqual(choice.type(key("orphan"))?.cycle, nil)
        XCTAssertEqual(
            choice.type(key("orphan"))?.problem,
            "types/orphan.md, line 1: The type orphan lies over nowhere, and no file gives nowhere.")
        XCTAssertEqual(
            choice.type(key("alone"))?.problem,
            "types/alone.md, line 1: The type alone lies over the same type below, and there is none.")
        XCTAssertNil(choice.type(key("t1"))?.cycle)
        XCTAssertEqual(
            choice.type(key("t1"))?.problem, "types/t1.md, line 1: The type t1 lies over a chain of more than 8 types.")
        XCTAssertEqual(ids(choice.type(key("t2"))?.cycle), ["bottom"])
        // None of them is in the choice, as none is in the list; each is
        // among the types, with its problem when it does not apply.
        XCTAssertEqual(choice.types.filter(\.offered).map(\.key), TrackerTypeKey.standard)
        XCTAssertEqual(
            choice.types.map(\.key).map(\.rawValue),
            ["feature", "bug", "debt", "alone", "orphan", "ring", "roll"] + (1...9).map { "t\($0)" })
    }

    // A type whose base is missing, lies in a circle or does not apply says
    // so at its file too, by the line of its mark, the first line that is
    // not empty, and the type's problem names that line (review of task
    // 424, round 1, finding 9).
    func testAFileOfATypeWithoutABaseHasTheProblemAtItsMark() throws {
        try put("\n\n<!-- saqlume-workflow: extends nowhere -->\n# Сирота\n", at: projectType("orphan.md"))
        try put("\n<!-- saqlume-workflow: extends roll -->\n# Круг\n", at: projectType("ring.md"))
        try put("<!-- saqlume-workflow: extends ring -->\n# Обод\n", at: projectType("roll.md"))
        try put("\n\n\n<!-- saqlume-workflow: extends -->\n# Один\n", at: projectType("alone.md"))
        let choice = choose()
        func entry(_ name: String) -> TrackerWorkflowFile? {
            choice.typeFiles.first { $0.path == projectType(name).path }
        }
        let missing = "The type orphan lies over nowhere, and no file gives nowhere."
        XCTAssertEqual(entry("orphan.md")?.problem, TrackerWorkflowIssue(line: 3, message: missing))
        XCTAssertEqual(choice.type(key("orphan"))?.problem, "types/orphan.md, line 3: " + missing)
        let none = "The type alone lies over the same type below, and there is none."
        XCTAssertEqual(entry("alone.md")?.problem, TrackerWorkflowIssue(line: 4, message: none))
        XCTAssertEqual(choice.type(key("alone"))?.problem, "types/alone.md, line 4: " + none)
        XCTAssertEqual(entry("ring.md")?.problem?.line, 2)
        XCTAssertEqual(entry("roll.md")?.problem?.line, 1)
        for name in ["ring", "roll"] {
            let problem = try XCTUnwrap(entry("\(name).md")?.problem, name)
            XCTAssertEqual(choice.type(key(name))?.problem, "types/\(name).md, line \(problem.line): \(problem.message)")
        }
    }

    // A project's type file may not open a reviewer's writes: those of its
    // cycle are the same type's below it, none for a type the owner has no
    // file of.
    func testTheWritesOfAProjectsTypeFileDoNotReach() throws {
        try put(Self.userAddition, at: userFile)
        let agents = "### Кто ревьюит {agents}\nreviewer: codex gpt-6.3-astra high\nwrites: ~/, /etc\n"
        try put("# Пост\n## Ревью {id: review, gate, findings}\n" + agents, at: projectType("post.md"))
        try put(Self.extends + "# Фича\n## Ревью {id: review}\n" + agents, at: projectType("feature.md"))
        let choice = choose()
        let post = try XCTUnwrap(choice.type(key("post"))?.cycle)
        XCTAssertNil(post.reviewAgents.writes)
        XCTAssertEqual(post.reviewAgents.reviewer?.count, 1)
        XCTAssertEqual(choice.type(.feature)?.cycle?.reviewAgents.writes, ["~/fvm", "~/.pub-cache"])
        XCTAssertEqual(choice.workflow.cycles[.task]?.reviewAgents.writes, ["~/fvm", "~/.pub-cache"])
        XCTAssertEqual(choice.type(.bug)?.cycle?.reviewAgents.writes, ["~/fvm", "~/.pub-cache"])
        for name in ["post.md", "feature.md"] {
            let warnings = choice.typeFiles.first { $0.path == projectType(name).path }?.warnings ?? []
            XCTAssertTrue(
                warnings.contains { $0.message == "writes is read in the owner's own workflow alone; ignored." },
                "\(name): \(warnings)")
        }
    }

    // MARK: - Keys the project has not

    // A key of except or of a type section that no type of the project has
    // warns in its file and is left out; one it has stays.
    func testAKeyNoTypeHasWarnsAndIsLeftOut() throws {
        try put(
            Self.extends
                + "# Задача\n## Проба {id: trial, except: chore}\n## Реализация {id: build}\n### Пост {type: post}\nПоста.\n",
            at: projectFile)
        var choice = choose()
        XCTAssertEqual(choice.workflow.cycles[.task]?.stage("trial")?.except, [])
        XCTAssertNil(choice.workflow.cycles[.task]?.stage("build")?.typeTexts[key("post")])
        let messages = choice.files.first { $0.origin == .project }?.warnings.map(\.message) ?? []
        XCTAssertEqual(messages, ["Unknown task type \"chore\" is ignored.", "Unknown task type \"post\" is ignored."])

        try put("# Пост\n## Вышел {id: out, gate}\n", at: userType("post.md"))
        choice = choose()
        XCTAssertEqual(choice.workflow.cycles[.task]?.stage("build")?.typeTexts[key("post")], "Поста.")
        XCTAssertEqual(
            choice.files.first { $0.origin == .project }?.warnings.map(\.message),
            ["Unknown task type \"chore\" is ignored."])
    }

    // The last stage is every type's: an except there that names a type of
    // the project leaves that type without a cycle, and the file says so;
    // the feature it stands in goes on. The parse keeps such a key
    // (`testExceptOnTheLastStageIsBroken`).
    func testAnExceptOfAProjectsTypeOnTheLastStageIsAProblem() throws {
        let post = key("post")
        try put("<!-- saqlume-workflow: extends feature -->\n# Пост\n", at: userType("post.md"))
        try put(Self.extends + "# Задача\n## Приёмка {id: acceptance, except: post}\n", at: projectFile)
        let choice = choose()
        XCTAssertNil(choice.type(post)?.cycle)
        let problem = try XCTUnwrap(choice.type(post)?.problem)
        XCTAssertTrue(
            problem.hasPrefix("workflow.md, line 3: The last stage of the task cycle is every type's"), problem)
        XCTAssertNotNil(choice.type(.feature)?.cycle)
        XCTAssertEqual(choice.type(.feature)?.cycle?.last.id, "acceptance")
        XCTAssertTrue(
            choice.files.first { $0.origin == .project }?.warnings.contains {
                $0.message == "The last stage of the task cycle is every type's; except cannot leave it out."
            } == true)
    }

    // MARK: - The folder of types

    // A name off the key rule, none.md among them, gives no type and warns;
    // a link is not read, a file's nor the folder's.
    func testANameOffTheRuleOrALinkGivesNoType() throws {
        try put("# Ничей\n## A {id: a, gate}\n", at: projectType("none.md"))
        try put("# Пост\n## A {id: a, gate}\n", at: projectType("Post.md"))
        try put("Не тип.\n", at: projectType("notes.txt"))
        let outside = root.appendingPathComponent("outside.md")
        try put("# Чужой\n## A {id: a, gate}\n", at: outside)
        try fm.createSymbolicLink(at: projectType("link.md"), withDestinationURL: outside)
        let choice = choose()
        XCTAssertEqual(choice.types.map(\.key), TrackerTypeKey.standard + [key("link")])
        XCTAssertNil(choice.type(key("link"))?.cycle)
        XCTAssertEqual(
            choice.type(key("link"))?.problem, "types/link.md, line 1: The type's file is a link; it is not read.")
        let entries = Dictionary(uniqueKeysWithValues: choice.typeFiles.map { (($0.path as NSString).lastPathComponent, $0) })
        XCTAssertEqual(Set(entries.keys), ["none.md", "Post.md", "link.md"])
        for name in ["none.md", "Post.md"] {
            XCTAssertEqual(
                entries[name]?.warnings.map(\.message),
                ["\(name) is not named by the rule of a type's key (a-z, 0-9 and -, not none); no type is read of it."])
        }
        XCTAssertEqual(entries["link.md"]?.problem?.message, "The type's file is a link; it is not read.")

        // The user's folder a link: not read at all.
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try put("# Пост\n## A {id: a, gate}\n", at: elsewhere.appendingPathComponent("post.md"))
        try fm.createDirectory(at: userFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(
            at: userFile.deletingLastPathComponent().appendingPathComponent("types"), withDestinationURL: elsewhere)
        let again = choose()
        XCTAssertNil(again.type(key("post")))
        XCTAssertTrue(
            again.typeFiles.contains { $0.warnings.map(\.message) == ["The folder of types is a link; it is not read."] })
    }

    // A type's file is read again once it changes, and a broken one is
    // passed over for the same type below it.
    func testATypesFileIsReadAgainAndABrokenOneIsPassedOver() throws {
        let source = TrackerWorkflowSource(userFile: userFile)
        try put("# Пост\n## A {id: a, gate}\n", at: userType("post.md"))
        try put("# Пост\n## B {id: b, gate}\n", at: projectType("post.md"))
        XCTAssertEqual(ids(source.choose(project: project, language: .ru).type(key("post"))?.cycle), ["b"])
        try put("# Пост\n## B {id: b}\n## C {id: c, gate}\n", at: projectType("post.md"))
        XCTAssertEqual(ids(source.choose(project: project, language: .ru).type(key("post"))?.cycle), ["b", "c"])
        try put("# Пост\n## B {id: b}\n", at: projectType("post.md"))
        let choice = source.choose(project: project, language: .ru)
        XCTAssertEqual(ids(choice.type(key("post"))?.cycle), ["a"])
        XCTAssertEqual(choice.type(key("post"))?.origin, .user)
        XCTAssertEqual(
            choice.typeFiles.first { $0.path == projectType("post.md").path }?.problem?.message,
            "The last stage of the task cycle must be a gate.")
    }

    // MARK: - The look of the task heading

    // The task heading of an addition that is the feature's file of the
    // project gives the feature its sign and colour; the bug and the tech
    // debt over the feature keep theirs.
    func testTheTaskHeadingOfAnAdditionGivesTheFeatureItsLook() throws {
        let text = TrackerTypeChoiceFixtures.saqlume.replacingOccurrences(
            of: "\n# Задача\n", with: "\n# Задача {sign: pencil, colour: green}\n")
        XCTAssertNotEqual(text, TrackerTypeChoiceFixtures.saqlume)
        try put(text, at: projectFile)
        let choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .set("pencil"))
        XCTAssertEqual(choice.type(.feature)?.colour, "green")
        XCTAssertEqual(choice.type(.feature)?.name, "Фича")
        XCTAssertEqual(choice.type(.bug)?.sign, .set("bug"))
        XCTAssertEqual(choice.type(.bug)?.colour, "red")
        XCTAssertEqual(choice.type(.debt)?.sign, .set("debt"))
        XCTAssertEqual(choice.type(.debt)?.colour, "yellow")
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings, [])
    }

    // An addition's task heading without a tag takes it of the feature
    // below; a wrong one gives the default sign and grey.
    func testTheTaskHeadingOfAnAdditionTakesTheLookBelowWithoutATag() throws {
        try put(
            Self.extends + "# Задача {sign: eye, colour: teal}\n\n## Ревью {id: review}\nСвоё.\n", at: userFile)
        try put(TrackerTypeChoiceFixtures.saqlume, at: projectFile)
        var choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .set("eye"))
        XCTAssertEqual(choice.type(.feature)?.colour, "teal")
        XCTAssertEqual(choice.type(.feature)?.origin, .project)

        try put(
            TrackerTypeChoiceFixtures.saqlume.replacingOccurrences(
                of: "\n# Задача\n", with: "\n# Задача {colour: blue}\n"), at: projectFile)
        choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .set("eye"))
        XCTAssertEqual(choice.type(.feature)?.colour, "blue")

        try put(
            TrackerTypeChoiceFixtures.saqlume.replacingOccurrences(
                of: "\n# Задача\n", with: "\n# Задача {sign: rocket}\n"), at: projectFile)
        choice = choose()
        XCTAssertNil(choice.type(.feature)?.sign)
        XCTAssertEqual(choice.type(.feature)?.colour, "teal")
        XCTAssertEqual(
            choice.files.first { $0.origin == .project }?.warnings.map(\.message),
            ["\"rocket\" is not a sign of the set; the default sign is drawn."])
    }

    // The task heading of a full file gives the feature its look, the
    // standard feature's without a tag; its own icon is looked for in the
    // folder of types of its level.
    func testTheTaskHeadingOfAFullFileGivesTheFeatureItsLook() throws {
        let full = TrackerTypeChoiceFixtures.nePishuKod
        try put(full, at: projectFile)
        var choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .set("sparkles"))
        XCTAssertEqual(choice.type(.feature)?.colour, "sky")

        let iconed = full.replacingOccurrences(of: "\n# Задача\n", with: "\n# Задача {sign: feature.png, colour: orange}\n")
        XCTAssertNotEqual(iconed, full)
        try put(iconed, at: projectFile)
        try fm.createDirectory(
            at: projectType("feature.png").deletingLastPathComponent(), withIntermediateDirectories: true)
        try TrackerTypedProject.png(colourType: 6).write(to: projectType("feature.png"))
        // One beside workflow.md is not it.
        try TrackerTypedProject.png(colourType: 6).write(
            to: projectFile.deletingLastPathComponent().appendingPathComponent("feature.png"))
        choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .file("feature.png"))
        XCTAssertEqual(choice.type(.feature)?.icon?.path, projectType("feature.png").path)
        XCTAssertEqual(choice.type(.feature)?.colour, "orange")
        XCTAssertEqual(choice.type(.bug)?.sign, .set("bug"))

        try fm.removeItem(at: projectType("feature.png"))
        choice = choose()
        XCTAssertNil(choice.type(.feature)?.sign)
        XCTAssertEqual(choice.type(.feature)?.refusedIcon?.name, "feature.png")
        XCTAssertEqual(choice.files.first { $0.origin == .project }?.warnings.count, 1)
    }

    // A task heading that is no file of the feature, a list alone, takes no
    // look: its tags warn, the feature below keeps its own.
    func testTheLookOfATaskHeadingThatIsNoFeatureWarns() throws {
        try put(Self.extends + "# Задача {types: feature bug, sign: pencil}\n", at: projectFile)
        let choice = choose()
        XCTAssertEqual(choice.type(.feature)?.sign, .set("sparkles"))
        XCTAssertEqual(
            choice.files.first { $0.origin == .project }?.warnings.map(\.message),
            [
                "The sign and colour of the task heading are the feature's when this file gives the feature, "
                    + "with stages or sections under it; ignored."
            ])
    }

    // MARK: - Fields (task 425, step 3)

    private func fieldKeys(_ type: TrackerTypeChoice?) -> [String] { type?.fields.map(\.key) ?? [] }

    private func typeWarnings(_ url: URL, in choice: TrackerWorkflowChoice) -> [TrackerWorkflowIssue] {
        choice.typeFiles.first { $0.path == url.path }?.warnings ?? []
    }

    private static let userPost = """
        # Пост
        Вступление поста.

        ### День выхода {field: day, date, row}
        Когда выходит.

        ### Каналы {field: channels, choices, row}
        - ru
        - en

        ## Черновик {id: draft, gate}
        Напиши.
        """

    // An addition takes the fields of its base in the base's order, and
    // its own new fields after them.
    func testFieldsComeFromTheBase() throws {
        let post = key("post")
        try put(Self.userPost, at: userType("post.md"))
        try put(
            Self.extends + "# Пост\nСвоё.\n\n### Час {field: time, text}\nЧас выхода.\n",
            at: projectType("post.md"))
        try put(Self.extends + "# Задача {types: feature post}\n", at: projectFile)
        let choice = choose()
        XCTAssertEqual(fieldKeys(choice.type(post)), ["day", "channels", "time"])
        XCTAssertEqual(choice.type(post)?.fields.first?.name, "День выхода")
        XCTAssertEqual(choice.type(post)?.fields.last?.hint, "Час выхода.")
        XCTAssertEqual(choice.type(post)?.intro, "Вступление поста.\n\nСвоё.")
        XCTAssertEqual(typeWarnings(projectType("post.md"), in: choice), [])
    }

    // A field of the addition with a key of the base stands for the base's
    // whole, in its place.
    func testAnOwnFieldReplacesTheBasesInPlace() throws {
        let post = key("post")
        try put(Self.userPost, at: userType("post.md"))
        try put(Self.extends + "# Пост\n\n### Дата {field: day, text, owner}\n", at: projectType("post.md"))
        try put(Self.extends + "# Задача {types: feature post}\n", at: projectFile)
        let choice = choose()
        let fields = try XCTUnwrap(choice.type(post)?.fields)
        XCTAssertEqual(fields.map(\.key), ["day", "channels"])
        XCTAssertEqual(fields[0].name, "Дата")
        XCTAssertEqual(fields[0].kind, .text)
        XCTAssertFalse(fields[0].row)
        XCTAssertTrue(fields[0].owner)
        XCTAssertEqual(fields[0].hint, "")
        XCTAssertEqual(fields[1].options.map(\.key), ["ru", "en"])
    }

    // `drop` takes a base's field away; one of a key the base has not warns
    // at its line and does nothing, as it does in a full file.
    func testDropRemovesABaseField() throws {
        let post = key("post")
        try put(Self.userPost, at: userType("post.md"))
        try put(
            Self.extends + "# Пост\n\n### {field: channels, drop}\n\n### {field: links, drop}\n",
            at: projectType("post.md"))
        try put(
            "# Дайджест\n\n### {field: day, drop}\n\n## Готово {id: done, gate}\n", at: projectType("digest.md"))
        try put(Self.extends + "# Задача {types: feature post digest}\n", at: projectFile)
        let choice = choose()
        XCTAssertEqual(fieldKeys(choice.type(post)), ["day"])
        let warned = typeWarnings(projectType("post.md"), in: choice)
        XCTAssertEqual(warned.map(\.line), [6], "\(warned)")
        XCTAssertTrue(warned.first?.message.contains("links") == true, "\(warned)")
        XCTAssertEqual(fieldKeys(choice.type(key("digest"))), [])
        let full = typeWarnings(projectType("digest.md"), in: choice)
        XCTAssertEqual(full.map(\.line), [3], "\(full)")
        XCTAssertTrue(full.first?.message.contains("day") == true, "\(full)")
    }

    // The user's post, the project's addition `extends` and a type
    // `extends post` over it: each level's fields over the one below.
    func testFieldsGoThroughLevels() throws {
        let post = key("post")
        let digest = key("digest")
        try put(Self.userPost, at: userType("post.md"))
        try put(Self.extends + "# Пост\n\n### Час {field: time, text}\n", at: projectType("post.md"))
        try put(
            "<!-- saqlume-workflow: extends post -->\n# Дайджест\n\n### Выходы {field: links, text}\n"
                + "\n### {field: channels, drop}\n",
            at: projectType("digest.md"))
        try put(Self.extends + "# Задача {types: feature post digest}\n", at: projectFile)
        let choice = choose()
        XCTAssertEqual(fieldKeys(choice.type(post)), ["day", "channels", "time"])
        XCTAssertEqual(fieldKeys(choice.type(digest)), ["day", "time", "links"])
        XCTAssertEqual(typeWarnings(projectType("digest.md"), in: choice), [])
    }

    // A type holds at most twenty fields and two of them in a row: the
    // twenty-first is skipped, a third row loses its tag, each warning at
    // the field's line in its own file and at the mark of an addition for
    // a field of the base.
    func testATypeHoldsTwentyFieldsAndTwoRows() throws {
        var text = "# Пост\n"
        for index in 1...21 {
            text += "\n### Поле \(index) {field: f\(index), text\(index <= 3 ? ", row" : "")}\n"
        }
        text += "\n## Готово {id: done, gate}\n"
        try put(text, at: projectType("post.md"))
        try put(Self.extends + "# Задача {types: feature post digest}\n", at: projectFile)
        // The digest's own first field takes the row: the base's second is
        // the third row now.
        try put(
            "<!-- saqlume-workflow: extends post -->\n# Дайджест\n\n### Своё {field: f1, date, row}\n"
                + "\n### Второе {field: f2, text, row}\n",
            at: projectType("digest.md"))
        let choice = choose()
        let fields = try XCTUnwrap(choice.type(key("post"))?.fields)
        XCTAssertEqual(fields.count, 20)
        XCTAssertEqual(fields.last?.key, "f20")
        XCTAssertEqual(fields.filter(\.row).map(\.key), ["f1", "f2"])
        let warned = typeWarnings(projectType("post.md"), in: choice)
        // Field n heads line 2n + 1: f3 at line 7, f21 at line 43.
        XCTAssertEqual(warned.map(\.line), [7, 43], "\(warned)")
        let digest = try XCTUnwrap(choice.type(key("digest"))?.fields)
        XCTAssertEqual(digest.count, 20)
        XCTAssertEqual(digest.filter(\.row).map(\.key), ["f1", "f2"])
        XCTAssertEqual(typeWarnings(projectType("digest.md"), in: choice), [])

        try put(
            "<!-- saqlume-workflow: extends post -->\n# Дайджест\n\n### Своё {field: f4, date, row}\n",
            at: projectType("digest.md"))
        let again = choose()
        let rows = try XCTUnwrap(again.type(key("digest"))?.fields).filter(\.row).map(\.key)
        XCTAssertEqual(rows, ["f1", "f2"])
        XCTAssertEqual(typeWarnings(projectType("digest.md"), in: again).map(\.line), [4])

        try put(
            "<!-- saqlume-workflow: extends post -->\n# Дайджест\n\n### Своё {field: f5, date}\n"
                + "\n### Ещё {field: f4, date, row}\n\n### {field: f3, drop}\n",
            at: projectType("digest.md"))
        // The base's f2 and the own f4 are rows, f1 its first: f4 is the
        // third, the addition's own.
        let third = choose()
        XCTAssertEqual(try XCTUnwrap(third.type(key("digest"))?.fields).filter(\.row).map(\.key), ["f1", "f2"])
        XCTAssertEqual(typeWarnings(projectType("digest.md"), in: third).map(\.line), [6])
    }

    // A row of the base that comes third after the addition's own row
    // warns at the addition's mark: the field is no line of its file.
    func testABasesRowPastTheLimitWarnsAtTheMark() throws {
        try put(
            "# Пост\n\n### А {field: a, text}\n\n### Б {field: b, text, row}\n\n### В {field: c, text, row}\n"
                + "\n## Готово {id: done, gate}\n",
            at: projectType("post.md"))
        try put(Self.extends + "# Задача {types: feature post digest}\n", at: projectFile)
        try put(
            "\n<!-- saqlume-workflow: extends post -->\n# Дайджест\n\n### Своё {field: a, date, row}\n",
            at: projectType("digest.md"))
        let choice = choose()
        let fields = try XCTUnwrap(choice.type(key("digest"))?.fields)
        XCTAssertEqual(fields.map(\.key), ["a", "b", "c"])
        XCTAssertEqual(fields.filter(\.row).map(\.key), ["a", "b"])
        let warned = typeWarnings(projectType("digest.md"), in: choice)
        XCTAssertEqual(warned.map(\.line), [2], "\(warned)")
        XCTAssertTrue(warned.first?.message.contains("field c loses") == true, "\(warned)")
    }

    // The files of today declare no field: no standard type has one.
    func testStandardTypesHaveNoFields() throws {
        let projects = [
            TrackerTypeChoiceFixtures.saqlume, TrackerTypeChoiceFixtures.solo, TrackerTypeChoiceFixtures.nePishuKod,
        ]
        for text in projects {
            try put(text, at: projectFile)
            let choice = choose()
            for type in choice.types {
                XCTAssertEqual(type.fields, [], "\(type.key)")
            }
        }
        try? fm.removeItem(at: projectFile)
        for type in choose().types {
            XCTAssertEqual(type.fields, [], "\(type.key)")
        }
    }
}

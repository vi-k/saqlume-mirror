import XCTest

@testable import SaqlumeCore

/// The form of an entry that accepts a stage (task 170): the tables of the
/// requirements, row by row, and the edges around them.
final class TrackerAcceptanceTests: XCTestCase {
    /// Task 447: words that only accept a gate or let a task go on owe the
    /// feed nothing: the tracker writes their line; anything beside does.
    func testWhichWordsOnlyDecide() {
        let workflow = TrackerWorkflowChoice.standard(.ru).workflow
        func only(_ words: String) -> Bool {
            TrackerAcceptance.onlyDecides(words, language: .ru, workflow: workflow)
        }
        for words in [
            "#447 требования принимаю", "требования принимаю, пропусти проектирование", "#4 продолжай",
            "задачу принимаю", "#4 требования принимаю\n#5 продолжай", "accept requirements",
        ] { XCTAssertTrue(only(words), words) }
        for words in [
            "вариант Б, требования принимаю", "требования принимаю\nкнопку сделай синей", "сделай синей", "принимаю",
            "требования не принимаю", "",
        ] { XCTAssertFalse(only(words), words) }
    }

    private let ahead = [
        TrackerStage(id: "design", name: "Проектирование", gate: true, optional: true, text: "", line: 1),
        TrackerStage(id: "plan", name: "План", gate: false, optional: true, text: "", line: 2),
        TrackerStage(id: "build", name: "Реализация", gate: false, optional: false, text: "", line: 3),
    ]

    /// The gate the entries are read at: the requirements, before [ahead].
    private let gate = TrackerAcceptance.Gate(
        stage: TrackerStage(id: "requirements", name: "Требования", gate: true, optional: true, text: "", line: 0),
        last: false)

    private func parse(_ entry: String, _ language: AppLanguage.Resolved = .ru) -> TrackerAcceptance.Accepted? {
        TrackerAcceptance.parse(entry, language: language, gate: gate, ahead: ahead)
    }

    /// [entry] read at gate [stage] with nothing ahead, [last] or not.
    private func parse(
        _ entry: String, at stage: TrackerStage?, last: Bool = false, kind: TrackerCycleKind = .task,
        _ language: AppLanguage.Resolved = .ru
    ) -> TrackerAcceptance.Accepted? {
        TrackerAcceptance.parse(
            entry, language: language, gate: .init(stage: stage, last: last, kind: kind), ahead: [])
    }

    private func accepted(_ remarks: [String] = [], _ skips: [String] = []) -> TrackerAcceptance.Accepted {
        TrackerAcceptance.Accepted(remarks: remarks, skips: skips)
    }

    /// The table «Форма записи» of the requirements.
    func testTheRequirementsTable() {
        XCTAssertEqual(parse("требования принимаю"), accepted())
        XCTAssertEqual(parse("вариант А, требования принимаю"), accepted(["вариант А"]))
        XCTAssertEqual(parse("А — второй, Б — как есть. требования Принимаю"), accepted(["А", "второй", "Б", "как есть"]))
        XCTAssertEqual(parse("требования принимаю, пропусти проектирование и план"), accepted([], ["design", "plan"]))
        XCTAssertEqual(
            parse("вариант А, требования принимаю, пропускай проектирование"), accepted(["вариант А"], ["design"]))
        XCTAssertEqual(
            parse("variant A, trebovaniya prinimayu, propusti proektirovanie"), accepted(["variant A"], ["design"]))
        XCTAssertEqual(
            parse("option A, accept requirements, skip design and plan"), accepted(["option A"], ["design", "plan"]))
        XCTAssertNil(parse("пока не принимаю"))
        XCTAssertNil(parse("принимаю, но поправь Б"))
        XCTAssertNil(parse("принимаю. Б оставь как было"))
        XCTAssertNil(parse("принимаю А"))
        XCTAssertNil(parse("это было исправление в А"))
    }

    /// A word of going on after the acceptance, or after its skip, or just
    /// before it (task 231, and its first review, finding 6): the line
    /// accepts and goes on. Asked, it is no acceptance; further from it, a
    /// remark.
    func testAWordOfGoingOnEndsAnAcceptance() {
        let goingOn = TrackerAcceptance.Accepted(remarks: [], skips: [], goesOn: true)
        XCTAssertEqual(parse("требования принимаю, продолжай"), goingOn)
        XCTAssertEqual(parse("accept requirements, continue", .en), goingOn)
        XCTAssertEqual(
            parse("требования принимаю, пропусти план, продолжай"),
            TrackerAcceptance.Accepted(remarks: [], skips: ["plan"], goesOn: true))
        XCTAssertEqual(parse("требования принимаю"), accepted())
        XCTAssertNil(parse("требования принимаю, продолжай?"))
        XCTAssertEqual(parse("продолжай, требования принимаю"), goingOn)
        XCTAssertEqual(parse("continue, accept requirements", .en), goingOn)
        XCTAssertEqual(
            parse("продолжай, поправил текст, требования принимаю"),
            TrackerAcceptance.Accepted(remarks: ["продолжай", "поправил текст"], skips: [], goesOn: false))
    }

    /// The table «Транслит»: each common spelling, and the stage's name.
    func testTransliteration() {
        for word in ["prinimayu", "prinimaju", "prinimaiu", "Prinimayu", "PRINIMAJU"] {
            XCTAssertEqual(parse("trebovaniya " + word), accepted(), word)
            XCTAssertNil(parse(word), "\(word) alone")
        }
        for skip in ["propusti", "propuskay", "propuskaj", "propuskai"] {
            XCTAssertEqual(parse("trebovaniya prinimayu, \(skip) proektirovanie"), accepted([], ["design"]), skip)
        }
        for name in ["proektirovanie", "proektirovanija", "proektirovaniya"] {
            XCTAssertEqual(parse("trebovaniya prinimayu, propusti \(name)"), accepted([], ["design"]), name)
        }
        XCTAssertEqual(parse("trebovaniya prinimayu, propusti proektirovanie i plan"), accepted([], ["design", "plan"]))
        XCTAssertNil(parse("prinimau"), "a sloppy spelling is not in the table")
        XCTAssertNil(parse("ne prinimayu"))
    }

    /// The skip in either order, by name in its forms or by key, and only
    /// stages ahead, each named whole.
    func testTheSkip() {
        XCTAssertEqual(parse("требования принимаю, проектирование пропускай"), accepted([], ["design"]))
        XCTAssertEqual(parse("требования принимаю, проектирование и план пропусти"), accepted([], ["design", "plan"]))
        XCTAssertEqual(parse("требования принимаю, пропусти проектирование, план"), accepted([], ["design", "plan"]))
        XCTAssertEqual(parse("требования принимаю, пропусти проектирования"), accepted([], ["design"]))
        XCTAssertEqual(parse("требования принимаю, пропусти design"), accepted([], ["design"]))
        XCTAssertNil(parse("принимаю, пропусти"), "the skip names no stage")
        XCTAssertNil(parse("принимаю, пропусти требования"), "not a stage ahead")
        XCTAssertNil(parse("принимаю, пропусти проектирование полностью"), "a word that is no name")
        XCTAssertNil(parse("принимаю, пропусти проектирование, пропусти план"), "the word of skipping twice")
        XCTAssertNil(parse("принимаю, проектирование пропусти план"), "the word in the middle")
        XCTAssertNil(parse("принимаю, пропусти проектирование и"), "an empty name")
    }

    /// The findings of the codex review of task 170 on the form: a skip
    /// asked about, a sign glued to a name, Claude Code's mark of a picture,
    /// a key against another stage's name, a conjunction inside a name,
    /// «ё» in Latin letters and an apostrophe away from «ь».
    func testTheReviewsEdges() {
        XCTAssertNil(parse("Принимаю, пропусти проектирование?"), "a skip asked about")
        XCTAssertNil(parse("принимаю, пропусти проектирование👍"), "a sign glued to the name")
        XCTAssertEqual(parse("требования Принимаю\n[Image #1]"), accepted())
        XCTAssertEqual(parse("[Image #2] вариант А, требования принимаю"), accepted(["вариант А"]))
        XCTAssertTrue(TrackerAcceptance.continues("Продолжай\n[Image #1]", language: .ru))
        let clash = [
            TrackerStage(id: "design", name: "Проектирование", gate: true, optional: true, text: "", line: 1),
            TrackerStage(id: "ux", name: "Design", gate: true, optional: true, text: "", line: 2),
        ]
        XCTAssertEqual(
            TrackerAcceptance.parse("accept requirements, skip design", language: .ru, gate: gate, ahead: clash)?.skips, ["design"])
        let joined = [
            TrackerStage(id: "review", name: "Ревью и проверка", gate: true, optional: true, text: "", line: 1),
            TrackerStage(id: "notes", name: "Заметки", gate: false, optional: true, text: "", line: 2),
        ]
        XCTAssertEqual(
            TrackerAcceptance.parse("требования принимаю, пропусти ревью и проверку", language: .ru, gate: gate, ahead: joined)?.skips,
            ["review"])
        XCTAssertEqual(
            TrackerAcceptance.parse("требования принимаю, пропусти ревью и проверку и заметки", language: .ru, gate: gate, ahead: joined)?
                .skips,
            ["review", "notes"])
        let report = [TrackerStage(id: "report", name: "Отчёт", gate: true, optional: true, text: "", line: 1)]
        for said in [
            "trebovaniya prinimayu, propusti otchyot", "prinimayu trebovaniya, propusti otchjot",
            "требования принимаю, пропусти отчёт",
        ] {
            XCTAssertEqual(TrackerAcceptance.parse(said, language: .ru, gate: gate, ahead: report)?.skips, ["report"], said)
        }
        XCTAssertNil(parse("при'нимаю"), "no «ь» there")
        XCTAssertFalse(TrackerAcceptance.continues("продо'лжай", language: .ru))
        XCTAssertFalse(TrackerAcceptance.continues("prodo'lzhay", language: .ru))
    }

    /// The findings of the codex review of task 170, round 2: a picture's
    /// mark inside a line cuts nothing, a name several stages answer to
    /// holds the skip, a long list of keys by conjunctions reads, and a
    /// name takes no extra words.
    func testTheSecondRoundsEdges() {
        XCTAssertNil(parse("Пока не [Image #1] принимаю"))
        XCTAssertFalse(TrackerAcceptance.continues("Пока не [Image #1] продолжай", language: .ru))
        XCTAssertEqual(parse("требования Принимаю [Image #1]"), accepted())
        func stage(_ id: String, _ name: String) -> TrackerStage {
            TrackerStage(id: id, name: name, gate: true, optional: true, text: "", line: 1)
        }
        let three = [stage("design", "Design"), stage("plan", "Plan"), stage("ux", "Design and Plan")]
        let four = three + [stage("qa", "Design and Plans")]
        for ahead in [three, four] {
            XCTAssertNil(
                TrackerAcceptance.parse("accept, skip design and plan", language: .en, gate: gate, ahead: ahead),
                "\(ahead.count) stages")
        }
        XCTAssertEqual(
            TrackerAcceptance.parse("accept requirements, skip design, plan", language: .en, gate: gate, ahead: four)?.skips,
            ["design", "plan"])
        let ten = (1...10).map { stage("stage-\($0)", "Stage \($0)") }
        let list = (1...10).map { "stage-\($0)" }
        XCTAssertEqual(
            TrackerAcceptance.parse(
                "accept requirements, skip " + list.joined(separator: " and "), language: .en, gate: gate, ahead: ten)?.skips,
            list)
        let ux = [stage("ux", "Design and Plan")]
        XCTAssertEqual(
            TrackerAcceptance.parse("accept requirements, skip design and plan", language: .en, gate: gate, ahead: ux)?.skips, ["ux"])
        XCTAssertNil(TrackerAcceptance.parse("accept, skip design and and plan", language: .en, gate: gate, ahead: ux))
    }

    /// The findings of the codex review of task 170, round 3: a
    /// conjunction in capitals reads inside a name as where it cuts, and
    /// each word of a phrase gives a word of the name of its own.
    func testTheThirdRoundsEdges() {
        func stage(_ id: String, _ name: String) -> TrackerStage {
            TrackerStage(id: id, name: name, gate: true, optional: true, text: "", line: 1)
        }
        let ahead = [
            stage("design", "Проектирование"), stage("plan", "План"), stage("both", "Проектирование и план"),
        ]
        for said in ["принимаю, пропусти проектирование и план", "принимаю, пропусти ПРОЕКТИРОВАНИЕ И ПЛАН"] {
            XCTAssertNil(TrackerAcceptance.parse(said, language: .ru, gate: gate, ahead: ahead), said)
        }
        let grouping = [stage("grouping", "Plan and planning")]
        XCTAssertEqual(
            TrackerAcceptance.parse("accept requirements, skip plan and planning", language: .en, gate: gate, ahead: grouping)?.skips,
            ["grouping"])
        XCTAssertNil(TrackerAcceptance.parse("accept, skip planning and and", language: .en, gate: gate, ahead: grouping))
    }

    /// Each line is read by itself (the owner's word of 2026-12-08): a
    /// line that accepts accepts the entry, the others are remarks, and
    /// two lines accepting with different skips hold the gate.
    func testEachLineIsReadByItself() {
        XCTAssertEqual(parse("требования принимаю\nбери #143"), accepted(["бери"]))
        XCTAssertEqual(parse("А — второй\nтребования принимаю\nБ оставь"), accepted(["А", "второй", "Б оставь"]))
        XCTAssertEqual(parse("требования принимаю, пропусти план\nспасибо"), accepted(["спасибо"], ["plan"]))
        XCTAssertNil(parse("принимаю. Б оставь как было"), "one line: the word is not last")
        XCTAssertNil(parse("принимаю, пропусти план\nпринимаю"), "two acceptances skip differently")
        XCTAssertEqual(parse("требования принимаю, пропусти план\nтребования принимаю, пропусти план"), accepted([], ["plan"]))
        XCTAssertNil(parse("принимаю?\nподумаю"))
        XCTAssertTrue(TrackerAcceptance.continues("продолжай\nбери #143", language: .ru))
        XCTAssertFalse(TrackerAcceptance.continues("продолжай?\nбери #143", language: .ru))
    }

    /// Task 530: an order to take the next task after the acceptance is a
    /// line of its own, as if the owner had broken it there.
    func testTheNextTaskOnTheSameLine() {
        for (entry, order) in [
            ("требования принимаю, бери #143", "бери"), ("Требования принимаю. Возьми задачу #143!", "Возьми задачу"),
            ("требования принимаю — бери #143 и #144.", "бери и"), ("требования принимаю - beri #143", "beri"),
            ("accept requirements; take #143, #144", "take"), ("требования принимаю, бери tez #143", "бери tez"),
        ] { XCTAssertEqual(parse(entry), accepted([order]), entry) }
        XCTAssertEqual(
            parse("вариант А, требования принимаю, пропусти план, бери #143"), accepted(["вариант А", "бери"], ["plan"]))
        XCTAssertEqual(parse("требования принимаю, продолжай, бери #143")?.goesOn, true)
        for entry in [
            "требования принимаю, бери #143?", "требования принимаю, бери #143 потом", "требования принимаю, бери",
            "требования принимаю? бери #143", "требования не принимаю, бери #143", "требования принимаю, смотри #143",
            "требования принимаю, Б оставь, бери #143",
        ] { XCTAssertNil(parse(entry), entry) }
        XCTAssertEqual(
            TrackerAcceptance.apartFromTheNext("#12 задачу принимаю, бери #15"), ["#12 задачу принимаю", "бери #15"])
        XCTAssertEqual(
            TrackerAcceptance.apartFromTheNext("не надо, бери #15"), ["не надо, бери #15"], "no acceptance before it")
    }

    /// The codex review of task 170, round 4: a sample in a fenced block of
    /// code is no word of the owner's, and the same stages skipped in
    /// another order are the same skip.
    func testTheFourthRoundsEdges() {
        XCTAssertNil(parse("пример для документации:\n```\naccept\n```"))
        XCTAssertNil(parse("~~~\nпринимаю\n~~~\nглянь"))
        XCTAssertEqual(parse("```\nкод\n```\nтребования принимаю"), accepted())
        XCTAssertNil(parse("````\n```\nтребования принимаю\n```\n````"))
        XCTAssertEqual(parse("```код```\nтребования принимаю"), accepted())
        XCTAssertFalse(TrackerAcceptance.continues("```swift\nif skip {\n    continue\n}\n```", language: .en))
        XCTAssertEqual(
            parse(
                "требования принимаю, пропусти проектирование и план\n"
                    + "требования принимаю, пропусти план и проектирование")
                .map { Set($0.skips) },
            ["design", "plan"])
    }

    /// A name of the skip names a stage whole, in any form of its words by
    /// their stems, or by its key in any case (task 127, moved here with
    /// task 170): of the Russian standard workflow, and English names.
    func testAPhraseNamesAStageWhole() throws {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.ru)),
              let russian = workflow.cycles[.task]
        else { return XCTFail("the Russian standard workflow does not parse") }
        func names(_ phrase: String, _ key: String) throws -> Bool {
            TrackerAcceptance.names(phrase.split(separator: " ").map(String.init), try XCTUnwrap(russian.stage(key)))
        }
        XCTAssertTrue(try names("проектирование", "design"))
        XCTAssertTrue(try names("Проектирования", "design"))
        XCTAssertTrue(try names("проектированием", "design"))
        XCTAssertTrue(try names("ПРОЕКТИРОВАНИЕ", "design"))
        XCTAssertTrue(try names("DESIGN", "design"))
        XCTAssertTrue(try names("требований", "requirements"))
        XCTAssertTrue(try names("плана", "plan"))
        XCTAssertFalse(try names("проект", "design"))
        XCTAssertFalse(try names("redesign", "design"))
        XCTAssertFalse(try names("проектирование", "plan"))
        XCTAssertFalse(try names("без плана", "plan"), "a word that gives no word of the name")
        func english(_ name: String) -> TrackerStage {
            TrackerStage(id: "x", name: name, gate: true, optional: true, text: "", line: 1)
        }
        XCTAssertTrue(TrackerAcceptance.names(["designs"], english("Design")))
        XCTAssertFalse(TrackerAcceptance.names(["redesign"], english("Design")))
        // An English plural «s» is no part of the stem.
        XCTAssertTrue(TrackerAcceptance.names(["requirement"], english("Requirements")))
    }

    // The codex review of task 127, findings 1 and 3: a name's word with
    // a digit is given only by itself, and one with a stem shorter than
    // three letters by itself as written.
    func testAShortOrNumberedNameIsNamedOnlyByItself() {
        func stage(_ name: String) -> TrackerStage {
            TrackerStage(id: "extra", name: name, gate: true, optional: true, text: "", line: 1)
        }
        XCTAssertFalse(TrackerAcceptance.names(["по"], stage("ПО")))
        XCTAssertTrue(TrackerAcceptance.names(["ПО"], stage("ПО")))
        XCTAssertTrue(TrackerAcceptance.names(["UI"], stage("UI")))
        XCTAssertFalse(TrackerAcceptance.names(["шаг", "20"], stage("Шаг 2")))
        XCTAssertTrue(TrackerAcceptance.names(["шаги", "2"], stage("Шаг 2")))
        XCTAssertFalse(TrackerAcceptance.names(["QA-10"], stage("QA-1")))
        XCTAssertTrue(TrackerAcceptance.names(["qa-1"], stage("QA-1")))
        XCTAssertTrue(TrackerAcceptance.names(["EXTRA"], stage("ПО")), "the key, in any case")
        XCTAssertEqual(
            TrackerAcceptance.parse("требования принимаю, ПО пропускай", language: .ru, gate: gate, ahead: [stage("ПО")]),
            TrackerAcceptance.Accepted(remarks: [], skips: ["extra"]))
    }

    /// The edges of the pieces: a question, «!», quotation marks, a task's
    /// number, a dash and a hyphen, line breaks, several pieces of the word.
    func testThePieces() {
        XCTAssertNil(parse("принимаю?"))
        XCTAssertNil(parse("Б, принимаю?"))
        XCTAssertEqual(parse("требования Принимаю!"), accepted())
        XCTAssertEqual(parse("«требования принимаю»"), accepted())
        XCTAssertEqual(parse("#170 требования принимаю"), accepted())
        XCTAssertEqual(parse("требования принимаю #170."), accepted())
        XCTAssertEqual(parse("А второй - требования принимаю"), accepted(["А второй"]))
        XCTAssertEqual(parse("во-первых А\nтребования принимаю"), accepted(["во-первых А"]))
        XCTAssertNil(parse("принимаю-то"), "a hyphen inside a word does not cut it")
        XCTAssertEqual(parse("требования Принимаю.  "), accepted())
        XCTAssertEqual(parse("требования принимаю, требования принимаю"), accepted(["требования принимаю"]))
        XCTAssertEqual(parse("требования ПРИНИМАЮ"), accepted())
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("да"))
        XCTAssertNil(parse("👍"))
    }

    /// The languages: the user's and English; another language of the app is
    /// not read.
    func testTheLanguages() {
        XCTAssertEqual(parse("accept requirements", .ru), accepted())
        XCTAssertEqual(parse("Accept requirements.", .en), accepted())
        XCTAssertNil(parse("принимаю", .en), "Russian is not the user's language")
        XCTAssertNil(parse("prinimayu", .en))
        XCTAssertEqual(parse("вариант А, accept requirements, пропусти план", .ru), accepted(["вариант А"], ["plan"]))
        XCTAssertNil(parse("accept, пропусти план", .en))
        XCTAssertEqual(parse("accept requirements, skip plan", .en), accepted([], ["plan"]))
        XCTAssertNil(parse("accepted"))
    }

    /// Task 256, the owner's А1: the word accepts only beside the name of
    /// the gate it accepts, in either order, in any form of the name's
    /// words, or the stage's key; a bare word, or one naming another stage,
    /// accepts nothing.
    func testTheWordNamesTheGate() {
        for said in [
            "требования принимаю", "принимаю требования", "Требований принимаю", "REQUIREMENTS принимаю",
            "requirements принимаю", "trebovaniya prinimayu", "accept requirements", "requirements accept",
            "Accept Requirements!", "#256 требования принимаю", "вариант А, требования принимаю",
        ] {
            XCTAssertEqual(parse(said)?.skips, [], said)
        }
        for said in [
            "принимаю", "Принимаю.", "accept", "проектирование принимаю", "принимаю план", "design accept",
            "требования не принимаю", "не принимаю требования", "пока требования принимаю не", "принимаю требования?",
            "требования, принимаю", "принимаю, требования", "требования и план принимаю", "все требования принимаю",
        ] {
            XCTAssertNil(parse(said), said)
        }
        // В: after the acceptance nothing, or only the skip.
        XCTAssertEqual(parse("требования принимаю, пропусти проектирование")?.skips, ["design"])
        XCTAssertNil(parse("принимаю требования, переходи к проектированию"))
        XCTAssertNil(parse("требования принимаю, accept the risk"), "the last word of acceptance decides")
        XCTAssertEqual(parse("принимаю, требования принимаю"), accepted(["принимаю"]))
        // A line that accepts, beside one with a bare word.
        XCTAssertEqual(parse("принимаю\nтребования принимаю"), accepted(["принимаю"]))
    }

    /// The forms of the names of the standard workflow's gates, and a name
    /// of several words, all of them (the design of task 256).
    func testTheNamesOfTheGates() {
        func stage(_ id: String, _ name: String) -> TrackerStage {
            TrackerStage(id: id, name: name, gate: true, optional: true, text: "", line: 1)
        }
        XCTAssertNotNil(parse("пробу принимаю", at: stage("trial", "Проба")))
        XCTAssertNotNil(parse("trial принимаю", at: stage("trial", "Проба")))
        XCTAssertNotNil(parse("принимаю проектирование", at: stage("design", "Проектирование")))
        XCTAssertNil(parse("проект принимаю", at: stage("design", "Проектирование")), "a word that is no name")
        let joined = stage("review", "Ревью и проверка")
        XCTAssertNotNil(parse("ревью и проверку принимаю", at: joined))
        XCTAssertNil(parse("ревью принимаю", at: joined), "one word of a name of several")
        XCTAssertNotNil(parse("review принимаю", at: joined), "the key alone")
        XCTAssertNil(parse("требования принимаю", at: nil), "no gate, nothing accepted")
    }

    /// Б2: on the last stage the word names the item too, a task's or an
    /// epic's, in either order and language; the stage's name does as well.
    func testTheLastStageNamesTheItem() {
        let acceptance = TrackerStage(id: "acceptance", name: "Приёмка", gate: true, optional: false, text: "", line: 1)
        for said in ["задачу принимаю", "принимаю задачу", "Задачу принимаю.", "task accept", "accept task",
                     "приёмку принимаю", "acceptance accept", "#256 задачу принимаю", "zadachu prinimayu"] {
            XCTAssertNotNil(parse(said, at: acceptance, last: true), said)
        }
        for said in ["принимаю", "эпик принимаю", "задачу принимаю", "accept task"] {
            let last = said == "эпик принимаю"
            XCTAssertNil(parse(said, at: acceptance, last: last), "\(said), last: \(last)")
        }
        XCTAssertNotNil(parse("эпик принимаю", at: acceptance, last: true, kind: .epic))
        XCTAssertNotNil(parse("accept epic", at: acceptance, last: true, kind: .epic))
        XCTAssertNil(parse("задачу принимаю", at: acceptance, last: true, kind: .epic))
        XCTAssertNotNil(parse("задачу принимаю", at: nil, last: true), "a task on no stage closes on it too")
        XCTAssertNil(parse("принимаю задачу", .en))
    }

    /// A release at its gate is accepted by the gate's name or by its own
    /// word (task 290): «#7 выпуск принимаю», «#7 приёмку принимаю»,
    /// «accept release»; the word that names a task or an epic is not its,
    /// and the past tense («выпуск принял») is no acceptance, here as for
    /// tasks and epics (the owner's answer to the design's question 1).
    func testAReleaseIsAcceptedByItsWord() {
        let acceptance = TrackerStage(id: "acceptance", name: "Приёмка", gate: true, optional: false, text: "", line: 1)
        for said in ["#7 выпуск принимаю", "выпуск принимаю", "принимаю выпуск", "#7 приёмку принимаю",
                     "accept release", "release accept", "Хорошо, выпуск принимаю.", "vypusk prinimayu"] {
            XCTAssertNotNil(parse(said, at: acceptance, last: false, kind: .release), said)
        }
        for said in ["выпуск принял", "принял выпуск, закрывай", "не принимаю выпуск", "выпуск принимаю?",
                     "задачу принимаю", "эпик принимаю", "принимаю"] {
            XCTAssertNil(parse(said, at: acceptance, last: false, kind: .release), said)
        }
        XCTAssertNil(parse("выпуск принимаю", at: acceptance, last: false), "a task's gate takes no release word")
        XCTAssertNil(parse("выпуск принимаю", at: acceptance, last: true, kind: .epic))
        let gate = TrackerAcceptance.Gate(stage: acceptance, last: false, kind: .release)
        XCTAssertEqual(TrackerAcceptance.phrase(number: 7, gate: gate, language: .ru), "#7 выпуск принимаю")
        XCTAssertEqual(TrackerAcceptance.phrase(number: 7, gate: gate, language: .en), "#7 accept release")
        XCTAssertTrue(TrackerAcceptance.mentionsAccepting("принимаю выпуск, закрывай", language: .ru))
        XCTAssertFalse(TrackerAcceptance.mentionsAccepting("выпуск принял", language: .ru))
    }

    /// The phrase the tracker names is the one it reads, always (task 256):
    /// the number after «#», the gate's name in lower case and the word, in
    /// the order of the language; on the last stage the item's word.
    func testThePhraseIsReadAsItSays() {
        func stage(_ id: String, _ name: String) -> TrackerStage {
            TrackerStage(id: id, name: name, gate: true, optional: true, text: "", line: 1)
        }
        let requirements = TrackerAcceptance.Gate(stage: stage("requirements", "Требования"), last: false)
        XCTAssertEqual(
            TrackerAcceptance.phrase(number: 256, gate: requirements, language: .ru), "#256 требования принимаю")
        XCTAssertEqual(
            TrackerAcceptance.phrase(
                number: 256, gate: .init(stage: stage("requirements", "Requirements"), last: false), language: .en),
            "#256 accept requirements")
        XCTAssertEqual(TrackerAcceptance.phrase(gate: requirements, language: .ru), "требования принимаю")
        // The name is the word's object: «пробу принимаю», not «проба
        // принимаю» (the owner's word of 2026-12-11).
        for (name, said) in [
            ("Проба", "пробу"), ("Приёмка", "приёмку"), ("Реализация", "реализацию"), ("Проверка", "проверку"),
            ("Проектирование", "проектирование"), ("План", "план"), ("Ревью", "ревью"), ("Итог", "итог"),
            ("Ручная проверка кода", "ручную проверку кода"), ("Синяя линия", "синюю линию"),
            ("Изменения", "изменения"), ("Design", "design"),
        ] {
            let gate = TrackerAcceptance.Gate(stage: stage("x", name), last: false)
            XCTAssertEqual(TrackerAcceptance.phrase(number: 9, gate: gate, language: .ru), "#9 \(said) принимаю")
        }
        XCTAssertEqual(
            TrackerAcceptance.phrase(number: 9, gate: .init(stage: stage("trial", "Trial"), last: false), language: .en),
            "#9 accept trial")
        let last = TrackerAcceptance.Gate(stage: stage("acceptance", "Приёмка"), last: true)
        XCTAssertEqual(TrackerAcceptance.phrase(number: 256, gate: last, language: .ru), "#256 задачу принимаю")
        XCTAssertEqual(TrackerAcceptance.phrase(number: 256, gate: last, language: .en), "#256 accept task")
        let epic = TrackerAcceptance.Gate(stage: stage("plan", "План"), last: false, kind: .epic)
        XCTAssertEqual(TrackerAcceptance.phrase(number: 186, gate: epic, language: .ru), "#186 план принимаю")
        XCTAssertEqual(
            TrackerAcceptance.phrase(number: 1, gate: .init(stage: nil, last: true, kind: .epic), language: .ru),
            "#1 эпик принимаю")
        // A name that would not read back gives way to the key.
        let odd = TrackerAcceptance.Gate(stage: stage("qa", "Ревью?"), last: false)
        XCTAssertEqual(TrackerAcceptance.phrase(number: 7, gate: odd, language: .ru), "#7 qa принимаю")
        XCTAssertEqual(TrackerAcceptance.continuePhrase(number: 72, language: .ru), "#72 продолжай")
        XCTAssertEqual(TrackerAcceptance.continuePhrase(number: 72, language: .en), "#72 continue")
        // Every gate of both standard workflows, said in both languages.
        for language in AppLanguage.Resolved.allCases {
            guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(language))
            else { return XCTFail("\(language)") }
            for (kind, cycle) in workflow.cycles {
                for stage in cycle.stages where stage.gate {
                    let gate = TrackerAcceptance.Gate(stage.id, of: cycle, kind: kind)
                    for said in AppLanguage.Resolved.allCases {
                        let phrase = TrackerAcceptance.phrase(number: 9, gate: gate, language: said)
                        XCTAssertNotNil(
                            TrackerAcceptance.parse(phrase, language: said, gate: gate, ahead: []),
                            "\(language) \(kind) \(stage.id) \(said): \(phrase)")
                    }
                }
            }
        }
    }

    /// A gate's `accept` form names it as its name does, by stems, all its
    /// words, in Latin letters too (task 256): the phrase made of it reads
    /// back however unlike the name it is, and a skip names the stage by
    /// it as well.
    func testTheAcceptFormNamesTheGate() throws {
        let workflow = try TrackerWorkflow.parse(
            """
            # Задача
            ## Требования {id: requirements, gate}
            ## Ревью кода {id: code, gate, accept: Кодревью}
            ## Ручная проверка {id: manual, gate, optional, accept: ручную проверку}
            ## Приёмка {id: acceptance, gate}
            """
        ).get()
        let cycle = try XCTUnwrap(workflow.cycles[.task])
        let code = try XCTUnwrap(cycle.stage("code"))
        for said in ["кодревью принимаю", "Кодревью принимаю!", "accept кодревью", "kodrevyu prinimayu",
                     "ревью кода принимаю", "code принимаю"] {
            XCTAssertNotNil(parse(said, at: code), said)
        }
        for said in ["кодревью и ревью принимаю", "кодревью кода принимаю", "ревью принимаю"] {
            XCTAssertNil(parse(said, at: code), said)
        }
        for language in AppLanguage.Resolved.allCases {
            let gate = TrackerAcceptance.Gate("code", of: cycle)
            let phrase = TrackerAcceptance.phrase(number: 9, gate: gate, language: language)
            XCTAssertEqual(phrase, language == .ru ? "#9 кодревью принимаю" : "#9 accept кодревью")
            XCTAssertNotNil(TrackerAcceptance.parse(phrase, language: language, gate: gate, ahead: []), phrase)
        }
        let requirements = TrackerAcceptance.Gate("requirements", of: cycle)
        let ahead = Array(cycle.stages.dropFirst())
        XCTAssertEqual(
            TrackerAcceptance.parse(
                "требования принимаю, пропусти кодревью и ручную проверку", language: .ru, gate: requirements,
                ahead: ahead)?.skips,
            ["code", "manual"])
    }

    /// The word of acceptance or of going on as a word of its own, in any
    /// language the tracker reads: what the window and set_summary weigh
    /// (task 256).
    func testAWordOfAcceptanceIsMentioned() {
        for said in ["принимаю", "179: принимаю", "…, требования #156 принимаю", "ok, accept.", "prinimayu"] {
            XCTAssertTrue(TrackerAcceptance.mentions(said), said)
        }
        for said in ["принимают", "accepted", "acceptance", "продолжай", "```\naccept\n```"] {
            XCTAssertFalse(TrackerAcceptance.mentions(said), said)
        }
        XCTAssertTrue(TrackerAcceptance.mentions("ну продолжай", goingOn: true))
        XCTAssertTrue(TrackerAcceptance.mentionsAccepting("принимаю требования, переходи", language: .ru))
        XCTAssertFalse(TrackerAcceptance.mentionsAccepting("принимаю", language: .en))
    }

    /// A word of acceptance after a word of denial in its piece, or in a
    /// piece that asks, means no acceptance: the window offers no «Accept»
    /// under it (the review of task 256, finding 3). A denial in another
    /// piece, or after the word, leaves it meant.
    func testADeniedOrAskedWordIsNotMeantToAccept() {
        for said in [
            "требования не принимаю: переделай X", "пока не принимаю", "что я тут принимаю?",
            "Пока не [Image #1] принимаю", "ne prinimayu", "I do not accept requirements", "don't accept yet",
            "can’t accept this", "accept requirements?",
        ] {
            XCTAssertFalse(TrackerAcceptance.mentionsAccepting(said, language: .ru), said)
        }
        for said in [
            "не всё, но принимаю", "принимаю, не спорю", "принимаю не всё", "что дальше?\nпринимаю",
            "#256 принимаю", "accept, not the plan",
        ] {
            XCTAssertTrue(TrackerAcceptance.mentionsAccepting(said, language: .ru), said)
        }
    }

    /// The window's quiet line under «Continue» names the very word the
    /// desk reads in each language, and the one under «Accept stage» the
    /// phrase the helper gives it (task 256): the ARB holds each in quotes.
    func testTheWindowNamesTheWordTheDeskReads() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for language in AppLanguage.Resolved.allCases {
            let file = root.appendingPathComponent("lib/l10n/app_\(language.rawValue).arb")
            let arb = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let named = [
                "trackerStageAcceptByPhrase": "{phrase}",
                "trackerLimitContinueByWord": TrackerAcceptance.words(language).goOn[0],
            ]
            for (key, word) in named {
                let line = try XCTUnwrap(arb[key] as? String, "\(language) \(key)")
                let quoted = line.split(whereSeparator: { "«»“”\"".contains($0) })
                XCTAssertEqual(quoted.count, 2, line)
                XCTAssertEqual(quoted.last.map(String.init), word, line)
            }
        }
    }

    // "continue" past a stop at a stage's limit is read by its form as
    // the acceptance is (tasks 72 and 170): the word last, remarks before
    // it, in the user's language, English or Latin letters.
    func testContinueByItsForm() {
        let goes = [
            "продолжай", "Продолжи!", "ладно, продолжай", "#170 продолжай", "prodolzhay", "prodolzhai",
            "prodolzhi", "Continue.", "ok — continue",
        ]
        for entry in goes {
            XCTAssertTrue(TrackerAcceptance.continues(entry, language: .ru), entry)
        }
        let holds = [
            "посмотрю позже", "продолжай, но сначала покажи", "продолжай?", "не продолжай",
            "продолжаю", "проложи", "",
        ]
        for entry in holds {
            XCTAssertFalse(TrackerAcceptance.continues(entry, language: .ru), entry)
        }
        // A user writing English is read in English alone.
        XCTAssertTrue(TrackerAcceptance.continues("continue", language: .en))
        XCTAssertFalse(TrackerAcceptance.continues("продолжай", language: .en))
        XCTAssertEqual(Set(TrackerAcceptance.everyContinueWord), ["продолжай", "продолжи", "continue"])
    }
}

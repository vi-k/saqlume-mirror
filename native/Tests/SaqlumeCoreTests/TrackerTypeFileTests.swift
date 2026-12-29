import Foundation
import XCTest
@testable import SaqlumeCore

/// A task type's own file (task 424,
/// `docs/records/2026-12-19-types-in-own-files-design.md`): one `#` with the
/// type's name, sign and colour, the intro before the first `##`, and the
/// stages and events read as the task cycle of `workflow.md` reads them.
final class TrackerTypeFileTests: XCTestCase {
    private let post = TrackerTypeKey(rawValue: "post")!

    private func read(_ text: String, key: String = "post", file: StaticString = #filePath, line: UInt = #line)
        -> TrackerTypeFile?
    {
        switch TrackerTypeFile.parse(text, key: TrackerTypeKey(rawValue: key)!) {
        case .success(let read): return read
        case .failure(let issue):
            XCTFail("broken: \(issue)", file: file, line: line)
            return nil
        }
    }

    private func broken(_ text: String, file: StaticString = #filePath, line: UInt = #line)
        -> TrackerWorkflowIssue?
    {
        switch TrackerTypeFile.parse(text, key: post) {
        case .success(let read):
            XCTFail("expected a broken file, read \(read)", file: file, line: line)
            return nil
        case .failure(let issue): return issue
        }
    }

    private func workflow(_ read: TrackerTypeFile?, file: StaticString = #filePath, line: UInt = #line)
        -> TrackerWorkflow?
    {
        guard case .full(let workflow)? = read?.document else {
            XCTFail("not a full file: \(String(describing: read?.document))", file: file, line: line)
            return nil
        }
        return workflow
    }

    private func warnings(_ read: TrackerTypeFile?) -> [TrackerWorkflowIssue] {
        switch read?.document {
        case .full(let workflow)?: workflow.warnings
        case .overlay(let overlay)?: overlay.warnings
        case nil: []
        }
    }

    func testAFullFileReadsItsHeaderIntroAndStages() throws {
        let text = """
            # Пост {sign: comment, colour: orange}
            Задача здесь — один пост.
            Выкладывает всегда владелец.

            ## Сырьё {id: material, optional}
            Собери сырьё.
            ### Срочный {type: urgent}
            Без сырья.
            ## Черновик {id: draft, except: urgent}
            Напиши.
            ## Вышел {id: out, gate}
            Жди.
            ## Вернули {on: returned}
            Перепиши.
            """
        let read = try XCTUnwrap(self.read(text))
        XCTAssertEqual(read.key, post)
        XCTAssertEqual(read.header, TrackerTypeHeader(name: "Пост", sign: .set("comment"), colour: "orange", line: 1))
        XCTAssertEqual(read.intro, "Задача здесь — один пост.\nВыкладывает всегда владелец.")
        XCTAssertEqual(read.base, .none)
        let workflow = try XCTUnwrap(self.workflow(read))
        // The type's intro is its own: the workflow's first thing is not it.
        XCTAssertEqual(workflow.firstThing, "")
        XCTAssertEqual(Set(workflow.cycles.keys), [.task])
        let cycle = try XCTUnwrap(workflow.cycles[.task])
        XCTAssertEqual(cycle.stages.map(\.id), ["material", "draft", "out"])
        XCTAssertEqual(cycle.stages.map(\.line), [5, 9, 11])
        let urgent = TrackerTypeKey(rawValue: "urgent")!
        XCTAssertEqual(cycle.stage("material")?.typeTexts, [urgent: "Без сырья."])
        XCTAssertEqual(cycle.stage("draft")?.except, [urgent])
        XCTAssertTrue(cycle.stage("out")?.gate ?? false)
        XCTAssertEqual(cycle.events, [.returned: "Перепиши."])
        // No epic cycle is no warning of a type's file.
        XCTAssertEqual(workflow.warnings, [])
    }

    func testASignOfTheSetAndAFileOfItsOwn() throws {
        for (word, sign) in [
            ("bug", TrackerTypeSign.set("bug")), ("Sliders", .set("sliders")),
            ("megaphone.svg", .file("megaphone.svg")), ("my_beetle-2.png", .file("my_beetle-2.png")),
        ] {
            let read = try XCTUnwrap(self.read("# Пост {sign: \(word)}\n## Вышел {gate}\n"))
            XCTAssertEqual(read.header.sign, sign, word)
            XCTAssertEqual(read.header.colour, nil, word)
            XCTAssertEqual(warnings(read), [], word)
        }
        XCTAssertEqual(TrackerTypeSigns.names.count, 23)
        XCTAssertFalse(TrackerTypeSigns.names.contains(TrackerTypeSigns.fallback))
        for name in TrackerTypeSigns.names {
            XCTAssertEqual(TrackerTypeSigns.table[name], name)
        }
    }

    // An icon is a name alone, of the folder of the file that names it: a
    // path out of it, or a name off the rule, warns and leaves the sign out.
    func testAnIconOffTheRuleWarnsAndGoesWithout() throws {
        for word in ["../x.png", "icons/x.svg", "X.png", ".x.svg", "x.PNG", String(repeating: "a", count: 65) + ".svg"] {
            let read = try XCTUnwrap(self.read("# Пост {sign: \(word)}\n## Вышел {gate}\n"))
            XCTAssertEqual(read.header.sign, nil, word)
            XCTAssertEqual(warnings(read).map(\.line), [1], word)
            XCTAssertEqual(
                warnings(read).first?.message,
                "The icon \"\(word)\" must be a file name of a-z, 0-9, ., _ and -, ending in .svg or .png; the default sign is drawn.",
                word)
        }
        // Sixty-four characters before the extension are the most.
        let longest = String(repeating: "a", count: 64) + ".svg"
        XCTAssertEqual(try XCTUnwrap(self.read("# Пост {sign: \(longest)}\n## Вышел {gate}\n")).header.sign, .file(longest))
    }

    func testAnUnknownSignOrColourWarnsAndGoesWithout() throws {
        let read = try XCTUnwrap(self.read("# Пост {sign: rocket, colour: beige}\n## Вышел {gate}\n"))
        // A wrong tag is told from none (step 4a): an addition with one is
        // not of the look of its base.
        XCTAssertEqual(
            read.header,
            TrackerTypeHeader(
                name: "Пост", sign: nil, colour: nil, line: 1, signInvalid: true, colourInvalid: true))
        XCTAssertEqual(
            warnings(read).map(\.message),
            [
                "\"rocket\" is not a sign of the set; the default sign is drawn.",
                "\"beige\" is not a colour of the palette; the type is grey.",
            ])
        // swatch is the default, not a sign to name.
        XCTAssertEqual(try XCTUnwrap(self.read("# Пост {sign: swatch}\n## A {gate}\n")).header.sign, nil)
    }

    func testEachColourOfThePaletteReads() throws {
        XCTAssertEqual(
            TrackerTypeColours.names,
            ["grey", "red", "orange", "yellow", "lime", "green", "teal", "sky", "blue", "indigo", "violet", "magenta", "pink"])
        for colour in TrackerTypeColours.names {
            let read = try XCTUnwrap(self.read("# Пост {colour: \(colour.uppercased())}\n## A {gate}\n"))
            XCTAssertEqual(read.header.colour, colour)
            XCTAssertEqual(warnings(read), [])
        }
    }

    func testAnEmptyOrUnknownTagOfTheHeaderWarns() throws {
        let read = try XCTUnwrap(self.read("# Пост {sign, colour:, shape: round}\n## A {gate}\n"))
        XCTAssertEqual(
            read.header,
            TrackerTypeHeader(
                name: "Пост", sign: nil, colour: nil, line: 1, signInvalid: true, colourInvalid: true))
        XCTAssertEqual(
            warnings(read).map(\.message),
            [
                "The sign tag names no sign; the default sign is drawn.",
                "The colour tag names no colour; the type is grey.",
                "Unknown tag \"shape\" is ignored.",
            ])
    }

    func testASecondHeadingOfTheTopLevelIsBroken() throws {
        let issue = try XCTUnwrap(broken("# Пост\n## A {gate}\n# Эпик\n## B {gate}\n"))
        XCTAssertEqual(issue.line, 3)
        XCTAssertEqual(issue.message, "A type's file has one # heading, its name; this is another.")
    }

    func testAStageBeforeTheNameIsBroken() throws {
        let issue = try XCTUnwrap(broken("## A {gate}\n# Пост\n## B {gate}\n"))
        XCTAssertEqual(issue.line, 1)
        XCTAssertEqual(issue.message, "A stage stands before the type's # heading.")
    }

    func testANameLongerThanAStagesIsBroken() throws {
        let name = String(repeating: "я", count: TrackerWorkflow.longestName + 1)
        let issue = try XCTUnwrap(broken("\n# \(name)\n## A {gate}\n"))
        XCTAssertEqual(issue.line, 2)
        XCTAssertEqual(issue.message, "A type name is longer than \(TrackerWorkflow.longestName) characters.")
        let longest = String(repeating: "я", count: TrackerWorkflow.longestName)
        XCTAssertEqual(try XCTUnwrap(self.read("# \(longest)\n## A {gate}\n")).header.name, longest)
    }

    // A full type file is held to what a task cycle is: stages, at most
    // twenty, the last a gate, and the file at most 64 KiB.
    func testAFullFileKeepsTheLimitsOfATaskCycle() throws {
        XCTAssertEqual(broken("# Пост\nТолько вступление.\n")?.message, "This cycle has no stages.")
        XCTAssertEqual(broken("# Пост\n## A\n")?.message, "The last stage of the task cycle must be a gate.")
        let many = (1...21).map { "## S\($0) {gate}" }.joined(separator: "\n")
        XCTAssertEqual(broken("# Пост\n" + many + "\n")?.line, 22)
        let long = "# Пост\n## A {gate}\n" + String(repeating: "x", count: TrackerWorkflow.maximumBytes)
        XCTAssertEqual(broken(long)?.message, "The file is longer than \(TrackerWorkflow.maximumBytes) bytes.")
    }

    // A full file without its # heading reads, its name left to the build.
    func testAFullFileWithoutAHeadingReads() throws {
        let read = try XCTUnwrap(self.read("Вступление.\n\n## A {gate}\n"))
        XCTAssertEqual(read.header, TrackerTypeHeader(name: nil, sign: nil, colour: nil, line: 1))
        XCTAssertEqual(read.intro, "Вступление.")
        XCTAssertEqual(workflow(read)?.cycles[.task]?.stages.map(\.id), ["a"])
    }

    func testExtendsAnotherTypeNeedsAName() throws {
        let issue = try XCTUnwrap(broken("<!-- saqlume-workflow: extends feature -->\n## Build {id: build}\nMore.\n"))
        XCTAssertEqual(issue.line, 1)
        XCTAssertEqual(issue.message, "A type over another one needs a # heading with its name.")
        XCTAssertEqual(
            broken("<!-- saqlume-workflow: extends feature -->\n# {sign: bug}\n")?.message,
            "A type over another one needs a # heading with its name.")

        let named = try XCTUnwrap(
            self.read("<!-- saqlume-workflow: extends feature -->\n# Баг {sign: bug, colour: red}\n\n## Build {id: build}\nСлучай сначала.\n", key: "bug"))
        XCTAssertEqual(named.base, .type(.feature))
        XCTAssertEqual(named.header, TrackerTypeHeader(name: "Баг", sign: .set("bug"), colour: "red", line: 2))
        guard case .overlay(let overlay) = named.document else { return XCTFail("not an addition") }
        let feature = try TrackerWorkflow.parse("# Task\n## Build {id: build}\nWork.\n## Done {id: done, gate}\n").get()
        let built = try overlay.applied(to: feature).get()
        XCTAssertEqual(built.cycles[.task]?.stage("build")?.text, "Work.\n\nСлучай сначала.")
        XCTAssertEqual(built.cycles[.task]?.stages.map(\.id), ["build", "done"])
    }

    // `extends` without a key lies over the same type below: its name, sign
    // and colour may come from there.
    func testExtendsTheSameTypeBelowNeedsNoName() throws {
        let bare = try XCTUnwrap(self.read("<!-- saqlume-workflow: extends -->\nВступление.\n## Build {id: build}\nMore.\n"))
        XCTAssertEqual(bare.base, .below)
        XCTAssertEqual(bare.header, TrackerTypeHeader(name: nil, sign: nil, colour: nil, line: 1))
        XCTAssertEqual(bare.intro, "Вступление.")
        guard case .overlay = bare.document else { return XCTFail("not an addition") }

        let empty = try XCTUnwrap(self.read("<!-- saqlume-workflow: extends -->\n"))
        XCTAssertEqual(empty.base, .below)
        XCTAssertEqual(empty.intro, "")

        let look = try XCTUnwrap(self.read("<!-- saqlume-workflow: extends -->\n# {colour: teal}\n"))
        XCTAssertEqual(look.header, TrackerTypeHeader(name: nil, sign: nil, colour: "teal", line: 2))
    }

    // The intro is all before the first `##`: the lines before the `#` and
    // under it. A type section in it is no stage's: it warns and stays.
    func testTheIntroRunsToTheFirstStage() throws {
        let text = """
            Сверху.
            # Пост
            Под заголовком.
            ### Срочный {type: urgent}
            Тоже вступление.
            ## Вышел {gate}
            """
        let read = try XCTUnwrap(self.read(text))
        XCTAssertEqual(read.intro, "Сверху.\nПод заголовком.\n### Срочный {type: urgent}\nТоже вступление.")
        XCTAssertEqual(read.header.line, 2)
        XCTAssertEqual(
            warnings(read),
            [TrackerWorkflowReading.strayTypeSection(line: 4)])
    }

    // The header's warnings stand with the document's, in the order of lines.
    func testTheHeadersWarningsGoWithTheDocuments() throws {
        let read = try XCTUnwrap(self.read("# Пост {colour: beige}\n## A {gate, shape}\n<!-- open\n"))
        XCTAssertEqual(warnings(read).map(\.line), [1, 2, 3])
    }

    // MARK: - The texts of «New type…» and «Sign and colour…» (step 8)

    // A new type from nothing reads at once in either language: one stage,
    // a gate, an intro without the comment, no warning.
    func testANewTypesFileFromNothingReads() throws {
        for language in AppLanguage.Resolved.allCases {
            let text = TrackerTypeFileText.new(
                name: "Пост", base: nil, sign: "comment", colour: "orange", language: language)
            let read = try XCTUnwrap(self.read(text), "\(language)")
            XCTAssertEqual(read.header.name, "Пост")
            XCTAssertEqual(read.header.sign, .set("comment"))
            XCTAssertEqual(read.header.colour, "orange")
            XCTAssertFalse(read.intro.isEmpty)
            XCTAssertFalse(read.intro.contains("sparkles"), read.intro)
            let cycle = try XCTUnwrap(workflow(read)?.cycles[.task])
            XCTAssertEqual(cycle.stages.map(\.id), ["done"])
            XCTAssertTrue(cycle.stages[0].gate)
            XCTAssertFalse(cycle.stages[0].text.isEmpty)
            XCTAssertEqual(warnings(read), [], "\(language)")
        }
    }

    // Task 425: the comment of a new type says how to declare a field,
    // with a line to copy and the four kinds; the file still declares none.
    func testANewTypeFileSaysHowToDeclareAField() throws {
        for language in AppLanguage.Resolved.allCases {
            for base in [nil, post] {
                let text = TrackerTypeFileText.new(
                    name: "Пост", base: base, sign: nil, colour: nil, language: language)
                // The hint's comment, not the mark's.
                let opened = try XCTUnwrap(text.range(of: "<!--\n"))
                let comment = try XCTUnwrap(text[opened.upperBound...].components(separatedBy: "-->").first)
                let day = language == .ru ? "### День выхода" : "### Release day"
                XCTAssertTrue(comment.contains("\(day) {field: day, date, important}"), comment)
                for kind in ["date", "choice", "choices", "text"] {
                    XCTAssertTrue(comment.contains(kind), "\(kind): \(comment)")
                }
                XCTAssertTrue(comment.contains("owner"), comment)
                let read = try XCTUnwrap(self.read(text, key: base == nil ? "post" : "digest"))
                XCTAssertEqual(read.fields, [])
                XCTAssertEqual(warnings(read), [], "\(language)")
            }
        }
    }

    // Over another type: the mark of its key first, the heading alone.
    func testANewTypesFileOverAnotherIsAnAddition() throws {
        let text = TrackerTypeFileText.new(name: "Digest", base: post, sign: nil, colour: nil, language: .en)
        XCTAssertTrue(text.hasPrefix("<!-- saqlume-workflow: extends post -->\n"), text)
        let read = try XCTUnwrap(self.read(text, key: "digest"))
        XCTAssertEqual(read.base, .type(post))
        XCTAssertEqual(read.header.name, "Digest")
        XCTAssertNil(read.header.sign)
        XCTAssertEqual(read.intro, "")
        XCTAssertEqual(warnings(read), [])
    }

    // A name that would read as tags, a comment or two lines is no name.
    func testANameOfATypeIsOneLineWithoutBracesOrComments() {
        XCTAssertNil(TrackerTypeFileText.nameProblem("Пост для блога"))
        for name in ["", "a {b}", "a}", "<!-- a", "a -->", "a\nb", "a\tb", String(repeating: "x", count: 61)] {
            XCTAssertNotNil(TrackerTypeFileText.nameProblem(name), name)
        }
    }

    // The tags of a heading change in their place, the others stay as
    // written; the file keeps its CRLF ends and its byte order mark.
    func testALookChangesOnlyTheTagsOfTheHeading() {
        XCTAssertEqual(
            TrackerTypeFileText.retagged("# Пост {sign: comment, Colour: orange, x}", [("sign", "eye"), ("colour", nil)]),
            "# Пост {sign: eye, x}")
        XCTAssertEqual(TrackerTypeFileText.retagged("# Пост {sign: comment}  ", [("sign", nil)]), "# Пост")
        XCTAssertEqual(TrackerTypeFileText.retagged("# Пост", [("colour", "blue")]), "# Пост {colour: blue}")
        let file = "\u{FEFF}# Post {colour: red}\r\nAbout.\r\n\r\n## Out {id: out, gate}\r\nGo.\r\n"
        XCTAssertEqual(
            TrackerTypeFileText.settingLook(in: file, name: "Post", sign: "pin", colour: "red"),
            "\u{FEFF}# Post {colour: red, sign: pin}\r\nAbout.\r\n\r\n## Out {id: out, gate}\r\nGo.\r\n")
        // A heading with a comment in its line is not rewritten.
        XCTAssertNil(
            TrackerTypeFileText.settingLook(
                in: "# Post <!-- mine --> {colour: red}\n## Out {id: out, gate}\n", name: "Post", sign: nil, colour: nil))
        // No heading: one after the mark, before the stages; at the top
        // without a mark.
        let mark = TrackerWorkflowDocument.extendsMark
        XCTAssertEqual(
            TrackerTypeFileText.settingLook(in: mark + "\n## Out {id: out}\nGo.\n", name: "Post", sign: nil, colour: "teal"),
            mark + "\n# Post {colour: teal}\n\n## Out {id: out}\nGo.\n")
        XCTAssertEqual(
            TrackerTypeFileText.settingLook(in: "## Out {id: out, gate}\n", name: "Post", sign: "pin", colour: nil),
            "# Post {sign: pin}\n\n## Out {id: out, gate}\n")
    }

    // A key goes last into the types of the task heading, or the list that
    // applies with it into a heading without them, or a heading at the end
    // of a file with none.
    func testAKeyGoesIntoTheListOfTheTaskHeading() {
        let key = post
        let list = TrackerTypeKey.standard
        XCTAssertEqual(
            TrackerTypeFileText.addingType(key, to: "# Задача {types: feature  bug}\n## A {id: a, gate}\n", list: list, language: .ru),
            "# Задача {types: feature  bug post}\n## A {id: a, gate}\n")
        XCTAssertEqual(
            TrackerTypeFileText.addingType(key, to: "Intro.\r\n\r\n# Task\r\n## A {id: a, gate}\r\n", list: list, language: .en),
            "Intro.\r\n\r\n# Task {types: feature bug debt post}\r\n## A {id: a, gate}\r\n")
        let listed = "# Task {types: post feature}\n"
        XCTAssertEqual(TrackerTypeFileText.addingType(key, to: listed, list: list, language: .en), listed)
        let mark = TrackerWorkflowDocument.extendsMark
        XCTAssertEqual(
            TrackerTypeFileText.addingType(key, to: mark + "\n\n# Epic\n## Plan {id: plan}\n", list: list, language: .ru),
            mark + "\n\n# Epic\n## Plan {id: plan}\n\n# Задача {types: feature bug debt post}\n")
        XCTAssertNil(TrackerTypeFileText.addingType(key, to: "# Task <!-- x --> {types: bug}\n", list: list, language: .en))
    }

    // A standard type back in the list stands before the ones that follow it
    // in the standard order, so that the feature is the default again; the
    // rest of the list keeps its order (task 534).
    func testAStandardKeyGoesBackToItsPlaceInTheList() {
        func adding(_ key: TrackerTypeKey, _ types: String) -> String? {
            TrackerTypeFileText.addingType(
                key, to: "# Task {types: \(types)}\n", list: TrackerTypeKey.standard, language: .en)
        }
        XCTAssertEqual(adding(.feature, "bug debt post"), "# Task {types: feature bug debt post}\n")
        XCTAssertEqual(adding(.bug, "post feature Debt"), "# Task {types: post feature bug Debt}\n")
        XCTAssertEqual(adding(.bug, "debt feature"), "# Task {types: bug debt feature}\n")
        XCTAssertEqual(adding(.debt, "feature post"), "# Task {types: feature post debt}\n")
        XCTAssertEqual(adding(.bug, ""), "# Task {types: bug}\n")
    }

    // A key leaves the list wherever it stands and however it is written;
    // the other tags, the line ends and a byte order mark stay (task 534).
    func testAKeyLeavesTheListOfTheTaskHeading() {
        func removing(_ key: TrackerTypeKey, _ text: String, _ language: AppLanguage.Resolved = .en) -> String? {
            TrackerTypeFileText.removingType(
                key, from: text, list: TrackerTypeKey.standard + [post], language: language)
        }
        func types(_ key: TrackerTypeKey, _ types: String) -> String? {
            removing(key, "# Task {sign: pin, types: \(types), colour: blue}\n")
        }
        XCTAssertEqual(types(.feature, "feature bug post"), "# Task {sign: pin, types: bug post, colour: blue}\n")
        XCTAssertEqual(types(.bug, "feature bug post"), "# Task {sign: pin, types: feature post, colour: blue}\n")
        XCTAssertEqual(types(post, "feature bug post"), "# Task {sign: pin, types: feature bug, colour: blue}\n")
        XCTAssertEqual(types(.bug, "BUG feature bug"), "# Task {sign: pin, types: feature, colour: blue}\n")
        XCTAssertEqual(
            removing(.bug, "\u{FEFF}Intro.\r\n\r\n# Task\r\n## A {id: a, gate}\r\n"),
            "\u{FEFF}Intro.\r\n\r\n# Task {types: feature debt post}\r\n## A {id: a, gate}\r\n")
        let mark = TrackerWorkflowDocument.extendsMark
        XCTAssertEqual(removing(.bug, mark + "\n", .ru), mark + "\n\n# Задача {types: feature debt post}\n")
        XCTAssertNil(removing(.bug, "# Task <!-- x --> {types: bug feature}\n"))
    }

    // The default goes first; the rest keep their order.
    func testAKeyGoesFirstInTheListOfTheTaskHeading() {
        func first(_ key: TrackerTypeKey, _ text: String, _ language: AppLanguage.Resolved = .en) -> String? {
            TrackerTypeFileText.puttingFirst(
                key, in: text, list: TrackerTypeKey.standard + [post], language: language)
        }
        XCTAssertEqual(
            first(post, "# Task {sign: pin, types: feature bug post, colour: blue}\n"),
            "# Task {sign: pin, types: post feature bug, colour: blue}\n")
        XCTAssertEqual(first(.bug, "# Task {types: feature BUG debt bug}\n"), "# Task {types: bug feature debt}\n")
        XCTAssertEqual(first(.bug, "# Task {sign: pin}\r\n"), "# Task {sign: pin, types: bug feature debt post}\r\n")
        let mark = TrackerWorkflowDocument.extendsMark
        XCTAssertEqual(first(.debt, mark + "\n", .ru), mark + "\n\n# Задача {types: debt feature bug post}\n")
        XCTAssertNil(first(.bug, "# Task <!-- x --> {types: feature bug}\n"))
    }

    // MARK: - Fields (task 425)

    private func field(
        _ key: String, _ name: String, _ kind: TrackerTypeField.Kind, options: [(String, String)] = [],
        important: Bool = false, owner: Bool = false, hint: String = "", line: Int
    ) -> TrackerTypeField {
        TrackerTypeField(
            key: key, name: name, kind: kind,
            options: options.map { TrackerTypeField.Option(key: $0.0, name: $0.1) }, important: important, owner: owner,
            hint: hint, line: line)
    }

    // Each kind reads with its tags, options and hint; the fields' lines are
    // no part of the intro, as stages are not (task 425).
    func testAFieldOfEachKindReads() throws {
        let text = """
            # Пост {sign: pencil, colour: orange}
            Задача здесь — один пост.

            ### День выхода {field: day, date, important}
            День, когда пост выходит в Telegram.

            ### Каналы {field: channels, choices, important}
            - ru
            - en
            - linkedin: LinkedIn
            Где пост выходит.
            LinkedIn — раз в неделю.

            ### Выходы {field: links, text, owner}
            Ссылки через запятую.

            ### Тон {field: tone, choice}
            - calm: Спокойный
            - loud: Громкий

            ## Сырьё {id: material}
            Собери.
            ## Вышел {id: out, gate}
            """
        let read = try XCTUnwrap(self.read(text))
        XCTAssertEqual(read.intro, "Задача здесь — один пост.")
        XCTAssertEqual(
            read.fields,
            [
                field("day", "День выхода", .date, important: true, hint: "День, когда пост выходит в Telegram.", line: 4),
                field(
                    "channels", "Каналы", .choices, options: [("ru", "ru"), ("en", "en"), ("linkedin", "LinkedIn")],
                    important: true, hint: "Где пост выходит.\nLinkedIn — раз в неделю.", line: 7),
                field("links", "Выходы", .text, owner: true, hint: "Ссылки через запятую.", line: 14),
                field("tone", "Тон", .choice, options: [("calm", "Спокойный"), ("loud", "Громкий")], line: 17),
            ])
        XCTAssertEqual(read.fieldDrops, [])
        XCTAssertEqual(warnings(read), [])
        XCTAssertEqual(try XCTUnwrap(workflow(read)?.cycles[.task]).stages.map(\.id), ["material", "out"])
    }

    // The lines of a text field that show how a number opens are its links,
    // the others its hint; one written wrong stays in the hint with a
    // warning (task 492).
    func testTheLinksOfATextField() throws {
        func links(_ lines: String) -> (links: [String], hint: String?, warned: [Int]) {
            let got = declared("### MR {field: mr, text}\n" + lines)
            return (
                got.fields.first?.links.map { "\($0.pattern) \($0.address)" } ?? [], got.fields.first?.hint,
                got.warnings.map(\.line)
            )
        }
        var got = links("- !{n}: https://git.example/app/{n}\n- api!{n}: HTTP://git.example/{n}/{n}\nНомера.")
        XCTAssertEqual(got.links, ["!{n} https://git.example/app/{n}", "api!{n} HTTP://git.example/{n}/{n}"])
        XCTAssertEqual(got.hint, "Номера.")
        XCTAssertEqual(got.warned, [])
        // Lines of a hint, as before the task: no {n} at all, no address of
        // the web, no list.
        for line in [
            "- Правила: https://git.example/rules", "- номера {n}: через запятую", "- просто строка",
            "TT-{n}: https://jira.example/{n}", "- TT-{n}: file:///etc/{n}",
        ] {
            got = links(line)
            XCTAssertEqual(got.links, [], line)
            XCTAssertEqual(got.hint, line)
            XCTAssertEqual(got.warned, [], line)
        }
        // Links written wrong.
        for line in [
            "- TT: https://jira.example/{n}", "- {n}-{n}: https://jira.example/{n}",
            "- TT {n}: https://jira.example/{n}", "- TT-{n}: https://jira.example/browse",
            "- TT-{n}: https:///{n}", "- TT-{n}: https://jira.example/a {n}",
        ] {
            got = links(line)
            XCTAssertEqual(got.links, [], line)
            XCTAssertEqual(got.hint, line)
            XCTAssertEqual(got.warned, [3], line)
        }
        // The same twice, and more than a field takes: the first ones stand.
        got = links("- !{n}: https://a.example/{n}\n- !{n}: https://b.example/{n}")
        XCTAssertEqual(got.links, ["!{n} https://a.example/{n}"])
        XCTAssertEqual(got.warned, [4])
        got = links((1...12).map { "- a\($0)-{n}: https://a.example/{n}" }.joined(separator: "\n"))
        XCTAssertEqual(got.links.count, TrackerTypeField.mostLinks)
        XCTAssertEqual(got.warned, [13])
        // Of text alone: elsewhere the line is an option or a hint, as it was.
        XCTAssertEqual(declared("### День {field: day, date}\n- !{n}: https://a.example/{n}").fields.first?.links, [])
    }

    // A field with no name of its own is named by its key; `drop` takes a
    // field of the base away and is no field itself (task 425).
    func testADropAndANamelessFieldRead() throws {
        let text = """
            <!-- saqlume-workflow: extends -->
            # Пост
            ### {field: day, date}
            ### Ненужное {field: links, drop}
            """
        let read = try XCTUnwrap(self.read(text))
        XCTAssertEqual(read.fields, [field("day", "day", .date, line: 3)])
        XCTAssertEqual(read.fieldDrops, [TrackerTypeFieldDrop(key: "links", line: 4)])
        XCTAssertEqual(read.intro, "")
        XCTAssertEqual(warnings(read), [])
    }

    /// The fields and the warnings of a file whose `#` heading stands on
    /// line 1 and [section] under it from line 2.
    private func declared(_ section: String, file: StaticString = #filePath, line: UInt = #line)
        -> (fields: [TrackerTypeField], warnings: [TrackerWorkflowIssue])
    {
        let read = self.read("# Пост\n" + section + "\n## Вышел {gate}\n", file: file, line: line)
        return (read?.fields ?? [], warnings(read))
    }

    private func issue(_ line: Int, _ message: String) -> TrackerWorkflowIssue {
        TrackerWorkflowIssue(line: line, message: message)
    }

    // Each row of the design's table of errors: the line warned of and what
    // is left of the field (task 425).
    func testFieldDeclarationErrors() {
        let skipped = "the field is skipped."
        // No key.
        var got = declared("### День {field, date}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(got.warnings, [issue(2, "A field needs a key: {field: <key>, …}; " + skipped)])
        // No field tag, a kind among the tags (review of task 425, finding
        // 7): a field's section all the same, and no text of the intro.
        let untagged = read("# Пост\nВступление.\n### День выхода {date, important}\nКогда выходит.\n## Вышел {gate}\n")
        XCTAssertEqual(untagged?.fields, [])
        XCTAssertEqual(untagged?.intro, "Вступление.")
        XCTAssertEqual(warnings(untagged), [issue(3, "A field needs a key: {field: <key>, …}; " + skipped)])
        // A plain `###` with a tag of no kind stays the intro's text.
        let plain = read("# Пост\n### Заметки {row}\nТекст.\n## Вышел {gate}\n")
        XCTAssertEqual(plain?.intro, "### Заметки {row}\nТекст.")
        XCTAssertEqual(warnings(plain), [])
        // A key off the rule.
        got = declared("### День {field: Day!, date}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(
            got.warnings,
            [
                issue(
                    2,
                    "\"Day!\" is not a field key: 1 to 40 characters of a-z, 0-9 and -, starting with a letter or a digit; "
                        + skipped)
            ])
        // A key twice in the file: the second goes.
        got = declared("### День {field: day, date}\n### Ещё день {field: day, text}")
        XCTAssertEqual(got.fields, [field("day", "День", .date, line: 2)])
        XCTAssertEqual(got.warnings, [issue(3, "The field day is declared twice in the file; the second is skipped.")])
        // No kind.
        got = declared("### День {field: day, important}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(got.warnings, [issue(2, "A field needs one kind: date, choice, choices or text; " + skipped)])
        // Two kinds.
        got = declared("### День {field: day, date, text}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(got.warnings, [issue(2, "A field takes one kind, not date and text; " + skipped)])
        // A kind there is none of: an unknown tag, and so no kind.
        got = declared("### День {field: day, number}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(
            got.warnings,
            [
                issue(2, "Unknown tag \"number\" is ignored."),
                issue(2, "A field needs one kind: date, choice, choices or text; " + skipped),
            ])
        // A choice with no option.
        got = declared("### Тон {field: tone, choice}\nБез вариантов.")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(
            got.warnings, [issue(2, "A choice field needs an option, a line \"- <key>: <name>\"; " + skipped)])
        // An option off the key rule: its line is the hint's.
        got = declared("### Каналы {field: channels, choices}\n- ru\n- Телеграм")
        XCTAssertEqual(got.fields, [field("channels", "Каналы", .choices, options: [("ru", "ru")], hint: "- Телеграм", line: 2)])
        XCTAssertEqual(
            got.warnings,
            [
                issue(
                    4,
                    "\"Телеграм\" is not an option key: 1 to 40 characters of a-z, 0-9 and -, starting with a letter or a digit; the line is read as the hint."
                )
            ])
        // An option twice: the second goes.
        got = declared("### Каналы {field: channels, choices}\n- ru\n- ru: Русский")
        XCTAssertEqual(got.fields, [field("channels", "Каналы", .choices, options: [("ru", "ru")], line: 2)])
        XCTAssertEqual(got.warnings, [issue(4, "The option ru is given twice; the second is skipped.")])
        // 41 options: the 41st goes, warned of once.
        let many = (1...42).map { "- o\($0)" }.joined(separator: "\n")
        got = declared("### Много {field: many, choice}\n" + many)
        XCTAssertEqual(got.fields.first?.options.map(\.key), (1...40).map { "o\($0)" })
        XCTAssertEqual(got.fields.first?.hint, "")
        XCTAssertEqual(got.warnings, [issue(43, "A field takes at most 40 options; the rest are skipped.")])
        // A name of 61 characters.
        let long = String(repeating: "д", count: 61)
        got = declared("### \(long) {field: day, date}")
        XCTAssertEqual(got.fields, [])
        XCTAssertEqual(got.warnings, [issue(2, "A field name is longer than 60 characters; " + skipped)])
        // A name of 60 is a name.
        let sixty = String(repeating: "д", count: 60)
        XCTAssertEqual(declared("### \(sixty) {field: day, date}").fields, [field("day", sixty, .date, line: 2)])
        // An unknown tag does nothing; the field stands.
        got = declared("### День {field: day, date, wide}")
        XCTAssertEqual(got.fields, [field("day", "День", .date, line: 2)])
        XCTAssertEqual(got.warnings, [issue(2, "Unknown tag \"wide\" is ignored.")])
        // A heading with `field` and `type` both is a field, and `type` is a
        // tag it does not know.
        got = declared("### День {field: day, date, type: bug}")
        XCTAssertEqual(got.fields, [field("day", "День", .date, line: 2)])
        XCTAssertEqual(got.warnings, [issue(2, "Unknown tag \"type\" is ignored.")])
    }

    // A plain `###` ends a field, as it ends a type section: what follows is
    // the intro again (task 425).
    func testAPlainHeadingClosesAField() throws {
        let text = """
            # Пост
            Вступление.
            ### День {field: day, date}
            Подсказка.
            ### Заметки
            Снова вступление.
            ## Вышел {gate}
            """
        let read = try XCTUnwrap(self.read(text))
        XCTAssertEqual(read.intro, "Вступление.\n### Заметки\nСнова вступление.")
        XCTAssertEqual(read.fields, [field("day", "День", .date, hint: "Подсказка.", line: 3)])
        XCTAssertEqual(warnings(read), [])
    }
}

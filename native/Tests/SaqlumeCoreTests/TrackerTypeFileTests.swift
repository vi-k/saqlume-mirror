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
}

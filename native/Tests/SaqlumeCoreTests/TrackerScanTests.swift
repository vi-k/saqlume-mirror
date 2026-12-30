import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerScanTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fileManager = FileManager.default

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fileManager.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fileManager.removeItem(atPath: project)
        super.tearDown()
    }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fileManager.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    private func task(_ relative: String, title: String? = nil, order: Int? = nil) {
        var header = "---\n"
        if let title { header += "title: \(title)\n" }
        if let order { header += "order: \(order)\n" }
        write(relative + "/task.md", header + "---\nRequest.\n")
    }

    private func scan() -> TrackerIndex {
        TrackerScan.scan(project: project)
    }

    /// An edit of a task's request or entry in an editor changes nothing
    /// else the scan reads: its stamp is what makes it a change, and only
    /// of that task, so a tab of the neighbour is not read again.
    func testAnEditOfATasksTextChangesItsStampAlone() {
        task("1-one", title: "One")
        task("2-two", title: "Two")
        let before = scan()

        write("1-one/task.md", "---\ntitle: One\n---\nRequest, edited.\n")
        let after = scan()

        XCTAssertNotEqual(after, before, "an edit of the text is no change of the index")
        XCTAssertNotEqual(after.item(1)?.stamp, before.item(1)?.stamp)
        XCTAssertEqual(after.item(2)?.stamp, before.item(2)?.stamp)
        XCTAssertEqual(after.item(2), before.item(2))
    }

    /// A file laid in a task's folder by hand changes that task's stamp; a
    /// hidden one, the Finder's, does not.
    func testAFileLaidByHandChangesTheStampAndAHiddenOneDoesNot() throws {
        task("1-one", title: "One")
        let before = scan()

        write("1-one/.DS_Store", "x")
        XCTAssertEqual(scan().item(1)?.stamp, before.item(1)?.stamp)

        write("1-one/notes.txt", "x")
        XCTAssertNotEqual(scan().item(1)?.stamp, before.item(1)?.stamp)
    }

    /// The stamp is of the text, not of its time: an edit that puts the time
    /// back is another stamp, and a file that becomes a folder of the same
    /// name, which the answer about the task no longer lists, too (codex's
    /// review of task 159's backlog, finding 7).
    func testTheStampIsOfTheTextAndOfWhatEachNameIs() throws {
        task("1-one", title: "One")
        write("1-one/plan.md", "Plan.")
        let path = tracker + "/1-one/task.md"
        let time = try fileManager.attributesOfItem(atPath: path)[.modificationDate] as? Date
        let before = scan().item(1)?.stamp

        try "---\ntitle: One\n---\nRequest!\n".write(toFile: path, atomically: false, encoding: .utf8)
        try fileManager.setAttributes([.modificationDate: time as Any], ofItemAtPath: path)
        let edited = scan().item(1)?.stamp
        XCTAssertNotEqual(edited, before)

        try fileManager.removeItem(atPath: tracker + "/1-one/plan.md")
        try fileManager.createDirectory(atPath: tracker + "/1-one/plan.md", withIntermediateDirectories: false)
        XCTAssertNotEqual(scan().item(1)?.stamp, edited)
    }

    /// An item encoded without a stamp, as an older one is, decodes.
    func testAnItemWithoutAStampDecodes() throws {
        task("1-one", title: "One")
        var item = try XCTUnwrap(scan().item(1))
        item.stamp = nil
        let data = try JSONEncoder().encode(item)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("stamp"))
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), item)
    }

    /// The review the app runs goes on the wire with the item and comes
    /// back the same; the protocol's encoder writes its keys as the window
    /// reads them (task 390).
    func testAReviewRunGoesOnTheWire() throws {
        task("1-one", title: "One")
        var item = try XCTUnwrap(scan().item(1))
        let since = try XCTUnwrap(RoutineFormat.moment("2026-12-17T15:40:00+05:00"))
        let codex = ReviewAgent(vendor: .codex, model: "gpt-6.3", effort: "high")
        item.reviewRun = ReviewRun(
            id: "abc", phase: .waiting, step: .judge, stage: "review", brief: 2, judgeBrief: 3, agent: nil,
            reviewer: codex, since: since, until: since.addingTimeInterval(3600), again: true, told: false,
            out: [ReviewOut(agent: codex, why: .limit, until: since.addingTimeInterval(3600), said: "spent")])
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), item)
        item.reviewRun = nil
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("review"))

        item.reviewRun = ReviewRun(
            id: "abc", phase: .reviewer, step: .reviewer, stage: "review", brief: 2, judgeBrief: 3, agent: codex,
            since: since)
        let wire = try ProtocolCodec.encodeDomain(item)
        guard case let .object(run)? = wire["review_run"] else { return XCTFail("no review_run: \(wire)") }
        XCTAssertEqual(run["judge_brief"], .number(3))
        XCTAssertEqual(run["agent"], .object(["vendor": .string("codex"), "model": .string("gpt-6.3"), "effort": .string("high")]))
        guard case let .string(said)? = run["since"] else { return XCTFail("no since: \(run)") }
        XCTAssertEqual(RoutineFormat.moment(said), since)
    }

    func testEpicWithTasksAndLooseTask() {
        write("3-epic/epic.md", "---\ntitle: Big\n---\n")
        task("3-epic/5-second", title: "Second", order: 2048)
        task("3-epic/4-first", title: "First", order: 1024)
        task("2-loose", title: "Loose")
        let index = scan()
        XCTAssertTrue(index.exists)
        XCTAssertEqual(index.items.map(\.number), [2, 3, 4, 5])
        XCTAssertEqual(index.items.map(\.isEpic), [false, true, false, false])
        XCTAssertEqual(index.items.map(\.epic), [nil, nil, 3, 3])
        XCTAssertEqual(index.items[2].folder, "3-epic/4-first")
        XCTAssertEqual(index.items[1].title, "Big")
        XCTAssertEqual(index.highestNumber, 5)
        XCTAssertEqual(index.item(4)?.title, "First")
        XCTAssertNil(index.item(9))
    }

    func testTheIndexCarriesHolderAndMode() {
        write("3-epic/epic.md", "---\ntitle: Big\nsession: claude A\nmode: auto\n---\n")
        write(
            "3-epic/4-first/task.md",
            "---\ntitle: First\nstatus: working\nsession: codex B\n---\n")
        task("2-loose", title: "Loose")
        let index = scan()
        XCTAssertEqual(index.item(3)?.session, "claude A")
        XCTAssertEqual(index.item(3)?.mode, .auto)
        XCTAssertEqual(index.item(4)?.session, "codex B")
        XCTAssertEqual(index.item(4)?.mode, .interactive)
        XCTAssertNil(index.item(2)?.session)
        XCTAssertEqual(index.item(2)?.mode, .interactive)
    }

    func testSymlinkIsAnAliasNotATask() throws {
        task("14-new", title: "New")
        try fileManager.createSymbolicLink(
            atPath: tracker + "/14-old", withDestinationPath: "14-new")
        let index = scan()
        XCTAssertEqual(index.items.count, 1)
        XCTAssertEqual(index.items[0].number, 14)
        XCTAssertFalse(index.items[0].duplicate)
        XCTAssertEqual(index.aliases["14-old"], "14-new")
    }

    /// The highest number seen, which an old tracker's first `.last-number`
    /// takes, counts links and closed items.
    func testHighestNumberCountsAliasesAndClosed() throws {
        task("3-a")
        write("7-b/task.md", "---\nstatus: done\nclosed: 2026-11-01T10:00:00+05:00\n---\n")
        try fileManager.createSymbolicLink(atPath: tracker + "/9-gone", withDestinationPath: "7-b")
        let index = scan()
        XCTAssertEqual(index.highestNumber, 9)
        // Seen, not given out: without `.last-number` no number is known.
        XCTAssertNil(index.lastNumber)
    }

    /// The next number comes from `.last-number` alone; a folder made by
    /// hand gives none.
    func testTheNextNumberComesFromTheLastNumberFile() {
        task("25-x")
        write(".last-number", "20\n")
        let index = scan()
        XCTAssertEqual(index.lastNumber, 20)
        XCTAssertEqual(index.nextNumber(), 21)
        XCTAssertEqual(index.highestNumber, 25)

        write(".last-number", "0\n")
        XCTAssertEqual(scan().lastNumber, 0)
        XCTAssertEqual(scan().nextNumber(), 1)
    }

    /// A file in a task's folder is no number given out, a dated design
    /// put there among them: task 2027 of 2026-11-30 came after
    /// `26-explorer-2/2026-11-30-explorer-2-design.md`, where 27 was due.
    func testAFileNamedLikeANumberIsNoNumber() {
        task("26-explorer-2")
        write("26-explorer-2/2026-11-30-explorer-2-design.md", "# Design\n")
        write("3-epic/epic.md", "---\ntitle: Big\n---\n")
        task("3-epic/4-first")
        write("3-epic/4-first/2026-11-30-report.md", "# Report\n")
        write("2026-11-30-loose.md", "# Loose\n")
        let index = scan()
        XCTAssertEqual(index.highestNumber, 26)
    }

    /// A dated folder is no number either, in a task's folder, deeper or at
    /// the top: shots or a report kept in `2026-11-30-shots/` gave 2027 as
    /// the dated file did.
    func testAFolderNamedLikeADateIsNoNumber() {
        task("26-explorer-2")
        write("26-explorer-2/2026-11-30-shots/one.png", "png")
        write("3-epic/epic.md", "---\ntitle: Big\n---\n")
        task("3-epic/4-first")
        write("3-epic/4-first/2026-11-30-report/report.md", "# Report\n")
        write("5-lone/6-y/2026-11-30-deep/a.md", "# Deep\n")
        write("2026-11-30-loose/a.md", "# Loose\n")
        let index = scan()
        XCTAssertEqual(index.highestNumber, 26)
        XCTAssertEqual(index.items.map(\.number), [3, 4, 26])
    }

    /// A task numbered past a year keeps its number, whatever its slug reads.
    func testATaskWhoseNameReadsAsADateIsStillATask() {
        task("2026-11-30-release")
        let index = scan()
        XCTAssertEqual(index.items.map(\.number), [2026])
        XCTAssertEqual(index.highestNumber, 2026)
    }

    /// The numbers of removed items stay given out.
    func testTheLastNumberFileRaisesTheHighest() {
        task("2-x")
        write(".last-number", "7\n")
        XCTAssertEqual(scan().highestNumber, 7)

        write(".last-number", "1\n")
        XCTAssertEqual(scan().highestNumber, 2)
        XCTAssertEqual(scan().lastNumber, 1)
    }

    func testABrokenLastNumberFileIsIgnored() {
        task("2-x")
        write(".last-number", "x\n")
        XCTAssertEqual(scan().highestNumber, 2)
        XCTAssertNil(scan().lastNumber)
        write(".last-number", "-3\n")
        XCTAssertNil(scan().lastNumber)
    }

    func testTwoFoldersOneNumberAreDuplicates() {
        task("5-one", title: "One")
        task("5-two", title: "Two")
        task("6-other")
        let index = scan()
        XCTAssertEqual(index.items.map(\.duplicate), [true, true, false])
        XCTAssertEqual(index.items.map(\.folder), ["5-one", "5-two", "6-other"])
    }

    /// Who held a task, and the counts of its stage's limits, are the
    /// scan's of a twin too: marking the twins made the item anew and lost
    /// the fields set after it was made (task 182).
    func testATwinKeepsWhoHeldItAndItsLimits() throws {
        write(
            "5-one/task.md",
            "---\ntitle: One\nstatus: done\nheld_by: claude A\nheld_before: claude B, codex t-1\n"
                + "stage: review\nrounds: review 2\n---\n")
        let alone = try XCTUnwrap(scan().item(5))
        XCTAssertNotNil(alone.limits)
        task("5-two", title: "Two")
        let one = try XCTUnwrap(scan().items.first { $0.folder == "5-one" })
        XCTAssertTrue(one.duplicate)
        XCTAssertEqual(one.heldBy, "claude A")
        XCTAssertEqual(one.heldBefore, ["claude B", "codex t-1"])
        XCTAssertEqual(one.limits, alone.limits)
        // On the wire as the window reads them.
        let fields = try ProtocolCodec.encodeDomain(one)
        XCTAssertEqual(fields["held_by"], .string("claude A"))
        XCTAssertEqual(fields["held_before"], .array([.string("claude B"), .string("codex t-1")]))
    }

    func testMissingTitleComesFromSlug() {
        task("8-fix-the-thing")
        task("9")
        write("10-broken/task.md", "---\ntitle: Lost\n")
        let index = scan()
        XCTAssertEqual(index.item(8)?.title, "fix the thing")
        XCTAssertEqual(index.item(9)?.title, "#9")
        XCTAssertEqual(index.item(10)?.title, "broken")
        XCTAssertEqual(index.item(10)?.headerBroken, true)
        XCTAssertEqual(index.item(8)?.order, 8 * 1024)
    }

    func testNoTrackerFolder() {
        let index = scan()
        XCTAssertFalse(index.exists)
        XCTAssertEqual(index.items, [])
        XCTAssertEqual(index.nextNumber(), 1)
    }

    func testCountsEntriesAndImages() {
        write(
            "4-feed/task.md",
            "---\ntitle: Feed\n---\nBody\n\n## 2026-11-19 15:52 · owner\nA\n\n"
                + "## 2026-11-19 16:10 · note\nB ![](img-1.png)\n")
        write("4-feed/img-1.png", "x")
        write("4-feed/img-2.jpg", "x")
        write("4-feed/img-3.tiff", "x")
        write("4-feed/img-4.tif", "x")
        write("4-feed/photo.png", "x")
        let item = scan().item(4)
        XCTAssertEqual(item?.entries, 2)
        XCTAssertEqual(item?.images, 3)
    }

    func testStrayFilesAreIgnored() {
        task("2-real")
        write("notes.md", "x")
        write(".DS_Store", "x")
        write("2-real/.task.md.tmp-ab12cd34", "x")
        write("0-bad/task.md", "---\n---\n")
        write("empty-folder/other.txt", "x")
        write("6-no-file/readme.md", "x")
        let index = scan()
        XCTAssertEqual(index.items.map(\.number), [2])
        XCTAssertEqual(index.highestNumber, 6)
    }

    /// The file Foundation's atomic write puts beside `task.md` before it
    /// renames it in is no file of the task's: a scan that finds it in
    /// that moment reads the same list, so no new revision comes with the
    /// old title (`2026-12-06-flaky-outside-edit-report.md`).
    func testAnAtomicWritesFileIsNoChange() {
        task("2-real")
        write("2-real/notes.txt", "x")
        let before = scan()
        write("2-real/task.md.sb-dbecb6a4-02CwLa", "x")
        write("2-real/notes.txt.sb-0a1b2c3d-Zz9Yy8", "x")
        XCTAssertEqual(scan(), before)
        XCTAssertEqual(before.contents["2-real"], ["notes.txt", "task.md"])
        // Only that shape, and hidden names: a name like it is a file of
        // the task's.
        write("2-real/.DS_Store", "x")
        write("2-real/plan.sb-notes.md", "x")
        write("2-real/proof.sb-deadbeef-ABC123.md", "x")
        write("2-real/proof.sb-zzzzzzzz-ABC123", "x")
        // In any case, as git reads its line on such a volume.
        write("2-real/proof.sb-DEADBEEF-A1b2C3", "x")
        XCTAssertEqual(
            scan().contents["2-real"],
            ["notes.txt", "plan.sb-notes.md", "proof.sb-deadbeef-ABC123.md", "proof.sb-zzzzzzzz-ABC123", "task.md"])
        // A folder by that shape is the task's, as the history keeps it.
        write("2-real/assets.sb-deadbeef-ABC123/img.png", "x")
        XCTAssertTrue(scan().contents["2-real"]?.contains("assets.sb-deadbeef-ABC123") == true)
    }

    func testNotesPathWhenPresent() {
        task("2-real")
        XCTAssertNil(scan().notes)
        write("notes.md", "x")
        XCTAssertEqual(scan().notes, tracker + "/notes.md")
    }

    func testNotesDirectoryIsNotNotes() {
        task("2-real")
        try? fileManager.createDirectory(
            atPath: tracker + "/notes.md", withIntermediateDirectories: true)
        XCTAssertNil(scan().notes)
    }

    func testFolderWithoutEpicFileStillHoldsItsNumbers() {
        write("3-epic/14-x/task.md", "---\n---\n")
        write("4-lone/5-y/6-z/task.md", "---\n---\n")
        let index = scan()
        XCTAssertEqual(index.items, [])
        XCTAssertEqual(index.highestNumber, 14)
    }

    func testAliasInsideAnEpic() throws {
        write("3-epic/epic.md", "---\n---\n")
        task("3-epic/4-new")
        try fileManager.createSymbolicLink(
            atPath: tracker + "/3-epic/4-old", withDestinationPath: "4-new")
        let index = scan()
        XCTAssertEqual(index.aliases, ["3-epic/4-old": "3-epic/4-new"])
        XCTAssertEqual(index.items.map(\.number), [3, 4])
    }

    func testDanglingSymlinkIsStillAnAliasAndCounted() throws {
        task("2-real")
        try fileManager.createSymbolicLink(
            atPath: tracker + "/8-gone", withDestinationPath: "8-nowhere")
        let index = scan()
        XCTAssertEqual(index.aliases["8-gone"], "8-nowhere")
        XCTAssertEqual(index.highestNumber, 8)
        XCTAssertEqual(index.items.map(\.number), [2])
    }

    func testDuplicateBetweenEpicChildAndLooseTask() {
        write("3-epic/epic.md", "---\n---\n")
        task("3-epic/7-a")
        task("7-b")
        let index = scan()
        XCTAssertEqual(index.items.filter { $0.number == 7 }.map(\.duplicate), [true, true])
        XCTAssertFalse(index.item(3)!.duplicate)
    }

    func testBrokenEpicFileStillListsTheEpic() {
        write("3-epic/epic.md", "---\ntitle: Lost\n")
        task("3-epic/4-a")
        let index = scan()
        XCTAssertEqual(index.items.map(\.number), [3, 4])
        XCTAssertTrue(index.items[0].isEpic)
        XCTAssertTrue(index.items[0].headerBroken)
    }

    func testOrderSetNextToOrderMissing() {
        task("5-late", order: 100)
        task("2-default")
        task("1-first", order: 5000)
        XCTAssertEqual(scan().items.map(\.number), [5, 2, 1])
    }

    func testOddSlugsAreTasksLikeAnyOther() {
        task("13--x")
        task("14-Фото")
        XCTAssertEqual(scan().items.map(\.number), [13, 14])
    }

    func testTheScanCarriesTheStageKeys() throws {
        write(
            "1-new/task.md",
            "---\ntitle: New\nstatus: review\nstage: design\nentered: requirements, design\n"
                + "skipped: ux\naccepted: requirements\nworkflow: 1\nwait: 2\n---\nRequest.\n\n"
                + "## 2026-11-30 10:00 · note\nready for review by A\n")
        write("3-epic/epic.md", "---\ntitle: Epic\nat_gate: design\nworkflow: 1\n---\n")
        task("2-old", title: "Old")

        let index = scan()
        let new = try XCTUnwrap(index.item(1))
        XCTAssertEqual(new.stage, "design")
        XCTAssertEqual(new.entered, ["requirements", "design"])
        XCTAssertEqual(new.skipped, ["ux"])
        XCTAssertEqual(new.accepted, "requirements")
        XCTAssertTrue(new.marked)
        XCTAssertEqual(new.waitSince, 2)
        XCTAssertEqual(index.item(3)?.atGate, "design")
        XCTAssertEqual(index.item(3)?.marked, true)
        let old = try XCTUnwrap(index.item(2))
        XCTAssertNil(old.stage)
        XCTAssertFalse(old.marked)
        XCTAssertNil(old.waitSince)
        XCTAssertNil(index.workflowFile)

        // The fingerprint of the project's workflow file moves with the file.
        write("workflow.md", "one")
        let first = scan().workflowFile
        XCTAssertNotNil(first)
        write("workflow.md", "one two")
        XCTAssertNotEqual(scan().workflowFile, first)
    }

    /// A link at `.saqlume/tracker/workflow.md` is followed, as the workflow source
    /// reads it: an edit of the file it leads to moves the fingerprint, and
    /// a link that leads nowhere is no file (review 2026-12-02, M8).
    func testTheWorkflowFingerprintFollowsALink() throws {
        let outside = project + "/shared-workflow.md"
        try "one".write(toFile: outside, atomically: false, encoding: .utf8)
        try fileManager.createDirectory(atPath: tracker, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(
            atPath: tracker + "/workflow.md", withDestinationPath: outside)
        let first = try XCTUnwrap(scan().workflowFile)

        try "one two".write(toFile: outside, atomically: false, encoding: .utf8)
        XCTAssertNotEqual(
            scan().workflowFile, first, "the file the link leads to changed and the fingerprint stayed")

        try fileManager.removeItem(atPath: outside)
        XCTAssertNil(scan().workflowFile, "the link leads nowhere and the fingerprint names a file")
    }

    /// The fingerprint of the project's folder of types moves with every
    /// file in it, a type's own icon too: an edit there is a change of the
    /// index, as an edit of `workflow.md` is (task 424, step 7a). A file
    /// outside the folder leaves it as it was.
    func testTheTypesFingerprintMovesWithItsFiles() throws {
        write("notes.md", "")
        XCTAssertNil(scan().typesFiles)
        write("types/post.md", "# Post\n\n## Out {id: out, gate}\n")
        let first = try XCTUnwrap(scan().typesFiles)
        XCTAssertEqual(Set(first.keys), ["post.md"])

        write("types/post.md", "# Post\n\n## Out {id: out, gate}\nPublish it.\n")
        let edited = try XCTUnwrap(scan().typesFiles)
        XCTAssertNotEqual(edited, first, "the type's file changed and the fingerprint stayed")

        write("types/digest.md", "<!-- saqlume-workflow: extends post -->\n# Digest\n")
        let added = try XCTUnwrap(scan().typesFiles)
        XCTAssertEqual(Set(added.keys), ["post.md", "digest.md"])

        write("types/x.png", "one")
        let icon = try XCTUnwrap(scan().typesFiles)
        XCTAssertNotEqual(icon, added, "an icon was laid and the fingerprint stayed")
        write("types/x.png", "one two")
        let redrawn = try XCTUnwrap(scan().typesFiles)
        XCTAssertNotEqual(redrawn, icon, "the icon changed and the fingerprint stayed")

        write("notes.md", "words")
        write("post.md", "# Post")
        XCTAssertEqual(scan().typesFiles, redrawn, "a file outside types/ moved the fingerprint")
        XCTAssertEqual(scan().items, [], "the folder of types is no item")
    }

    func testADuplicateKeepsItsStage() {
        write("4-a/task.md", "---\ntitle: A\nstage: build\nentered: build\nworkflow: 1\n---\n")
        write(
            "4-b/task.md",
            "---\ntitle: B\nstage: design\nat_gate: design\naccepted: design\n---\n")

        let twins = scan().items.filter { $0.number == 4 }
        XCTAssertEqual(twins.count, 2)
        XCTAssertTrue(twins.allSatisfy(\.duplicate))
        let a = twins.first { $0.folder == "4-a" }
        let b = twins.first { $0.folder == "4-b" }
        XCTAssertEqual(a?.stage, "build")
        XCTAssertEqual(a?.entered, ["build"])
        XCTAssertEqual(a?.marked, true)
        XCTAssertEqual(b?.stage, "design")
        XCTAssertEqual(b?.atGate, "design")
        XCTAssertEqual(b?.accepted, "design")
        XCTAssertEqual(b?.marked, false)
    }

    func testAReleaseFolderScansAsARelease() {
        write("7-release/release.md", "---\nnext: true\nat_gate: design\nworkflow: 1\nwait: 2\n---\n")
        write("7-release/8-inside/task.md", "---\ntitle: Inside\n---\n")
        task("9-loose", title: "Loose")
        let index = scan()
        let release = index.item(7)
        XCTAssertEqual(release?.isRelease, true)
        XCTAssertEqual(release?.isEpic, false)
        XCTAssertEqual(release?.next, true)
        XCTAssertNil(release?.status)
        XCTAssertNil(release?.epic)
        XCTAssertEqual(release?.atGate, "design")
        XCTAssertEqual(release?.waitSince, 2)
        XCTAssertEqual(release?.title, "release")
        // A folder inside a release is litter beside it, never a task.
        XCTAssertNil(index.item(8))
        XCTAssertEqual(index.highestNumber, 9)
        XCTAssertEqual(index.item(9)?.isRelease, false)
        XCTAssertEqual(index.item(9)?.next, false)
    }

    func testATaskCarriesItsReleaseAndFoundIn() {
        write("4-task/task.md", "---\ntitle: T\nrelease: 7\nfound_in: 3\n---\n")
        write("5-task/task.md", "---\ntitle: U\nrelease: x\n---\n")
        let index = scan()
        XCTAssertEqual(index.item(4)?.release, 7)
        XCTAssertEqual(index.item(4)?.foundIn, 3)
        XCTAssertNil(index.item(5)?.release)
        XCTAssertNil(index.item(5)?.foundIn)
    }

    func testTheScanCarriesATasksTypeAndDeferredStatus() {
        write("4-task/task.md", "---\ntitle: T\nstatus: deferred\ntype: bug\n---\n")
        write("5-task/task.md", "---\ntitle: U\ntype: Idea!\n---\n")
        write("6-twin/task.md", "---\ntitle: A\ntype: debt\n---\n")
        write("6-other/task.md", "---\ntitle: B\n---\n")
        let index = scan()
        XCTAssertEqual(index.item(4)?.type, .bug)
        XCTAssertEqual(index.item(4)?.status, .deferred)
        XCTAssertNil(index.item(5)?.type)
        let twin = index.items.first { $0.folder == "6-twin" }
        XCTAssertEqual(twin?.duplicate, true)
        XCTAssertEqual(twin?.type, .debt)
    }

    func testTheItemWireCarriesTheTypeAndLeavesItOutWhenNone() throws {
        write("4-task/task.md", "---\ntitle: T\ntype: feature\n---\n")
        write("5-task/task.md", "---\ntitle: U\n---\n")
        let index = scan()
        func wire(_ number: Int) throws -> [String: Any]? {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(index.item(number))) as? [String: Any]
        }
        XCTAssertEqual(try wire(4)?["type"] as? String, "feature")
        XCTAssertNil(try wire(5)?["type"])
    }

    func testAnEpicAndAReleaseHaveNoType() {
        write("3-epic/epic.md", "---\ntitle: Big\ntype: feature\n---\n")
        write("7-release/release.md", "---\ntype: bug\n---\n")
        let index = scan()
        XCTAssertNil(index.item(3)?.type)
        XCTAssertNil(index.item(7)?.type)
    }

    // MARK: Deferred search (task 76)

    private func task(_ number: Int, _ title: String, _ status: TrackerStatus) -> TrackerItem {
        TrackerItem(
            number: number, folder: "\(number)-t", isEpic: false, epic: nil, title: title, status: status,
            order: number, created: nil, closed: nil, entries: 0, images: 0, headerBroken: false,
            duplicate: false, session: nil, mode: .interactive)
    }

    private func index(_ items: [TrackerItem]) -> TrackerIndex {
        TrackerIndex(
            project: "/p", exists: true, items: items, aliases: [:], highestNumber: items.count,
            lastNumber: items.count, notes: nil)
    }

    /// The archive's rule: nothing lists all, 12 or #12 the number, else
    /// words of the title in any case; the larger number first.
    func testDeferredSearchFindsByNumberAndWords() {
        let tracker = index([
            task(1, "Refund flow", .deferred), task(2, "Logout", .open), task(3, "Big refund", .deferred),
            task(4, "Receipts", .deferred),
        ])

        XCTAssertEqual(tracker.deferredTasks(matching: "", limit: 50).map(\.number), [4, 3, 1])
        XCTAssertEqual(tracker.deferredTasks(matching: "  ", limit: 50).map(\.number), [4, 3, 1])
        XCTAssertEqual(tracker.deferredTasks(matching: "#3", limit: 50).map(\.number), [3])
        XCTAssertEqual(tracker.deferredTasks(matching: "3", limit: 50).map(\.number), [3])
        XCTAssertEqual(tracker.deferredTasks(matching: "2", limit: 50).map(\.number), [])
        XCTAssertEqual(tracker.deferredTasks(matching: "REFUND", limit: 50).map(\.number), [3, 1])
        XCTAssertEqual(tracker.deferredTasks(matching: "logout", limit: 50).map(\.number), [])
    }

    func testDeferredSearchStopsAtTheLimit() {
        let tracker = index((1...51).map { task($0, "t\($0)", .deferred) })

        let found = tracker.deferredTasks(matching: "", limit: 50)

        XCTAssertEqual(found.count, 50)
        XCTAssertEqual(found.first?.number, 51)
    }

    /// Task 425: a task carries its `field.*` lines as written, the first
    /// of a key twice; so does an epic (task 492), a release carries none,
    /// and the wire leaves an empty one out.
    func testATaskCarriesItsFieldLines() throws {
        write(
            "1-post/task.md",
            "---\ntitle: Post\nfield.day: 2026-12-23\nfield.channels: ru, en\nfield.day: 2026-12-24\n"
                + "field.: x\nfieldday: y\n---\n")
        write("2-epic/epic.md", "---\ntitle: Epic\nfield.day: 2026-12-23\n---\n")
        write("3-release/release.md", "---\ntitle: 0.6\nfield.day: 2026-12-23\n---\n")
        let index = scan()
        XCTAssertEqual(index.item(1)?.fields, ["day": "2026-12-23", "channels": "ru, en"])
        XCTAssertEqual(index.item(2)?.fields, ["day": "2026-12-23"])
        XCTAssertEqual(index.item(3)?.fields, [:])
        let data = try JSONEncoder().encode(try XCTUnwrap(index.item(1)))
        XCTAssertEqual(try JSONDecoder().decode(TrackerItem.self, from: data), index.item(1))
    }
}

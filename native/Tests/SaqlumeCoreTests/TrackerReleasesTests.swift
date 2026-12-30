import Foundation
import XCTest

@testable import SaqlumeCore

/// A clock the test moves by hand.
private final class ReleasesTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) { current = date }

    var now: Date { lock.withLock { current } }
}

/// Releases on the desk, on the disk: done tasks gather into the next
/// release, the owner moves a task between releases, releases switched off
/// freeze. Each case names the property of
/// `tool/tracker_model/TrackerReleases.tla` it pins, or the design's rule
/// (`docs/records/2026-11-30-tracker-stages-design.md`, «Выпуск»).
final class TrackerReleasesTests: XCTestCase {
    private var project = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let start = ISO8601DateFormatter().date(from: "2026-11-19T10:40:00Z")!
    private var clock = ReleasesTestClock(Date())

    /// The standard workflow: releases accumulate.
    private let on = TrackerWorkflowChoice.standard(.en)

    /// The standard workflow with releases switched off.
    private let off: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "{releases: accumulate}", with: "{releases: none}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text), parsed.releases == .none else {
            fatalError("the workflow without releases does not parse")
        }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/rl-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        clock = ReleasesTestClock(start)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    // MARK: Helpers

    /// A desk over a tracker just created: a copy (`TrackerCreatedCopy`),
    /// or the case's own when its clock has moved.
    private func createdDesk() async throws -> TrackerDesk {
        let clock = self.clock
        let make = { TrackerDesk(project: self.project, clock: { clock.now }, zone: self.zone, isLive: { _ in true }) }
        guard clock.now == start else {
            let desk = make()
            _ = try await desk.apply(.create)
            return desk
        }
        return try await TrackerCreatedCopy.desk(in: project, now: start, zone: zone, make: make)
    }

    override class func tearDown() {
        TrackerCreatedCopy.removeAll()
        super.tearDown()
    }

    private func read(_ relative: String) -> String {
        (try? String(contentsOfFile: place(relative, in: tracker), encoding: .utf8)) ?? "<missing>"
    }

    private func doc(_ relative: String) -> TrackerDocument { TrackerFormat.parse(read(relative)) }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    /// Changes the header of a file by hand, as an edit outside saqlume.
    private func edit(_ relative: String, _ change: (inout TrackerDocument) -> Void) {
        let text = read(relative)
        var changed = TrackerFormat.parse(text)
        change(&changed)
        write(relative, TrackerFormat.replacingHeader(in: text, with: changed))
    }

    /// A release closed by hand: what the closing writes into its header.
    private func closeByHand(_ relative: String) {
        edit(relative) { $0.set("closed", "2026-11-19 16:00") }
    }

    /// A release the owner accepted on its gate, by hand.
    private func acceptByHand(_ relative: String) {
        edit(relative) {
            $0.set("stage", "acceptance")
            $0.set("accepted", "acceptance")
        }
    }

    private func notes(_ doc: TrackerDocument) -> [String] {
        doc.entries.filter { $0.author == "note" }.map {
            $0.text.trimmingCharacters(in: .newlines)
        }
    }

    /// A file of an archived item, as the commit its row names holds it.
    private func archived(_ index: TrackerIndex, _ number: Int, _ file: String = "task.md") -> TrackerDocument {
        guard let row = index.archive?.row(number),
            let data = TrackerHistory.show(tracker, revision: row.commit, path: row.folder + "/" + file)
        else { return TrackerFormat.parse("<missing>") }
        return TrackerFormat.parse(String(decoding: data, as: UTF8.self))
    }

    /// The index as it is on disk now.
    private func rows() -> [TrackerArchiveRow] {
        guard let data = fm.contents(atPath: tracker + "/archive.jsonl") else { return [] }
        return TrackerArchive.parse(data)?.rows ?? []
    }

    private func refusal(_ body: () async throws -> TrackerIndex) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    /// Git run by the test itself on the tracker's repository.
    private func git(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every file of the tracker and its history's head: what a refusal
    /// must leave as it was.
    private func snapshot() -> [String: String] {
        var files: [String: String] = [:]
        let enumerator = fm.enumerator(atPath: tracker)
        while let path = enumerator?.nextObject() as? String {
            if path.hasPrefix(".git") { continue }
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: tracker + "/" + path, isDirectory: &isDirectory), !isDirectory.boolValue {
                files[path] = read(path)
            }
        }
        files["HEAD"] = git(["rev-parse", "HEAD"])
        return files
    }

    private func addTask(_ desk: TrackerDesk, _ title: String, epic: Int? = nil) async throws {
        _ = try await desk.apply(.addTask(epic: epic, title: title, body: nil, after: nil))
    }

    private func done(_ number: Int, _ workflow: TrackerWorkflowChoice? = nil) -> TrackerChange {
        .setStatus(number: number, status: .done, workflow: workflow ?? on)
    }

    private func releases(_ index: TrackerIndex) -> [Int] {
        index.items.filter(\.isRelease).map(\.number).sorted()
    }

    /// The release's lead (`take_release` comes with the tools).
    private let lead = TrackerAgent(holder: "claude L", author: "session lead")

    /// The standard workflow with the release's "version" made a gate.
    private let gated: TrackerWorkflowChoice = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "## Version {id: version}", with: "## Version {id: version, gate}")
        guard case let .success(parsed) = TrackerWorkflow.parse(text),
            parsed.cycles[.release]?.stage("version")?.gate == true
        else { fatalError("the workflow with a version gate does not parse") }
        return TrackerWorkflowChoice(workflow: parsed, origin: .project, files: [], standardIsNewer: false)
    }()

    /// The release at [relative] led by `lead`, by hand.
    private func takeLead(_ relative: String) {
        edit(relative) { $0.set("session", self.lead.holder) }
    }

    private func stage(
        _ number: Int, _ key: String, skip: String? = nil, _ workflow: TrackerWorkflowChoice? = nil
    ) -> TrackerChange {
        .agentStage(number: number, by: lead, stage: key, skip: skip, workflow: workflow ?? on)
    }

    /// The lead hands release [number] over naming [composition], or the
    /// composition the disk has now when left out (task 419).
    private func review(
        _ number: Int, _ workflow: TrackerWorkflowChoice? = nil, composition: [Int]? = nil
    ) -> TrackerChange {
        .agentStatus(
            number: number, by: lead, status: .review, slug: nil, expecting: nil, workflow: workflow ?? on,
            composition: composition ?? releaseComposition(number))
    }

    /// The tasks of release [number] on the disk: live ones whose header
    /// names it, and rows of the archive.
    private func releaseComposition(_ number: Int) -> [Int] {
        let live = TrackerScan.scan(project: project).items
            .filter { !$0.isEpic && !$0.isRelease && $0.releases.contains(number) }.map(\.number)
        let archived = rows().filter { $0.kind == .task && $0.releases.contains(number) }.map(\.number)
        return Set(live + archived).sorted()
    }

    /// The owner's "Accept stage" of the release at [relative], in the wait
    /// its header has now.
    private func accept(
        _ number: Int, _ relative: String, _ key: String = "acceptance", composition: [Int]?,
        _ workflow: TrackerWorkflowChoice? = nil
    ) -> TrackerChange {
        .acceptStage(
            number: number, stage: key, since: doc(relative).wait, composition: composition,
            workflow: workflow ?? on)
    }

    private func close(_ number: Int, _ workflow: TrackerWorkflowChoice? = nil) -> TrackerChange {
        .closeRelease(number: number, by: lead, workflow: workflow ?? on)
    }

    /// The lead walks release [number] from before its first stage to the
    /// acceptance gate, trial skipped.
    private func walk(_ desk: TrackerDesk, _ number: Int, _ workflow: TrackerWorkflowChoice? = nil) async throws {
        for key in ["changes", "version", "verify", "build"] {
            _ = try await desk.apply(stage(number, key, workflow))
        }
        _ = try await desk.apply(stage(number, "acceptance", skip: "nothing to run", workflow))
    }

    /// Tasks 1 "a" and 2 "b" done into release 3, the next one, which
    /// `lead` leads.
    private func releaseDesk() async throws -> TrackerDesk {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(done(2))
        takeLead("3-release/release.md")
        await desk.rescan()
        return desk
    }

    private func composition(_ doc: TrackerDocument) -> [TrackerComposition.Line]? {
        TrackerComposition.parse(doc.body)
    }

    private func exists(_ relative: String) -> Bool {
        fm.fileExists(atPath: place(relative, in: tracker))
    }

    // MARK: Accumulation

    // DoneGoesToARelease: a task with the sign, done without a release,
    // gets the next one; there is none, so the desk makes it, in the
    // snapshot's commit, before the archive takes the task away.
    func testDoneFillsTheNextRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")

        let index = try await desk.apply(done(1))

        XCTAssertEqual(releases(index), [2])
        let release = try XCTUnwrap(index.item(2))
        XCTAssertTrue(release.next)
        XCTAssertNil(release.status)
        let made = doc("2-release/release.md")
        XCTAssertEqual(made.value("next"), "true")
        XCTAssertNil(made.value("title"))
        XCTAssertNil(made.value("order"))
        XCTAssertTrue(made.workflowMark)
        XCTAssertEqual(notes(made), ["next by saqlume"])
        let row = try XCTUnwrap(index.archive?.row(1))
        XCTAssertEqual(row.release, 2)
        let task = archived(index, 1)
        XCTAssertEqual(task.release, 2)
        XCTAssertEqual(notes(task).last, "release 2 by saqlume")
        // One commit holds the task done, in the release, and the release:
        // the archive's snapshot of the task.
        XCTAssertEqual(git(["log", "--format=%H", "--", "2-release/release.md"]), row.commit)
        XCTAssertEqual(
            git(["log", "-2", "--format=%s"]).split(separator: "\n"),
            ["Archive task 1", "Close task 1: Задача"])
        XCTAssertEqual(index.lastNumber, 2)
    }

    // A close held out of the archive (a save going on) whose last commit
    // git refuses keeps the release it made: the snapshot holds it, and
    // the task points at it (codex review 2026-12-06, round 6, finding 3).
    func testAReleaseAHeldCloseMadeStaysWhenItsCommitFails() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let made = await desk.index()
        let folder = try XCTUnwrap(made.item(1)?.folder)
        write(folder + "/task.md.sb-0123abcd-AbC123", "half\n")
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(beforeSticking: { _, _ in
                FileManager.default.createFile(atPath: lock, contents: nil)
            }))

        _ = await refusal { try await desk.apply(self.done(1)) }
        await desk.setHooks(.init())
        try FileManager.default.removeItem(atPath: lock)
        await desk.rescan()

        XCTAssertEqual(doc("2-release/release.md").value("next"), "true")
        XCTAssertEqual(doc(folder + "/task.md").value("release"), "2")
        XCTAssertEqual(git(["ls-files", "2-release"]), "2-release/release.md")
        XCTAssertNotEqual(git(["log", "-1", "--format=%s"]), TrackerDesk.skippedNumbers)
    }

    // So does one whose history git cannot read as the commit fails: it
    // cannot say the release is not there (round 7, finding 1).
    func testAReleaseAHeldCloseMadeStaysWhenItsHistoryCannotBeRead() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let made = await desk.index()
        let folder = try XCTUnwrap(made.item(1)?.folder)
        write(folder + "/task.md.sb-0123abcd-AbC123", "half\n")
        let objects = tracker.parentPath + "/.git/objects"
        await desk.setHooks(.init(beforeSticking: { _, _ in chmod(objects, 0o000) }))

        _ = await refusal { try await desk.apply(self.done(1)) }
        chmod(objects, 0o755)
        await desk.setHooks(.init())
        await desk.rescan()

        XCTAssertEqual(doc("2-release/release.md").value("next"), "true")
        XCTAssertEqual(git(["ls-files", "2-release"]), "2-release/release.md")
    }

    // DoneGoesToARelease: a task without the sign of the workflow's
    // generation is not gathered by the field missing alone (review,
    // finding 23).
    func testAnOldTaskGoesToNoRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        edit("1-zadacha/task.md") { doc in doc.header.removeAll { $0.key == "workflow" } }
        await desk.rescan()

        let index = try await desk.apply(done(1))

        XCTAssertEqual(releases(index), [])
        XCTAssertNil(index.archive?.row(1)?.release)
        XCTAssertNil(archived(index, 1).value("release"))
        XCTAssertEqual(index.lastNumber, 1)
    }

    /// A task's kind is a must, a release has none (task 82).
    func testAReleaseStaysWithoutAKind() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(.newRelease(title: "0.6"))

        let release = try XCTUnwrap(index.items.first { $0.isRelease })
        XCTAssertNil(release.type)
        XCTAssertNil(doc(release.folder + "/release.md").value("type"))
    }

    // DoneGoesToARelease: a task an open release has already keeps it.
    func testAMovedTaskStaysInItsRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(.newRelease(title: "Срочная 0.5.1"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        XCTAssertEqual(doc("1-zadacha/task.md").release, 2)
        XCTAssertEqual(notes(doc("1-zadacha/task.md")).last, "release 2 by owner")

        let index = try await desk.apply(done(1))

        XCTAssertEqual(releases(index), [2])
        XCTAssertEqual(index.archive?.row(1)?.release, 2)
        XCTAssertFalse(notes(archived(index, 1)).contains { $0.hasSuffix("by saqlume") })
        XCTAssertEqual(index.lastNumber, 2)
    }

    // Two next releases after an edit by hand: the smaller number stays
    // next, the other loses it with a note.
    func testTwoNextReleasesKeepTheSmaller() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(.newRelease(title: "a"))
        _ = try await desk.apply(.newRelease(title: "b"))
        edit("2-a/release.md") { $0.set("next", "true") }
        edit("3-b/release.md") { $0.set("next", "true") }
        await desk.rescan()

        let index = try await desk.apply(done(1))

        XCTAssertEqual(index.archive?.row(1)?.release, 2)
        XCTAssertEqual(doc("2-a/release.md").value("next"), "true")
        XCTAssertNil(doc("3-b/release.md").value("next"))
        XCTAssertEqual(notes(doc("3-b/release.md")).last, "next taken off: #2 is next")
        XCTAssertEqual(releases(index), [2, 3])
    }

    // The epic's tasks on review close with it, and the one operation of
    // the desk finds or makes one next release for all of them.
    func testAnEpicClosedWithTasksFillsOneNextRelease() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        for title in ["a", "b", "c", "d", "e"] { try await addTask(desk, title, epic: 1) }
        for number in 2...6 {
            _ = try await desk.apply(.setStatus(number: number, status: .review, workflow: on))
        }

        let index = try await desk.apply(
            .setStatus(number: 1, status: .done, seen: [2, 3, 4, 5, 6], workflow: on))

        XCTAssertEqual(releases(index), [7])
        XCTAssertEqual(notes(doc("7-release/release.md")), ["next by saqlume"])
        for number in 2...6 {
            XCTAssertEqual(index.archive?.row(number)?.release, 7, "task \(number)")
            XCTAssertEqual(archived(index, number).release, 7, "task \(number)")
        }
        // The epic is in no release: its tasks are.
        XCTAssertNil(index.archive?.row(1)?.release)
        XCTAssertNil(archived(index, 1, "epic.md").value("release"))
    }

    // DroppedLeavesAnOpenRelease, MoveWithdrawsAcceptance: a dropped task
    // leaves its open release, whose acceptance goes; a closed release
    // keeps it.
    func testDroppedLeavesAnOpenRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        _ = try await desk.apply(.newRelease(title: "open"))
        _ = try await desk.apply(.newRelease(title: "old"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(4)))
        acceptByHand("3-open/release.md")
        closeByHand("4-old/release.md")
        await desk.rescan()

        var index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: on))

        XCTAssertNil(index.archive?.row(1)?.release)
        XCTAssertNil(archived(index, 1).value("release"))
        let open = doc("3-open/release.md")
        XCTAssertNil(open.value("accepted"))
        XCTAssertEqual(notes(open).last, "acceptance withdrawn: #1 dropped")

        index = try await desk.apply(.setStatus(number: 2, status: .dropped, workflow: on))

        XCTAssertEqual(index.archive?.row(2)?.release, 4)
        XCTAssertEqual(archived(index, 2).release, 4)
    }

    // DroppedLeavesAnOpenRelease with releases off: switching off freezes
    // what goes into a release, not a task leaving one (ruling 7).
    func testDroppedLeavesAnOpenReleaseWhileOff() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "open"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        acceptByHand("2-open/release.md")
        await desk.rescan()

        let index = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: off))

        XCTAssertNil(index.archive?.row(1)?.release)
        XCTAssertNil(archived(index, 1).value("release"))
        XCTAssertNil(doc("2-open/release.md").value("accepted"))
        XCTAssertEqual(notes(doc("2-open/release.md")).last, "acceptance withdrawn: #1 dropped")
    }

    // ReopenLeavesAnOpenRelease: back from the archive, a task leaves an
    // open release (its acceptance goes) and keeps a closed one's number;
    // its next done puts it into the next release too, under its own
    // number (the owner's word of 2026-11-30), and it stays in the closed
    // one (task 420).
    func testReopenLeavesAnOpenRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        var index = try await desk.apply(done(1))
        XCTAssertEqual(index.archive?.row(1)?.release, 2)
        acceptByHand("2-release/release.md")
        await desk.rescan()

        index = try await desk.apply(.reopen(number: 1))

        XCTAssertNil(doc("1-zadacha/task.md").value("release"))
        XCTAssertNil(doc("2-release/release.md").value("accepted"))
        XCTAssertEqual(notes(doc("2-release/release.md")).last, "acceptance withdrawn: #1 reopened")

        index = try await desk.apply(done(1))

        XCTAssertEqual(index.archive?.row(1)?.release, 2)
        XCTAssertEqual(notes(archived(index, 1)).last, "release 2 by saqlume")

        // Release 2 goes out; the task comes back again and keeps its number.
        closeByHand("2-release/release.md")
        await desk.rescan()
        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(doc("1-zadacha/task.md").release, 2)

        index = try await desk.apply(done(1))

        // Closed, release 2 went into the archive on the next pass.
        XCTAssertEqual(releases(index), [3])
        XCTAssertEqual(index.archive?.row(2)?.kind, .release)
        XCTAssertEqual(index.archive?.row(1)?.releases, [2, 3])
        XCTAssertTrue(index.item(3)?.next == true)
    }

    private func withdrawals(_ relative: String) -> [String] {
        notes(doc(relative)).filter { $0.hasPrefix("acceptance withdrawn") }
    }

    // ReopenLeavesAnOpenRelease, MoveWithdrawsAcceptance: a move in the
    // archive edits the row of the index, not the snapshot; back from the
    // archive, the task leaves the release the row names. Its acceptance
    // goes, the release the snapshot names is left alone.
    func testReopenLeavesTheReleaseTheArchiveMovedItTo() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))
        acceptByHand("3-b/release.md")
        await desk.rescan()

        let index = try await desk.apply(.reopen(number: 1))

        XCTAssertNil(index.item(1)?.release)
        XCTAssertNil(doc("1-zadacha/task.md").value("release"))
        XCTAssertNil(doc("3-b/release.md").value("accepted"))
        XCTAssertEqual(withdrawals("3-b/release.md"), ["acceptance withdrawn: #1 reopened"])
        XCTAssertEqual(withdrawals("2-release/release.md"), [])
    }

    // Moved out of a release that closed since: back from the archive, the
    // task is in no closed release the row does not name.
    func testReopenTakesNoClosedReleaseTheTaskWasMovedFrom() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))
        closeByHand("2-release/release.md")
        await desk.rescan()

        let index = try await desk.apply(.reopen(number: 1))

        XCTAssertNil(index.item(1)?.release)
        XCTAssertNil(doc("1-zadacha/task.md").value("release"))
        XCTAssertEqual(withdrawals("3-b/release.md"), [])
    }

    // Moved into a release that closed since: back from the archive, the
    // task keeps the closed release's number the row names.
    func testReopenKeepsTheClosedReleaseTheArchiveMovedItTo() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))
        closeByHand("3-b/release.md")
        acceptByHand("2-release/release.md")
        await desk.rescan()

        let index = try await desk.apply(.reopen(number: 1))

        XCTAssertEqual(index.item(1)?.release, 3)
        XCTAssertEqual(doc("1-zadacha/task.md").release, 3)
        XCTAssertEqual(doc("2-release/release.md").value("accepted"), "acceptance")
        XCTAssertEqual(withdrawals("2-release/release.md"), [])
    }

    // Closed while releases were off, so its snapshot has no release, then
    // moved into one: back from the archive, it leaves that release.
    func testReopenLeavesAReleaseJoinedInTheArchive() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(done(1, off))
        _ = try await desk.apply(.newRelease(title: "b"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        acceptByHand("2-b/release.md")
        await desk.rescan()

        let index = try await desk.apply(.reopen(number: 1))

        XCTAssertNil(index.item(1)?.release)
        XCTAssertNil(doc("2-b/release.md").value("accepted"))
        XCTAssertEqual(withdrawals("2-b/release.md"), ["acceptance withdrawn: #1 reopened"])
    }

    // MARK: Moves

    // AtMostOneNext: "New release…" is never the next one.
    func testNewReleaseIsNeverNext() async throws {
        let desk = try await createdDesk()
        let title = "Срочная починка 0.5.1"

        var index = try await desk.apply(.newRelease(title: title))

        let folder = "1-" + TrackerSlug.make(title)
        XCTAssertEqual(index.item(1)?.folder, folder)
        XCTAssertTrue(index.item(1)?.isRelease == true)
        XCTAssertFalse(index.item(1)?.next == true)
        let made = doc(folder + "/release.md")
        XCTAssertEqual(made.title, title)
        XCTAssertNil(made.value("next"))
        XCTAssertTrue(made.workflowMark)

        try await addTask(desk, "Задача")
        index = try await desk.apply(done(2))

        XCTAssertEqual(releases(index), [1, 3])
        XCTAssertEqual(index.archive?.row(2)?.release, 3)
    }

    // "Release: next" finds or makes the next one, as done does.
    func testMoveToNextCreatesIt() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")

        let index = try await desk.apply(.moveToRelease(number: 1, release: .next))

        XCTAssertEqual(releases(index), [2])
        XCTAssertTrue(index.item(2)?.next == true)
        XCTAssertEqual(notes(doc("2-release/release.md")), ["next by saqlume"])
        let task = doc("1-zadacha/task.md")
        XCTAssertEqual(task.release, 2)
        XCTAssertEqual(notes(task).last, "release 2 by owner")
        XCTAssertEqual(index.item(1)?.release, 2)

        // Already in the next one: nothing to write.
        let before = snapshot()
        _ = try await desk.apply(.moveToRelease(number: 1, release: .next))
        XCTAssertEqual(snapshot(), before)
    }

    // A task in the archive moves by its row of the index, in the commit
    // of the move; a closed release takes nothing and lets nothing go.
    func testMoveAnArchivedTaskEditsItsRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))

        var index = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))

        XCTAssertEqual(index.archive?.row(1)?.release, 3)
        XCTAssertEqual(rows().first { $0.number == 1 }?.release, 3)
        XCTAssertEqual(git(["show", "HEAD:tracker/archive.jsonl"]) + "\n", read("archive.jsonl"))
        XCTAssertEqual(git(["status", "--porcelain"]), "")

        _ = try await desk.apply(.newRelease(title: "c"))
        closeByHand("4-c/release.md")
        await desk.rescan()
        var before = snapshot()

        var refused = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .number(4))) }

        XCTAssertEqual(refused?.routeFailureCode, "tracker_closed")
        XCTAssertEqual(snapshot(), before)

        // Shipped in a closed release, a done task stays there.
        closeByHand("3-b/release.md")
        await desk.rescan()
        before = snapshot()

        refused = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .none)) }

        XCTAssertEqual(refused?.routeFailureCode, "tracker_closed")
        XCTAssertEqual(snapshot(), before)
        index = await desk.index()
        XCTAssertEqual(index.archive?.row(1)?.release, 3)
    }

    // Out of the release's tab: the key goes, the feed says so.
    func testTakeOutOfARelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        _ = try await desk.apply(.newRelease(title: "a"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))

        let index = try await desk.apply(.moveToRelease(number: 1, release: .none))

        let task = doc("1-zadacha/task.md")
        XCTAssertNil(task.value("release"))
        XCTAssertEqual(notes(task).last, "out of release 2 by owner")
        XCTAssertNil(index.item(1)?.release)
    }

    // MoveWithdrawsAcceptance: a move out of an accepted open release, and
    // into one, takes its acceptance away (`withdrawAcceptance`).
    func testAMoveWithdrawsTheAcceptance() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "one"))
        _ = try await desk.apply(.newRelease(title: "two"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        acceptByHand("2-one/release.md")
        acceptByHand("3-two/release.md")
        await desk.rescan()

        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(3)))

        for folder in ["2-one", "3-two"] {
            let release = doc(folder + "/release.md")
            XCTAssertNil(release.value("accepted"), folder)
            XCTAssertEqual(release.stage, "acceptance", folder)
            XCTAssertEqual(notes(release).last, "acceptance withdrawn: #1 moved", folder)
        }
    }

    // Ruling 5 of the controller: only a task goes into a release; an epic
    // or a release named as one is no such item.
    func testOnlyATaskGoesIntoARelease() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Эпик", after: nil))
        _ = try await desk.apply(.newRelease(title: "a"))
        try await addTask(desk, "Задача")
        let before = snapshot()

        for change: TrackerChange in [
            .moveToRelease(number: 1, release: .number(2)),
            .moveToRelease(number: 2, release: .next),
            .moveToRelease(number: 3, release: .number(1)),
            .setFoundIn(number: 2, release: nil),
            .setStatus(number: 2, status: .done, workflow: on),
            // A session only hands a release over at a gate (review); it
            // is closed by `closeRelease`, never by a status.
            .agentStatus(number: 2, by: lead, status: .working, slug: nil, expecting: nil, workflow: on),
            .agentStatus(number: 2, by: lead, status: .open, slug: nil, expecting: nil, workflow: on),
            .agentStatus(number: 2, by: lead, status: .done, slug: nil, expecting: nil, workflow: on),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused?.routeFailureCode, "tracker_no_such_item", "\(change)")
        }
        XCTAssertEqual(snapshot(), before)
    }

    // MARK: Without releases

    // OffFreezes: switched off, done gives no release, the release's own
    // edits are refused, its rows stay; switched on again, they live.
    func testReleasesOffFreezeOpenReleases() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.newRelease(title: "a"))
        try await addTask(desk, "b")
        try await addTask(desk, "c")

        var index = try await desk.apply(done(2, off))

        XCTAssertNil(index.archive?.row(2)?.release)
        XCTAssertNil(archived(index, 2).value("release"))
        XCTAssertEqual(releases(index), [1])
        let before = snapshot()
        var refused = await refusal {
            try await desk.apply(.moveToRelease(number: 3, release: .number(1), workflow: self.off))
        }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off")
        refused = await refusal { try await desk.apply(.newRelease(title: "d", workflow: self.off)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off")
        refused = await refusal {
            try await desk.apply(.moveToRelease(number: 3, release: .next, workflow: self.off))
        }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off")
        XCTAssertEqual(snapshot(), before)
        let frozen = await desk.index()
        XCTAssertEqual(releases(frozen), [1])

        index = try await desk.apply(.moveToRelease(number: 3, release: .number(1), workflow: on))

        XCTAssertEqual(index.item(3)?.release, 1)
        // A task closed while off stays out after switching on.
        XCTAssertNil(index.archive?.row(2)?.release)
    }

    // MARK: Maintenance

    // «Найдено в выпуске»: a closed release of the index, or none; an open
    // release, or a number that is no release, is no such item.
    func testFoundInTakesAClosedRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let head = git(["rev-parse", "HEAD"])
        write(
            "archive.jsonl",
            "{\"number\":7,\"kind\":\"release\",\"status\":\"closed\",\"title\":\"0.5.0\",\"epic\":null,"
                + "\"release\":null,\"path\":\"7-release\",\"created\":null,"
                + "\"closed\":\"2026-11-18 12:00\",\"commit\":\"\(head)\"}\n")
        write(".last-number", "7\n")
        await desk.rescan()

        var index = try await desk.apply(.setFoundIn(number: 1, release: 7))

        XCTAssertEqual(doc("1-zadacha/task.md").foundIn, 7)
        XCTAssertEqual(index.item(1)?.foundIn, 7)

        index = try await desk.apply(.setFoundIn(number: 1, release: nil))

        XCTAssertNil(doc("1-zadacha/task.md").value("found_in"))
        XCTAssertNil(index.item(1)?.foundIn)

        _ = try await desk.apply(.newRelease(title: "next one"))
        let before = snapshot()
        for release in [8, 1, 99] {
            let refused = await refusal { try await desk.apply(.setFoundIn(number: 1, release: release)) }
            XCTAssertEqual(refused, .noSuchItem(release))
        }
        // A closed release does not come back from the archive, and takes
        // no task.
        var refused = await refusal { try await desk.apply(.reopen(number: 7)) }
        XCTAssertEqual(refused, .noSuchItem(7))
        refused = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .number(7))) }
        XCTAssertEqual(refused, .releaseClosed(7))
        XCTAssertEqual(snapshot(), before)
    }

    // OffFreezes: switched off, «Found in release» is a release's edit like
    // the others, refused; the window hides it then. Switched on, it works.
    func testFoundInRefusedWhileReleasesOff() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "Задача")
        let head = git(["rev-parse", "HEAD"])
        write(
            "archive.jsonl",
            "{\"number\":7,\"kind\":\"release\",\"status\":\"closed\",\"title\":\"0.5.0\",\"epic\":null,"
                + "\"release\":null,\"path\":\"7-release\",\"created\":null,"
                + "\"closed\":\"2026-11-18 12:00\",\"commit\":\"\(head)\"}\n")
        write(".last-number", "7\n")
        await desk.rescan()
        let before = snapshot()

        for release in [7, nil] as [Int?] {
            let refused = await refusal {
                try await desk.apply(.setFoundIn(number: 1, release: release, workflow: self.off))
            }
            XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off", String(describing: release))
        }

        XCTAssertEqual(snapshot(), before)
        XCTAssertNil(doc("1-zadacha/task.md").value("found_in"))
        let index = try await desk.apply(.setFoundIn(number: 1, release: 7, workflow: on))
        XCTAssertEqual(index.item(1)?.foundIn, 7)
    }

    // A release has no place among the tasks of the top level: a task added
    // after one is placed by the tasks alone, a place after a release is no
    // such item, and a release never takes an `order`.
    func testAReleaseTakesNoPlaceAmongTasks() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "r"))

        try await addTask(desk, "b")

        XCTAssertEqual(doc("1-a/task.md").order, TrackerDesk.orderStep)
        XCTAssertEqual(doc("3-b/task.md").order, 2 * TrackerDesk.orderStep)
        let refused = await refusal {
            try await desk.apply(.addTask(epic: nil, title: "c", body: nil, after: 2))
        }
        XCTAssertEqual(refused, .noSuchItem(2))
        _ = try await desk.apply(.place(number: 3, epic: nil, after: nil))
        XCTAssertNil(doc("2-r/release.md").value("order"))
        let index = await desk.index()
        XCTAssertEqual(index.items.filter { !$0.isRelease }.map(\.number), [3, 1])
    }

    // MARK: The release's cycle

    // StartStopsGathering: the lead's first set_stage that goes through
    // takes `next` off with a note; one refused does not. A task done after
    // it makes a new next release.
    func testTheFirstStageStopsGathering() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(done(1))
        takeLead("2-release/release.md")
        await desk.rescan()
        let before = snapshot()

        let refused = await refusal { try await desk.apply(self.stage(2, "verify")) }

        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_skip")
        XCTAssertEqual(snapshot(), before)
        XCTAssertEqual(doc("2-release/release.md").value("next"), "true")

        var index = try await desk.apply(stage(2, "changes"))

        var release = doc("2-release/release.md")
        XCTAssertNil(release.value("next"))
        XCTAssertFalse(index.item(2)?.next == true)
        XCTAssertEqual(release.stage, "changes")
        XCTAssertEqual(Array(notes(release).suffix(2)), ["stage changes by lead", "next taken off: started"])

        _ = try await desk.apply(stage(2, "version"))
        release = doc("2-release/release.md")
        XCTAssertEqual(notes(release).filter { $0.hasPrefix("next taken off") }, ["next taken off: started"])

        try await addTask(desk, "b")
        index = try await desk.apply(done(3))

        XCTAssertEqual(releases(index), [2, 4])
        XCTAssertEqual(index.archive?.row(3)?.release, 4)
        XCTAssertTrue(index.item(4)?.next == true)
        XCTAssertEqual(index.archive?.row(1)?.release, 2)
    }

    // The design's «Эпик и выпуск у ворот»: set_task {release, review} on a
    // gate sets at_gate, a new wait; off a gate it is tracker_gate.
    func testAReleaseWaitsAtGatesLikeAnEpic() async throws {
        let desk = try await releaseDesk()
        _ = try await desk.apply(stage(3, "changes"))

        var refused = await refusal { try await desk.apply(self.review(3)) }

        XCTAssertEqual(refused, .gate(3, "changes", kind: .release))

        try await walk(desk, 3)
        let index = try await desk.apply(review(3))

        let release = doc("3-release/release.md")
        XCTAssertEqual(release.atGate, "acceptance")
        XCTAssertEqual(release.wait, 1)
        XCTAssertEqual(notes(release).last, "at gate acceptance by lead\ncomposition: #1, #2")
        XCTAssertEqual(index.item(3)?.waitSince, 1)
        refused = await refusal { try await desk.apply(self.review(3)) }
        XCTAssertEqual(refused, .gate(3, "acceptance", kind: .release))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
    }

    // Task 290: the handing over of a release names its composition in
    // its note, and nowhere else: the body takes no `## Composition`, the
    // request stays the owner's to edit.
    func testAReleasesHandingNamesItsComposition() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        let body = doc("3-release/release.md").body

        _ = try await desk.apply(review(3))

        let release = doc("3-release/release.md")
        XCTAssertEqual(notes(release).last, "at gate acceptance by lead\ncomposition: #1, #2")
        XCTAssertEqual(release.body, body)
        XCTAssertNil(TrackerComposition.parse(release.body))
        let handing = try XCTUnwrap(TrackerDesk.releaseHanding(in: release, at: "acceptance"))
        XCTAssertEqual(handing.composition, [1, 2])
        XCTAssertFalse(handing.stale)
    }

    // Task 290: a change of the composition while the release waits at its
    // gate, not accepted, stales the handing over: a note says so, even
    // when a second move puts the same tasks back, and the lead hands it
    // over again with the composition now; a handing that holds is not
    // handed over twice.
    func testAMoveWhileHandedOverStalesTheHanding() async throws {
        let desk = try await releaseDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(done(4))
        _ = try await desk.apply(.moveToRelease(number: 4, release: .none))
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        _ = try await desk.apply(.moveToRelease(number: 4, release: .number(3)))
        _ = try await desk.apply(.moveToRelease(number: 4, release: .none))

        var release = doc("3-release/release.md")
        XCTAssertEqual(Array(notes(release).suffix(2)), ["handing stale: #4 moved", "handing stale: #4 moved"])
        XCTAssertEqual(release.atGate, "acceptance")
        let stale = try XCTUnwrap(TrackerDesk.releaseHanding(in: release, at: "acceptance"))
        XCTAssertEqual(stale.composition, [1, 2])
        XCTAssertTrue(stale.stale)
        // The press refuses it as the words do, though the window shows the
        // tasks there are (task 419, the first review's finding 2).
        let pressed = await refusal { try await desk.apply(self.accept(3, "3-release/release.md", composition: [1, 2])) }
        XCTAssertEqual(pressed, .stageStale(3))
        XCTAssertNil(doc("3-release/release.md").accepted)

        _ = try await desk.apply(.moveToRelease(number: 4, release: .number(3)))
        let index = try await desk.apply(review(3))

        release = doc("3-release/release.md")
        XCTAssertEqual(notes(release).last, "at gate acceptance by lead\ncomposition: #1, #2, #4")
        XCTAssertEqual(release.wait, 2)
        XCTAssertEqual(index.item(3)?.waitSince, 2)
        XCTAssertEqual(TrackerDesk.releaseHanding(in: release, at: "acceptance")?.stale, false)
        let refused = await refusal { try await desk.apply(self.review(3)) }
        XCTAssertEqual(refused, .gate(3, "acceptance", kind: .release))
    }

    // Task 290: a release handed over before handings named their
    // composition is handed over again; one not at its gate takes no note
    // of a move.
    func testAnOldHandingIsHandedOverAgain() async throws {
        let desk = try await releaseDesk()
        _ = try await desk.apply(.moveToRelease(number: 2, release: .none))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(3)))
        XCTAssertFalse(notes(doc("3-release/release.md")).contains { $0.hasPrefix("handing stale") })
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        let text = read("3-release/release.md")
        XCTAssertTrue(text.contains("composition: #1, #2"))
        write("3-release/release.md", text.replacingOccurrences(of: "\ncomposition: #1, #2", with: ""))
        await desk.rescan()
        XCTAssertNil(TrackerDesk.releaseHanding(in: doc("3-release/release.md"), at: "acceptance")?.composition)

        _ = try await desk.apply(review(3))

        XCTAssertEqual(notes(doc("3-release/release.md")).last, "at gate acceptance by lead\ncomposition: #1, #2")
    }

    // Task 290: a done task of an open release lives in the archive; its
    // row deleted («Удалить из архива») changes the composition as a move
    // does: the handing over goes stale, the words held, the release
    // handed over again; and an acceptance standing is withdrawn.
    func testAForgottenRowStalesTheHandingAndWithdrawsTheAcceptance() async throws {
        let desk = try await releaseDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(done(4))
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        _ = try await desk.apply(.forget(number: 2, withTasks: false))

        var release = doc("3-release/release.md")
        XCTAssertEqual(notes(release).last, "handing stale: #2 forgotten")
        XCTAssertEqual(TrackerDesk.releaseHanding(in: release, at: "acceptance")?.stale, true)
        _ = try await desk.apply(say(3, "accept release"))
        let changed = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(changed, .releaseChanged(3, handed: [1, 2, 4], now: [1, 4]))
        _ = try await desk.apply(review(3))
        XCTAssertEqual(notes(doc("3-release/release.md")).last, "at gate acceptance by lead\ncomposition: #1, #4")
        _ = try await desk.apply(say(3, "accept release"))
        _ = try await desk.apply(stage(3, "publish"))
        XCTAssertEqual(doc("3-release/release.md").accepted, "acceptance")

        // Accepted, then a row forgotten: the acceptance goes.
        _ = try await desk.apply(.forget(number: 4, withTasks: false))

        release = doc("3-release/release.md")
        XCTAssertNil(release.accepted)
        XCTAssertEqual(notes(release).last, "acceptance withdrawn: #4 forgotten")
    }

    /// Release 3 of `releaseDesk` with epic 4: its task 5 done into
    /// release 3, its row in the archive, and its task 6 live, moved there.
    private func epicDesk() async throws -> TrackerDesk {
        let desk = try await releaseDesk()
        _ = try await desk.apply(.addEpic(title: "E", after: nil))
        try await addTask(desk, "c", epic: 4)
        try await addTask(desk, "d", epic: 4)
        _ = try await desk.apply(done(5))
        _ = try await desk.apply(.moveToRelease(number: 6, release: .number(3)))
        XCTAssertEqual(releaseComposition(3), [1, 2, 5, 6])
        return desk
    }

    private func stales(_ doc: TrackerDocument) -> [String] {
        notes(doc).filter { $0.hasPrefix("handing stale") || $0.hasPrefix("acceptance withdrawn") }
    }

    // Task 443: an epic deleted with its tasks takes them, live and
    // archived, out of the releases they stood in: the release handed over
    // goes stale, once for both, the deletion named.
    func testAnEpicDeletedWithItsTasksStalesTheirHanding() async throws {
        let desk = try await epicDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        _ = try await desk.apply(.remove(number: 4, withTasks: true))

        let release = doc("3-release/release.md")
        XCTAssertEqual(stales(release), ["handing stale: #5 deleted"])
        XCTAssertEqual(TrackerDesk.releaseHanding(in: release, at: "acceptance")?.stale, true)
        XCTAssertEqual(releaseComposition(3), [1, 2])
    }

    // Task 443: an accepted release loses its acceptance when the epic of
    // one of its tasks is deleted with them.
    func testAnEpicDeletedWithItsTasksWithdrawsTheAcceptance() async throws {
        let desk = try await releaseDesk()
        _ = try await desk.apply(.addEpic(title: "E", after: nil))
        try await addTask(desk, "c", epic: 4)
        _ = try await desk.apply(done(5))
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(say(3, "accept release"))
        _ = try await desk.apply(stage(3, "publish"))
        XCTAssertEqual(doc("3-release/release.md").accepted, "acceptance")

        _ = try await desk.apply(.remove(number: 4, withTasks: true))

        let release = doc("3-release/release.md")
        XCTAssertNil(release.accepted)
        XCTAssertEqual(notes(release).last, "acceptance withdrawn: #5 deleted")
    }

    // Task 443: a live task in two open releases, deleted on its own, is
    // told to both of them.
    func testATaskDeletedIsToldToEachOfItsReleases() async throws {
        let desk = try await epicDesk()
        let index = try await desk.apply(.newRelease(title: "0.6"))
        let other = try XCTUnwrap(releases(index).last)
        let folder = try XCTUnwrap(index.item(other)?.folder)
        _ = try await desk.apply(.moveToRelease(number: 6, release: .number(other), add: true))
        takeLead("\(folder)/release.md")
        await desk.rescan()
        for number in [3, other] {
            try await walk(desk, number)
            _ = try await desk.apply(review(number))
        }

        _ = try await desk.apply(.remove(number: 6, withTasks: false))

        XCTAssertEqual(stales(doc("3-release/release.md")), ["handing stale: #6 deleted"])
        XCTAssertEqual(stales(doc("\(folder)/release.md")), ["handing stale: #6 deleted"])
    }

    // Task 443, the first review's finding 3: the epic's live tasks are
    // read too, not only its rows of the archive.
    func testAnEpicWithOnlyALiveTaskInTheReleaseStalesItsHanding() async throws {
        let desk = try await releaseDesk()
        _ = try await desk.apply(.addEpic(title: "E", after: nil))
        try await addTask(desk, "c", epic: 4)
        _ = try await desk.apply(.moveToRelease(number: 5, release: .number(3)))
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        _ = try await desk.apply(.remove(number: 4, withTasks: true))

        XCTAssertEqual(stales(doc("3-release/release.md")), ["handing stale: #5 deleted"])
    }

    // Task 443, the first review's finding 2: a handing over the deletion
    // staled at a gate of the release's own, as «Version», is not accepted
    // by the press either; handed over again, it is.
    func testAStaleHandingAtAnotherGateIsNotAccepted() async throws {
        let desk = try await epicDesk()
        for key in ["changes", "version"] { _ = try await desk.apply(stage(3, key, gated)) }
        _ = try await desk.apply(review(3, gated))

        _ = try await desk.apply(.remove(number: 6, withTasks: false))

        let refused = await refusal {
            try await desk.apply(self.accept(3, "3-release/release.md", "version", composition: nil, self.gated))
        }
        XCTAssertEqual(refused, .stageStale(3))
        XCTAssertNil(doc("3-release/release.md").accepted)
        _ = try await desk.apply(review(3, gated))
        _ = try await desk.apply(accept(3, "3-release/release.md", "version", composition: nil, gated))
        XCTAssertEqual(doc("3-release/release.md").accepted, "version")
    }

    // Task 443: an epic deleted without its tasks changes no release: they
    // stay where they stood, out of the epic.
    func testAnEpicDeletedWithoutItsTasksTellsNoRelease() async throws {
        let desk = try await epicDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        _ = try await desk.apply(.remove(number: 4, withTasks: false))

        XCTAssertEqual(stales(doc("3-release/release.md")), [])
        XCTAssertEqual(releaseComposition(3), [1, 2, 5, 6])
    }

    /// The owner's comment [text] on item [number].
    private func say(_ number: Int, _ text: String) -> TrackerChange {
        .comment(number: number, text: text, images: [], workflow: on)
    }

    // Task 290: the owner's words in the release's feed accept it at its
    // gate as their Accept does: `accepted`, `## Composition`, the note with
    // their words, and the step onto publishing goes on from there.
    func testTheOwnersWordsAcceptTheRelease() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        let refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")

        _ = try await desk.apply(say(3, "Looked at both, accept release"))
        _ = try await desk.apply(stage(3, "publish"))

        let release = doc("3-release/release.md")
        XCTAssertEqual(release.stage, "publish")
        XCTAssertEqual(release.accepted, "acceptance")
        XCTAssertNil(release.atGate)
        XCTAssertEqual(
            composition(release),
            [.init(number: 1, commit: nil, title: "a"), .init(number: 2, commit: nil, title: "b")])
        XCTAssertTrue(
            notes(release).contains {
                $0.hasPrefix("stage acceptance accepted by lead on the owner's word: ")
                    && $0.contains("accept release")
            }, notes(release).joined(separator: "\n"))
    }

    // Task 290: the words accept only the composition handed over: a move
    // after the handing, or a move and a move back, holds the release with
    // tracker_release_changed, nothing written; handed over again, the
    // words said before count no more, and new ones accept.
    func testTheOwnersWordsAcceptOnlyTheCompositionHandedOver() async throws {
        let desk = try await releaseDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(done(4))
        _ = try await desk.apply(.moveToRelease(number: 4, release: .none))
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(.moveToRelease(number: 4, release: .number(3)))
        _ = try await desk.apply(say(3, "accept release"))
        let before = snapshot()

        var refused = await refusal { try await desk.apply(self.stage(3, "publish")) }

        XCTAssertEqual(refused, .releaseChanged(3, handed: [1, 2], now: [1, 2, 4]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_release_changed")
        XCTAssertTrue(refused?.routeFailureMessage.contains("set_task review") == true)
        XCTAssertEqual(snapshot(), before)

        // Out again: the same tasks as handed over, and the handing still
        // does not hold.
        _ = try await desk.apply(.moveToRelease(number: 4, release: .none))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused, .releaseChanged(3, handed: [1, 2], now: [1, 2]))

        _ = try await desk.apply(review(3))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        _ = try await desk.apply(say(3, "#3 accept release"))
        _ = try await desk.apply(stage(3, "publish"))
        XCTAssertEqual(doc("3-release/release.md").stage, "publish")
    }

    // Task 290: a task not done holds the words as it holds the press; a
    // later entry of the owner's takes their words back, and the lead hears
    // the phrase.
    func testTheOwnersWordsWaitForEveryTaskAndTheirLastEntry() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(3)))
        takeLead("3-release/release.md")
        await desk.rescan()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(say(3, "accept release"))

        var refused = await refusal { try await desk.apply(self.stage(3, "publish")) }

        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        XCTAssertNil(doc("3-release/release.md").accepted)

        // Words naming another task are that task's.
        _ = try await desk.apply(say(3, "#2 is not finished"))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        _ = try await desk.apply(say(3, "not yet, wait"))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_no_accept")
        _ = try await desk.apply(say(3, "accept release?"))
        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_no_accept")
        let message = refused?.routeFailureMessage ?? ""
        XCTAssertTrue(["«#3 accept release»", "«#3 выпуск принимаю»"].contains(where: message.contains), message)
    }

    // Task 290: only the gate before publishing waits on the owner's words:
    // at a gate of its own as «Version», and with releases off, only the
    // press passes it.
    func testOnlyThePublishingGateWaitsOnWords() async throws {
        let desk = try await releaseDesk()
        for key in ["changes", "version"] { _ = try await desk.apply(stage(3, key, gated)) }
        _ = try await desk.apply(review(3, gated))
        _ = try await desk.apply(say(3, "accept version"))

        let refused = await refusal { try await desk.apply(self.stage(3, "verify", self.gated)) }

        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        let index = await desk.index()
        let atVersion = try XCTUnwrap(index.item(3))
        XCTAssertFalse(TrackerDesk.waitsOnWords(atVersion, in: gated))
        var atAcceptance = atVersion
        atAcceptance.stage = "acceptance"
        atAcceptance.atGate = "acceptance"
        XCTAssertTrue(TrackerDesk.waitsOnWords(atAcceptance, in: on))
        XCTAssertFalse(TrackerDesk.waitsOnWords(atAcceptance, in: off))
    }

    // The design's «Приёмка держит состав»: "Accept stage" at the release's
    // acceptance takes the composition the owner saw, writes it under
    // `## Composition` and `accepted`; another list than the desk's is
    // stale, and nothing is written.
    func testAcceptingTheReleaseWritesItsComposition() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        let before = snapshot()

        for seen in [[1], [1, 2, 4], nil] as [[Int]?] {
            let refused = await refusal {
                try await desk.apply(self.accept(3, "3-release/release.md", composition: seen))
            }
            XCTAssertEqual(refused, .stageStale(3), String(describing: seen))
        }

        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [2, 1]))

        let release = doc("3-release/release.md")
        XCTAssertEqual(release.accepted, "acceptance")
        XCTAssertNil(release.atGate)
        XCTAssertEqual(notes(release).last, "stage acceptance accepted by owner")
        XCTAssertEqual(
            composition(release),
            [.init(number: 1, commit: nil, title: "a"), .init(number: 2, commit: nil, title: "b")])
        let text = read("3-release/release.md")
        let section = try XCTUnwrap(text.range(of: "## Composition\n\n- #1 a\n- #2 b\n"))
        let feed = try XCTUnwrap(text.range(of: " · note\nnext by saqlume"))
        XCTAssertLessThan(section.lowerBound, feed.lowerBound)

        _ = try await desk.apply(stage(3, "publish"))

        XCTAssertEqual(doc("3-release/release.md").stage, "publish")
        XCTAssertEqual(doc("3-release/release.md").accepted, "acceptance")
    }

    // UnfinishedHoldsTheRelease (ruling 6): a task moved into the release
    // before done holds it: the acceptance, the step onto publish and the
    // closing are refused, naming it.
    func testAnUnfinishedTaskHoldsTheRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(3)))
        takeLead("3-release/release.md")
        await desk.rescan()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        let before = snapshot()

        var refused = await refusal {
            try await desk.apply(self.accept(3, "3-release/release.md", composition: [1, 2]))
        }

        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_release_unfinished")
        XCTAssertTrue(refused?.routeFailureMessage.contains("#2") == true)
        XCTAssertEqual(snapshot(), before)

        // Out of it, the rest is accepted once the lead hands it over
        // again: the move staled the handing (task 419).
        _ = try await desk.apply(.moveToRelease(number: 2, release: .none))
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1]))
        // Into it by hand: no acceptance is withdrawn, and the step onto
        // publish is refused all the same.
        edit("2-b/task.md") { $0.set("release", "3") }
        await desk.rescan()

        refused = await refusal { try await desk.apply(self.stage(3, "publish")) }

        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        XCTAssertEqual(doc("3-release/release.md").stage, "acceptance")

        edit("2-b/task.md") { $0.header.removeAll { $0.key == "release" } }
        await desk.rescan()
        _ = try await desk.apply(stage(3, "publish"))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(3)))

        refused = await refusal { try await desk.apply(self.close(3)) }

        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        XCTAssertTrue(exists("3-release/release.md"))
    }

    // MoveWithdrawsAcceptance: a move into the accepted release takes the
    // acceptance away, and publishing waits for the owner again.
    func testAMoveAfterAcceptanceWithdrawsIt() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        try await addTask(desk, "c")

        _ = try await desk.apply(.moveToRelease(number: 4, release: .number(3)))

        let release = doc("3-release/release.md")
        XCTAssertNil(release.accepted)
        XCTAssertEqual(release.stage, "acceptance")
        XCTAssertEqual(notes(release).last, "acceptance withdrawn: #4 moved")
        let refused = await refusal { try await desk.apply(self.stage(3, "publish")) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
        XCTAssertEqual(doc("3-release/release.md").stage, "acceptance")
    }

    // PublishOnlyAsAccepted: a composition changed past the desk (a task's
    // header edited by hand) is not the one accepted: the step onto
    // publish and the closing refuse tracker_gate.
    func testPublishChecksTheComposition() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        try await addTask(desk, "c")
        // Done and into the release by hand: the next preparation archives
        // it with the release, and no acceptance is withdrawn.
        edit("4-c/task.md") {
            $0.set("status", "done")
            $0.set("closed", "2026-11-19 16:00")
            $0.set("release", "3")
        }
        await desk.rescan()

        var refused = await refusal { try await desk.apply(self.stage(3, "publish")) }

        XCTAssertEqual(refused, .gate(3, "acceptance", kind: .release))
        var index = await desk.index()
        XCTAssertEqual(index.archive?.row(4)?.release, 3)
        XCTAssertEqual(doc("3-release/release.md").accepted, "acceptance")
        XCTAssertEqual(doc("3-release/release.md").stage, "acceptance")

        // Out again, accepted again, published; then the same by hand.
        _ = try await desk.apply(.moveToRelease(number: 4, release: .none))
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        _ = try await desk.apply(stage(3, "publish"))
        try await addTask(desk, "d")
        edit("5-d/task.md") {
            $0.set("status", "done")
            $0.set("closed", "2026-11-19 16:00")
            $0.set("release", "3")
        }
        await desk.rescan()

        refused = await refusal { try await desk.apply(self.close(3)) }

        XCTAssertEqual(refused, .gate(3, "acceptance", kind: .release))
        index = await desk.index()
        XCTAssertEqual(index.archive?.row(5)?.release, 3)
        XCTAssertNil(index.archive?.row(3))
        XCTAssertNil(doc("3-release/release.md").closed)
    }

    // PublishGateHeldInAuto: a change to auto passes the release's
    // intermediate gate, not the one before publishing; the release waits
    // there in auto too.
    func testAutoKeepsThePublishGate() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(done(1, gated))
        takeLead("2-release/release.md")
        await desk.rescan()
        _ = try await desk.apply(stage(2, "changes", gated))
        _ = try await desk.apply(stage(2, "version", gated))
        _ = try await desk.apply(review(2, gated))
        XCTAssertEqual(doc("2-release/release.md").atGate, "version")

        _ = try await desk.apply(.setMode(number: 2, mode: .auto, workflow: gated))

        var release = doc("2-release/release.md")
        XCTAssertNil(release.atGate)
        XCTAssertEqual(Array(notes(release).suffix(2)), ["mode auto by owner", "gate version passed: mode auto"])
        _ = try await desk.apply(stage(2, "verify", gated))
        _ = try await desk.apply(stage(2, "build", gated))
        _ = try await desk.apply(stage(2, "acceptance", skip: "nothing to run", gated))
        var refused = await refusal { try await desk.apply(self.stage(2, "publish", self.gated)) }
        XCTAssertEqual(refused, .gate(2, "acceptance", kind: .release))
        _ = try await desk.apply(review(2, gated))
        XCTAssertEqual(doc("2-release/release.md").atGate, "acceptance")

        _ = try await desk.apply(.setMode(number: 2, mode: .interactive, workflow: gated))
        _ = try await desk.apply(.setMode(number: 2, mode: .auto, workflow: gated))

        release = doc("2-release/release.md")
        XCTAssertEqual(release.atGate, "acceptance")
        XCTAssertEqual(notes(release).last, "mode auto by owner")
        XCTAssertFalse(notes(release).contains("gate acceptance passed: mode auto"))
        refused = await refusal { try await desk.apply(self.stage(2, "publish", self.gated)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_gate")
    }

    // The design's «Цикл выпуска»: the release closes on its last stage
    // only.
    func testCloseOnlyOnTheLastStage() async throws {
        let desk = try await releaseDesk()
        _ = try await desk.apply(stage(3, "changes"))
        var before = snapshot()

        var refused = await refusal { try await desk.apply(self.close(3)) }

        XCTAssertEqual(refused, .stageNotLast(3))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_stage_not_last")
        XCTAssertEqual(snapshot(), before)

        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        before = snapshot()

        refused = await refusal { try await desk.apply(self.close(3)) }

        XCTAssertEqual(refused, .stageNotLast(3))
        XCTAssertEqual(snapshot(), before)
    }

    // ClosedReleaseIsFrozen, the design's «Закрытие» (ruling 3): the closing
    // adds to each line of the composition the commit of its task's
    // snapshot, from the task's row of the index (none for a task with no
    // row), sets `closed`, writes the row `kind: release`, `status: closed`
    // and takes the folder away, as an epic's.
    func testClosingArchivesTheReleaseWithSnapshots() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        try await addTask(desk, "c")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(done(2))
        // Task 3 holds a repository of its own: done, it stays live, with
        // no row of the index.
        write("3-c/example/notes.txt", "unpublished example\n")
        try TrackerHistory.start(tracker + "/3-c/example")
        var index = try await desk.apply(done(3))
        XCTAssertNil(index.archive?.row(3))
        XCTAssertEqual(index.item(3)?.release, 4)
        takeLead("4-release/release.md")
        await desk.rescan()
        try await walk(desk, 4)
        _ = try await desk.apply(review(4))
        _ = try await desk.apply(accept(4, "4-release/release.md", composition: [1, 2, 3]))
        _ = try await desk.apply(stage(4, "publish"))
        index = await desk.index()
        let one = try XCTUnwrap(index.archive?.row(1)?.commit)
        let two = try XCTUnwrap(index.archive?.row(2)?.commit)

        index = try await desk.apply(close(4))

        XCTAssertNil(index.item(4))
        XCTAssertFalse(exists("4-release"))
        let row = try XCTUnwrap(index.archive?.row(4))
        XCTAssertEqual(row.kind, .release)
        XCTAssertEqual(row.status, .closed)
        XCTAssertEqual(row.title, "release")
        XCTAssertNil(row.epic)
        XCTAssertNil(row.release)
        XCTAssertEqual(row.folder, "4-release")
        XCTAssertNotNil(row.closed)
        XCTAssertEqual(rows().first { $0.number == 4 }?.kind, .release)
        let shipped = archived(index, 4, "release.md")
        XCTAssertEqual(shipped.value("closed"), row.closed)
        XCTAssertNil(shipped.session)
        // Its lead led it at the close (task 182).
        XCTAssertEqual(shipped.heldBy, lead.holder)
        XCTAssertEqual(row.heldBy, lead.holder)
        XCTAssertEqual(notes(shipped).last, "closed by lead")
        XCTAssertEqual(
            composition(shipped),
            [
                .init(number: 1, commit: one, title: "a"), .init(number: 2, commit: two, title: "b"),
                .init(number: 3, commit: nil, title: "c"),
            ])
        XCTAssertEqual(
            git(["log", "-2", "--format=%s"]).split(separator: "\n"),
            ["Archive release 4", "Close release 4: release"])
        // Ruling 6 of the controller: a release is no closed set of tasks.
        let sets = await desk.closedSets()
        XCTAssertFalse(sets.joined().contains { $0.number == 4 })
    }

    // A close whose archiving broke (git refused the snapshot) leaves the
    // release live with `closed` and no row; the next pass of the
    // preparation finishes it alone, as `closeRelease` takes it, and it is
    // still no closed set.
    func testAClosedReleaseWhoseArchivingBrokeIsFinishedNext() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        _ = try await desk.apply(stage(3, "publish"))
        var index = await desk.index()
        let one = try XCTUnwrap(index.archive?.row(1)?.commit)
        let two = try XCTUnwrap(index.archive?.row(2)?.commit)
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(beforeArchiving: { _, folder in
                if folder == "3-release" { FileManager.default.createFile(atPath: lock, contents: nil) }
            }))

        let refused = await refusal { try await desk.apply(self.close(3)) }

        guard case .gitFailed = refused else {
            return XCTFail("expected gitFailed, got \(String(describing: refused))")
        }
        XCTAssertNotNil(doc("3-release/release.md").closed)
        XCTAssertNil(rows().first { $0.number == 3 })
        let sets = await desk.closedSets()
        XCTAssertFalse(sets.joined().contains { $0.number == 3 })
        await desk.setHooks(.init())
        try fm.removeItem(atPath: lock)

        await desk.rescan()
        index = await desk.index()

        XCTAssertNil(index.item(3))
        XCTAssertFalse(exists("3-release"))
        let row = try XCTUnwrap(index.archive?.row(3))
        XCTAssertEqual(row.kind, .release)
        XCTAssertEqual(row.status, .closed)
        XCTAssertEqual(rows().first { $0.number == 3 }?.kind, .release)
        XCTAssertEqual(
            composition(archived(index, 3, "release.md")),
            [.init(number: 1, commit: one, title: "a"), .init(number: 2, commit: two, title: "b")])
        XCTAssertEqual(
            git(["log", "-2", "--format=%s"]).split(separator: "\n"),
            ["Archive release 3", "Close release 3: release"])
    }

    // Ruling 6 of the controller: a release closed by hand is no closed set
    // of a task or an epic. The preparation still takes it into the
    // archive, alone, on its own path (`closedReleases`, fix round 1); git
    // refusing that archiving keeps it live while the sets are asked.
    func testAClosedReleaseIsNoClosedSet() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.newRelease(title: "a"))
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(beforeArchiving: { _, _ in FileManager.default.createFile(atPath: lock, contents: nil) }))
        closeByHand("1-a/release.md")
        await desk.rescan()

        let sets = await desk.closedSets()
        let set = try await desk.closedSet(of: 1)

        XCTAssertTrue(exists("1-a/release.md"))
        XCTAssertFalse(sets.joined().contains { $0.number == 1 })
        XCTAssertEqual(set, [])
        await desk.setHooks(.init())
        try fm.removeItem(atPath: lock)
        let index = try await desk.apply(.addTask(epic: nil, title: "b", body: nil, after: nil))
        XCTAssertFalse(exists("1-a"))
        XCTAssertEqual(index.archive?.row(1)?.kind, .release)
    }

    // ClosedReleaseIsFrozen: once closed, the release is its composition: a
    // task back from the archive, a move and a forget change neither it
    // nor its row.
    func testAClosedReleaseKeepsItsComposition() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        _ = try await desk.apply(stage(3, "publish"))
        var index = try await desk.apply(close(3))
        let row = try XCTUnwrap(index.archive?.row(3))
        let shipped = try XCTUnwrap(composition(archived(index, 3, "release.md")))
        XCTAssertEqual(shipped.map(\.number), [1, 2])

        _ = try await desk.apply(.reopen(number: 1))
        XCTAssertEqual(doc("1-a/task.md").release, 3)
        let refused = await refusal { try await desk.apply(.moveToRelease(number: 2, release: .none)) }
        XCTAssertEqual(refused, .releaseShipped(2, 3))
        _ = try await desk.apply(.forget(number: 2, withTasks: false))
        index = try await desk.apply(done(1))

        // Done again, it goes into the next release beside the closed one
        // (task 420), which keeps its row and snapshot.
        XCTAssertEqual(index.archive?.row(1)?.release, 3)
        XCTAssertEqual(index.archive?.row(1)?.alsoIn.count, 1)
        XCTAssertEqual(index.archive?.row(3), row)
        XCTAssertEqual(composition(archived(index, 3, "release.md")), shipped)
    }

    // OffFreezes: switched off, the release's tools are refused and nothing
    // is written; switched on again, it goes on where it stood.
    func testAFrozenReleaseRefusesItsTools() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        let before = snapshot()

        for change: TrackerChange in [
            stage(3, "build", off),
            accept(3, "3-release/release.md", composition: [1, 2], off),
            close(3, off),
            review(3, off),
            .setMode(number: 3, mode: .auto, workflow: off),
            .returnToStage(number: 3, stage: "build", text: nil, workflow: off),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off", "\(change)")
        }

        XCTAssertEqual(snapshot(), before)
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        XCTAssertEqual(doc("3-release/release.md").accepted, "acceptance")
    }

    // MARK: The owner's corrections

    // A release made by mistake: open and with no task, live or archived, the
    // owner deletes it as an empty epic (final review, finding 1).
    func testAnEmptyOpenReleaseIsRemoved() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.newRelease(title: "a"))

        let index = try await desk.apply(.remove(number: 1, withTasks: false, workflow: on))

        XCTAssertNil(index.item(1))
        XCTAssertFalse(exists("1-a"))
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), "Remove #1: a")
        XCTAssertEqual(read(".last-number"), "1\n")
    }

    // No `release: n` is left dangling: a release a live task or a row of
    // the index names stays, and so does a closed one and any while releases
    // are off; nothing is written.
    func testARemoveOfAReleaseNeedsItOpenAndEmpty() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))
        try await addTask(desk, "c")
        _ = try await desk.apply(.moveToRelease(number: 4, release: .number(3)))
        _ = try await desk.apply(.newRelease(title: "d"))
        let before = snapshot()

        var refused = await refusal { try await desk.apply(.remove(number: 2, withTasks: false, workflow: self.on)) }
        XCTAssertEqual(refused, .releaseHasTasks(2, [1]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_release_has_tasks")
        refused = await refusal { try await desk.apply(.remove(number: 3, withTasks: true, workflow: self.on)) }
        XCTAssertEqual(refused, .releaseHasTasks(3, [4]))
        refused = await refusal { try await desk.apply(.remove(number: 5, withTasks: false, workflow: self.off)) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_releases_off")
        XCTAssertEqual(snapshot(), before)

        // Closed, and its archiving held back: still live, and kept.
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(beforeArchiving: { _, _ in FileManager.default.createFile(atPath: lock, contents: nil) }))
        closeByHand("5-d/release.md")
        await desk.rescan()
        let closed = snapshot()
        refused = await refusal { try await desk.apply(.remove(number: 5, withTasks: false, workflow: self.on)) }
        XCTAssertEqual(refused, .releaseClosed(5))
        XCTAssertEqual(snapshot(), closed)
        await desk.setHooks(.init())
        try? fm.removeItem(atPath: lock)
    }

    // A release has no place among the tasks and no tags: `place` would move
    // its folder into an epic, where the scan does not look (final review,
    // minor 1).
    func testAReleaseIsNotPlacedOrTagged() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "E", after: nil))
        _ = try await desk.apply(.newRelease(title: "r"))
        let before = snapshot()

        for change: TrackerChange in [
            .place(number: 2, epic: 1, after: nil),
            .place(number: 2, epic: nil, after: nil),
            .setTags(number: 2, tags: ["ui"]),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused, .noSuchItem(2), "\(change)")
        }
        XCTAssertEqual(snapshot(), before)
        XCTAssertTrue(exists("2-r/release.md"))
    }

    // The owner names an open release from its tab, as a session's lead does
    // with `set_release {title}`, with no lead needed; a closed one and any
    // while releases are off keep their name (final review, finding 1).
    func testTheOwnerTitlesAnOpenRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(done(1))
        takeLead("2-release/release.md")
        await desk.rescan()

        let index = try await desk.apply(.retitleRelease(number: 2, title: "0.6", workflow: on))

        XCTAssertEqual(doc("2-release/release.md").title, "0.6")
        XCTAssertEqual(index.item(2)?.title, "0.6")
        XCTAssertEqual(notes(doc("2-release/release.md")).last, "title 0.6 by owner")
        XCTAssertEqual(doc("2-release/release.md").session, lead.holder, "the lead keeps it")
        XCTAssertEqual(git(["log", "-1", "--format=%s"]), "Release #2 is 0.6")
        // The same title again writes nothing.
        let head = git(["rev-parse", "HEAD"])
        _ = try await desk.apply(.retitleRelease(number: 2, title: "0.6", workflow: on))
        XCTAssertEqual(git(["rev-parse", "HEAD"]), head)

        try await addTask(desk, "b")
        let before = snapshot()
        for (change, code) in [
            (TrackerChange.retitleRelease(number: 2, title: "0.7", workflow: off), "tracker_releases_off"),
            // An archived task, and a live one.
            (.retitleRelease(number: 1, title: "0.7", workflow: on), "tracker_no_such_item"),
            (.retitleRelease(number: 3, title: "0.7", workflow: on), "tracker_no_such_item"),
        ] {
            let refused = await refusal { try await desk.apply(change) }
            XCTAssertEqual(refused?.routeFailureCode, code, "\(change)")
        }
        XCTAssertEqual(snapshot(), before)

        // Closed, its archiving held back: still live, and frozen.
        let lock = tracker.parentPath + "/.git/index.lock"
        await desk.setHooks(
            .init(beforeArchiving: { _, _ in FileManager.default.createFile(atPath: lock, contents: nil) }))
        closeByHand("2-release/release.md")
        await desk.rescan()
        let refused = await refusal {
            try await desk.apply(.retitleRelease(number: 2, title: "0.7", workflow: self.on))
        }
        XCTAssertEqual(refused, .releaseClosed(2))
        XCTAssertEqual(doc("2-release/release.md").title, "0.6")
        await desk.setHooks(.init())
        try? fm.removeItem(atPath: lock)
    }

    // A task with no title is the line `- #5`, which an editor trimming the
    // line ends leaves as it is; both sides read it, with a commit too
    // (final review, minor 3).
    func testACompositionLineWithNoTitleReads() {
        XCTAssertEqual(TrackerComposition.render(.init(number: 5, commit: nil, title: "")), "- #5")
        XCTAssertEqual(
            TrackerComposition.render(.init(number: 5, commit: "abc1234", title: "")), "- #5 @abc1234")
        XCTAssertEqual(
            TrackerComposition.parse("## Composition\n\n- #5\n- #6 @abc1234\n- #7 @abc1234 Seven\n- #8 \n"),
            [
                .init(number: 5, commit: nil, title: ""), .init(number: 6, commit: "abc1234", title: ""),
                .init(number: 7, commit: "abc1234", title: "Seven"), .init(number: 8, commit: nil, title: ""),
            ])
        let body = TrackerComposition.replacing(in: "What is new.\n", with: [.init(number: 5, commit: nil, title: "")])
        XCTAssertEqual(body, "What is new.\n\n## Composition\n\n- #5\n")
        XCTAssertEqual(TrackerComposition.parse(body)?.map(\.number), [5])
    }

    // An acceptance or a closing whose text takes no composition is refused
    // with nothing written, never recorded without one (final review,
    // minor 2).
    func testACompositionWithNoHeaderIsRefused() {
        XCTAssertThrowsError(try TrackerDesk.withComposition([], in: "no header\n", number: 3)) {
            XCTAssertEqual($0 as? TrackerRefusal, .headerBroken(3))
        }
        XCTAssertEqual(
            try TrackerDesk.withComposition(
                [.init(number: 1, commit: nil, title: "a")], in: "---\ntitle: r\n---\n", number: 3),
            "---\ntitle: r\n---\n## Composition\n\n- #1 a\n")
    }

    // Task 76: a deferred task of a release holds it, as an open one does
    // (the release model's statuses: deferred is open for a release).
    func testADeferredTaskHoldsTheRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        try await addTask(desk, "b")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.moveToRelease(number: 2, release: .number(3)))
        _ = try await desk.apply(.setStatus(number: 2, status: .deferred))
        takeLead("3-release/release.md")
        await desk.rescan()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))

        let refused = await refusal {
            try await desk.apply(self.accept(3, "3-release/release.md", composition: [1, 2]))
        }

        XCTAssertEqual(refused, .releaseUnfinished(3, [2]))
        XCTAssertEqual(doc("2-b/task.md").release, 3)
    }

    /// A release has no kind: `set_type` on one is refused as no such task
    /// (task 76; review of it, finding 8 of the helper's side).
    func testAReleaseTakesNoType() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.newRelease(title: "Срочная 0.5.1"))

        let refused = await refusal { try await desk.apply(.setType(number: 1, type: .bug)) }

        XCTAssertEqual(refused, .noSuchItem(1))
    }

    // MARK: A session's releases (task 419)

    /// A session that is no lead: it sorts the releases.
    private let sorter = TrackerAgent(holder: "claude S", author: "session sorter")

    // A session's add_release: a release whose feed names it, never the
    // next one.
    func testASessionsNewReleaseNamesIt() async throws {
        let desk = try await createdDesk()

        let index = try await desk.apply(.newRelease(title: "solo_lints 0.5.0", by: sorter))

        let release = try XCTUnwrap(index.item(1))
        XCTAssertTrue(release.isRelease)
        XCTAssertFalse(release.next)
        XCTAssertEqual(notes(doc(release.folder + "/release.md")), ["added by sorter"])
    }

    // A session's move of a live task: the task's note names it, the feeds
    // of both open releases say which task came and went, in the same
    // commit as the task's.
    func testASessionsMoveIsNotedInTheTaskAndBothReleases() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "one"))
        _ = try await desk.apply(.newRelease(title: "two"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        let commits = git(["rev-list", "--count", "HEAD"])

        let index = try await desk.apply(.moveToRelease(number: 1, release: .number(3), by: sorter))

        XCTAssertEqual(index.item(1)?.release, 3)
        XCTAssertEqual(notes(doc("1-a/task.md")).last, "release 3 by sorter")
        XCTAssertEqual(notes(doc("2-one/release.md")).last, "#1 moved out by sorter")
        XCTAssertEqual(notes(doc("3-two/release.md")).last, "#1 moved in by sorter")
        XCTAssertEqual(git(["status", "--porcelain"]), "")
        XCTAssertGreaterThan(Int(git(["rev-list", "--count", "HEAD"])) ?? 0, Int(commits) ?? 0)

        _ = try await desk.apply(.moveToRelease(number: 1, release: .none, by: sorter))

        XCTAssertEqual(notes(doc("1-a/task.md")).last, "out of release 3 by sorter")
        XCTAssertEqual(notes(doc("3-two/release.md")).last, "#1 moved out by sorter")
    }

    // The owner's move writes nothing into the releases' feeds: the window
    // shows it in the task's, as before.
    func testTheOwnersMoveLeavesTheReleasesFeedsAlone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "one"))
        let before = notes(doc("2-one/release.md"))

        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))

        XCTAssertEqual(notes(doc("2-one/release.md")), before)
        XCTAssertEqual(notes(doc("1-a/task.md")).last, "release 2 by owner")
    }

    // A done task in the archive moves by its row; the releases' feeds name
    // the session, for it has no feed of its own.
    func testASessionMovesADoneTaskByItsRow() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(done(1))
        _ = try await desk.apply(.newRelease(title: "b"))

        let index = try await desk.apply(.moveToRelease(number: 1, release: .number(3), by: sorter))

        XCTAssertEqual(index.archive?.row(1)?.release, 3)
        XCTAssertEqual(notes(doc("2-release/release.md")).last, "#1 moved out by sorter")
        XCTAssertEqual(notes(doc("3-b/release.md")).last, "#1 moved in by sorter")
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    // A session's move into an accepted release writes its note and the
    // withdrawal in one change of the release's file, the move first.
    func testASessionsMoveIntoAnAcceptedReleaseNotesBoth() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "one"))
        acceptByHand("2-one/release.md")
        await desk.rescan()

        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2), by: sorter))

        let release = doc("2-one/release.md")
        XCTAssertNil(release.value("accepted"))
        XCTAssertEqual(Array(notes(release).suffix(2)), ["#1 moved in by sorter", "acceptance withdrawn: #1 moved"])
        XCTAssertEqual(git(["status", "--porcelain"]), "")
    }

    // A move to where the task stands writes nothing.
    func testASessionsMoveToWhereTheTaskStandsWritesNothing() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "a")
        _ = try await desk.apply(.newRelease(title: "one"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2)))
        let before = snapshot()

        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(2), by: sorter))

        XCTAssertEqual(snapshot(), before)
    }

    // Task 419, the owner's question 4: the lead hands the release over
    // with the composition it summed up; with none, or another set than the
    // release has now, nothing is handed over, and the refusal says which
    // tasks came and went. The order of the numbers does not matter.
    func testTheLeadHandsOverTheCompositionItSummedUp() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        let before = snapshot()

        var refused = await refusal { try await desk.apply(self.review(3, composition: [])) }
        XCTAssertEqual(refused, .releaseCompositionDiffers(3, said: [], now: [1, 2]))
        XCTAssertEqual(refused?.routeFailureCode, "tracker_release_changed")
        XCTAssertEqual(snapshot(), before)

        refused = await refusal {
            try await desk.apply(
                .agentStatus(number: 3, by: self.lead, status: .review, slug: nil, expecting: nil, workflow: self.on))
        }
        XCTAssertEqual(refused, .releaseCompositionDiffers(3, said: nil, now: [1, 2]))
        XCTAssertTrue(refused?.routeFailureMessage.contains("describe_tracker {release: 3}") == true)
        XCTAssertEqual(snapshot(), before)

        refused = await refusal { try await desk.apply(self.review(3, composition: [1, 4])) }
        let message = try XCTUnwrap(refused?.routeFailureMessage)
        XCTAssertTrue(message.contains("#2 came in"), message)
        XCTAssertTrue(message.contains("#4 went out"), message)
        XCTAssertEqual(snapshot(), before)

        _ = try await desk.apply(review(3, composition: [2, 1]))

        XCTAssertEqual(notes(doc("3-release/release.md")).last, "at gate acceptance by lead\ncomposition: #1, #2")
    }

    // MARK: A task in several releases (task 420)

    /// The number of the open release titled [title].
    private func release(_ index: TrackerIndex, _ title: String) throws -> Int {
        try XCTUnwrap(index.items.first { $0.isRelease && $0.title == title }?.number)
    }

    // Requirement 1: a done task added to a second release is in the
    // composition of both, and each hands over with it.
    func testATaskInTwoReleasesIsInTheCompositionOfBoth() async throws {
        let desk = try await releaseDesk()
        var index = try await desk.apply(.newRelease(title: "0.8"))
        let other = try release(index, "0.8")
        takeLead("\(other)-0-8/release.md")
        await desk.rescan()

        index = try await desk.apply(.moveToRelease(number: 1, release: .number(other), add: true))

        XCTAssertEqual(index.archive?.row(1)?.releases, [3, other])
        XCTAssertEqual(rows().first { $0.number == 1 }?.alsoIn, [other])
        XCTAssertEqual(releaseComposition(3), [1, 2])
        XCTAssertEqual(releaseComposition(other), [1])
        try await walk(desk, 3)
        try await walk(desk, other)
        let refused = await refusal { try await desk.apply(self.review(other, composition: [])) }
        XCTAssertEqual(refused?.routeFailureCode, "tracker_release_changed")
        _ = try await desk.apply(review(other, composition: [1]))
        _ = try await desk.apply(review(3, composition: [1, 2]))

        // The same add again writes nothing.
        let before = snapshot()
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(other), add: true))
        XCTAssertEqual(snapshot(), before)
    }

    // Requirement 2: a done task a closed release shipped goes into an open
    // one by add alone; the closed release keeps it, its row and its
    // snapshot as they were.
    func testADoneTaskOfAClosedReleaseGoesIntoAnOpenOneByAddAlone() async throws {
        let desk = try await releaseDesk()
        try await walk(desk, 3)
        _ = try await desk.apply(review(3))
        _ = try await desk.apply(accept(3, "3-release/release.md", composition: [1, 2]))
        _ = try await desk.apply(stage(3, "publish"))
        var index = try await desk.apply(close(3))
        let row = try XCTUnwrap(index.archive?.row(3))
        let shipped = composition(archived(index, 3, "release.md"))
        index = try await desk.apply(.newRelease(title: "lints 0.5"))
        let later = try release(index, "lints 0.5")

        let refused = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .number(later))) }
        XCTAssertEqual(refused, .releaseShipped(1, 3))
        let out = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .none, from: 3)) }
        XCTAssertEqual(out, .releaseShipped(1, 3))

        index = try await desk.apply(.moveToRelease(number: 1, release: .number(later), add: true))

        XCTAssertEqual(index.archive?.row(1)?.releases, [3, later])
        XCTAssertEqual(index.archive?.row(3), row)
        XCTAssertEqual(composition(archived(index, 3, "release.md")), shipped)
        XCTAssertEqual(releaseComposition(later), [1])
    }

    // Requirement 3: a task in several releases names the one it leaves; a
    // move or a taking out without it is refused, nothing written. With one
    // release, the header is written as before.
    func testAMoveOfATaskInSeveralReleasesSaysWhichItLeaves() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(.newRelease(title: "A"))
        _ = try await desk.apply(.newRelease(title: "B"))
        var index = try await desk.apply(.newRelease(title: "C"))
        let (a, b, c) = (try release(index, "A"), try release(index, "B"), try release(index, "C"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(a)))
        index = try await desk.apply(.moveToRelease(number: 1, release: .number(b), add: true))
        XCTAssertEqual(doc("1-c/task.md").value("release"), String(a))
        XCTAssertEqual(doc("1-c/task.md").value("also_in"), String(b))
        XCTAssertEqual(index.item(1)?.releases, [a, b])
        XCTAssertEqual(notes(doc("1-c/task.md")).last, "release \(b) by owner")

        let before = snapshot()
        let moved = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .number(c))) }
        XCTAssertEqual(moved, .releaseAmbiguous(1, [a, b]))
        let taken = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .none)) }
        XCTAssertEqual(taken, .releaseAmbiguous(1, [a, b]))
        let next = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .next)) }
        XCTAssertEqual(next, .releaseAmbiguous(1, [a, b]))
        // Into one of its own releases is no exception (review 1 of 420).
        let own = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .number(b))) }
        XCTAssertEqual(own, .releaseAmbiguous(1, [a, b]))
        let stranger = await refusal {
            try await desk.apply(.moveToRelease(number: 1, release: .number(c), from: c))
        }
        XCTAssertEqual(stranger, .noSuchItem(c))
        XCTAssertEqual(snapshot(), before)

        index = try await desk.apply(.moveToRelease(number: 1, release: .number(c), from: a))
        XCTAssertEqual(index.item(1)?.releases, [c, b])
        index = try await desk.apply(.moveToRelease(number: 1, release: .none, from: b))
        XCTAssertEqual(index.item(1)?.releases, [c])
        XCTAssertNil(doc("1-c/task.md").value("also_in"))
        XCTAssertEqual(notes(doc("1-c/task.md")).last, "out of release \(b) by owner")
        // One release: as before task 420.
        index = try await desk.apply(.moveToRelease(number: 1, release: .number(a)))
        XCTAssertEqual(index.item(1)?.releases, [a])
    }

    // A task in the next release and another one, moved to the next without
    // from, is told which ones it is in, as into any other (review 1 of 420).
    func testAMoveIntoTheNextReleaseOfATaskInSeveralSaysWhichItLeaves() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "c")
        var index = try await desk.apply(.newRelease(title: "A"))
        let a = try release(index, "A")
        _ = try await desk.apply(.moveToRelease(number: 1, release: .next))
        index = try await desk.apply(.moveToRelease(number: 1, release: .number(a), add: true))
        let releases = try XCTUnwrap(index.item(1)?.releases)
        XCTAssertEqual(releases.count, 2)
        let before = snapshot()
        let next = await refusal { try await desk.apply(.moveToRelease(number: 1, release: .next)) }
        XCTAssertEqual(next, .releaseAmbiguous(1, releases))
        XCTAssertEqual(snapshot(), before)
    }

    // Requirement 4: an add withdraws the acceptance of the release it went
    // into, not of the others the task is in.
    func testAnAddWithdrawsTheAcceptanceOfThatReleaseAlone() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(.newRelease(title: "A"))
        let index = try await desk.apply(.newRelease(title: "B"))
        let (a, b) = (try release(index, "A"), try release(index, "B"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(a)))
        acceptByHand("\(a)-a/release.md")
        acceptByHand("\(b)-b/release.md")
        await desk.rescan()

        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(b), add: true))

        XCTAssertNotNil(doc("\(a)-a/release.md").value("accepted"))
        XCTAssertNil(doc("\(b)-b/release.md").value("accepted"))
        XCTAssertEqual(notes(doc("\(b)-b/release.md")).last, "acceptance withdrawn: #1 moved")
    }

    // Requirement 6: a dropped task leaves every open release it is in,
    // withdrawing each acceptance; a task back from the archive leaves its
    // open ones and keeps its closed one.
    func testDroppedAndReopenedLeaveEveryOpenRelease() async throws {
        let desk = try await createdDesk()
        try await addTask(desk, "c")
        _ = try await desk.apply(.newRelease(title: "A"))
        let index = try await desk.apply(.newRelease(title: "B"))
        let (a, b) = (try release(index, "A"), try release(index, "B"))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(a)))
        _ = try await desk.apply(.moveToRelease(number: 1, release: .number(b), add: true))
        acceptByHand("\(a)-a/release.md")
        acceptByHand("\(b)-b/release.md")
        await desk.rescan()

        var after = try await desk.apply(.setStatus(number: 1, status: .dropped, workflow: on))

        XCTAssertEqual(after.archive?.row(1)?.releases, [])
        XCTAssertNil(doc("\(a)-a/release.md").value("accepted"))
        XCTAssertNil(doc("\(b)-b/release.md").value("accepted"))

        // Done into A and B, A closed by hand, back from the archive: B goes,
        // A stays.
        try await addTask(desk, "d")
        let d = try XCTUnwrap(TrackerScan.scan(project: project).items.first { $0.title == "d" }?.number)
        _ = try await desk.apply(.moveToRelease(number: d, release: .number(a)))
        _ = try await desk.apply(.moveToRelease(number: d, release: .number(b), add: true))
        after = try await desk.apply(done(d))
        XCTAssertEqual(after.archive?.row(d)?.releases, [a, b])
        closeByHand("\(a)-a/release.md")
        acceptByHand("\(b)-b/release.md")
        await desk.rescan()
        after = try await desk.apply(.reopen(number: d))
        XCTAssertEqual(after.item(d)?.releases, [a])
        XCTAssertNil(doc("\(b)-b/release.md").value("accepted"))
    }

    // The header's `also_in` and the index's: read in order, each once,
    // nothing but positive numbers; one release writes as before.
    func testTheReleasesOfAHeaderAndARow() throws {
        var doc = TrackerFormat.parse("---\nrelease: 5\nalso_in: 7, 5, x, 0, 9, 7\n---\n")
        XCTAssertEqual(doc.releases, [5, 7, 9])
        XCTAssertEqual(doc.alsoIn, [7, 9])
        doc.setReleases([9])
        XCTAssertEqual(doc.value("release"), "9")
        XCTAssertNil(doc.value("also_in"))
        doc.setReleases([])
        XCTAssertNil(doc.value("release"))

        let line = #"{"number":4,"kind":"task","status":"done","title":"t","epic":null,"release":5,"also_in":[7,5,0,9],"path":"4-t","created":null,"closed":null,"commit":"0123456789012345678901234567890123456789"}"#
        let archive = try XCTUnwrap(TrackerArchive.parse(Data((line + "\n").utf8)))
        XCTAssertEqual(archive.row(4)?.releases, [5, 7, 9])
        let written = String(decoding: archive.settingReleases([5, 7], of: 4).rendered(), as: UTF8.self)
        XCTAssertTrue(written.contains(#""release":5,"path":"4-t","also_in":[7]"#), written)
        let one = String(decoding: archive.settingReleases([5], of: 4).rendered(), as: UTF8.self)
        XCTAssertFalse(one.contains("also_in"), one)
        // One of another shape reads as none: the row stays, in its first.
        let odd = line.replacingOccurrences(of: #""also_in":[7,5,0,9]"#, with: #""also_in":"7""#)
        XCTAssertEqual(TrackerArchive.parse(Data((odd + "\n").utf8))?.row(4)?.releases, [5])
    }
}

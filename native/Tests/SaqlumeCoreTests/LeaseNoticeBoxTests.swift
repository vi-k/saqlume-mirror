import XCTest

@testable import SaqlumeCore

final class LeaseNoticeBoxTests: XCTestCase {
    /// The tracker's events the window has not said it printed go on with
    /// a session by the rule of its notes (`handOn`): one for another
    /// process that runs stays, one of no process stays when the id is not
    /// bare, and one of the process goes from any id it waits under — told
    /// the id the process left a moment before (the fifth review of task
    /// 179).
    func testATaskHolderOfAnotherProcessThanTheLeadIsAnotherSession() {
        let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        let lead = TrackerHeld(id: "claude a", process: leftIn)

        XCTAssertFalse(LiveHelperDaemon.oneSession(TrackerHeld(id: "claude a", process: resumedIn), lead))
        XCTAssertTrue(LiveHelperDaemon.oneSession(TrackerHeld(id: "claude a", process: leftIn), lead))
        XCTAssertTrue(LiveHelperDaemon.oneSession(TrackerHeld(id: "claude a", process: nil), lead))
        XCTAssertFalse(LiveHelperDaemon.oneSession(TrackerHeld(id: "claude b", process: leftIn), lead))
        XCTAssertFalse(LiveHelperDaemon.oneSession(lead, nil))
    }

    func testUnseenEventsGoOnByTheRuleOfTheNotes() {
        let leftIn = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)
        func event(_ id: String, _ session: String, _ process: ProcessIdentity?) -> TrackerStageEvent {
            TrackerStageEvent(id: id, number: 1, session: session, text: id, process: process)
        }
        let events = ["p": [
            "bare": event("bare", "claude a", nil),
            "other": event("other", "claude a", resumedIn),
            "own": event("own", "claude a", leftIn),
        ]]

        let first = LiveHelperDaemon.handOn(
            events, vendor: .claude, from: "a", to: "b", process: leftIn, running: { _ in true }, bare: false)
        let late = ["p": (first["p"] ?? [:]).merging(["late": event("late", "claude a", leftIn)]) { $1 }]
        let second = LiveHelperDaemon.handOn(
            late, vendor: .claude, from: "b", to: "c", process: leftIn, running: { _ in true }, bare: true)

        XCTAssertEqual(first["p"]?["bare"]?.session, "claude a")
        XCTAssertEqual(first["p"]?["other"]?.session, "claude a")
        XCTAssertEqual(first["p"]?["own"]?.session, "claude b")
        XCTAssertEqual(second["p"]?["own"]?.session, "claude c")
        XCTAssertEqual(second["p"]?["late"]?.session, "claude c")
        XCTAssertEqual(second["p"]?["bare"]?.session, "claude a")
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lease-notices-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var box: LeaseNoticeBox {
        LeaseNoticeBox(socketURL: directory.appendingPathComponent("run/helper.sock"))
    }

    func testANoticeIsTakenOnceBySessionItWasPostedFor() throws {
        try box.post("the owner needs it", vendor: .claude, sessionID: "alice")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "bob"))
        XCTAssertNil(box.take(vendor: .codex, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "the owner needs it")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }

    /// `/clear` gave the session another id: what waited under the old one is
    /// taken under the new, by the moments it was posted at, among what the
    /// new one had already.
    func testNoticesHandedOnAreTakenUnderTheNewIdInTheirOrder() throws {
        try box.post("first", vendor: .claude, sessionID: "old")
        try box.post("second", vendor: .claude, sessionID: "new")
        try box.post("third", vendor: .claude, sessionID: "old")
        box.handOn(vendor: .claude, from: "old", to: "new")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "old"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "first\n\nsecond\n\nthird")
    }

    // MARK: - Notices for a process (task 179)

    private let leftIn = ProcessIdentity(pid: 10, startTime: 1_765_000_000_000_001, uid: 501)
    private let resumedIn = ProcessIdentity(pid: 20, startTime: 2, uid: 501)

    /// The bridge of a call from [process], with [running] the processes
    /// that run.
    private func reader(_ process: ProcessIdentity, running: Set<ProcessIdentity>) -> NoticeReader {
        NoticeReader(ancestors: [ProcessIdentity(pid: 99, startTime: 9, uid: 501), process]) {
            running.contains($0)
        }
    }

    /// A notice for a process under an id another running process also
    /// goes by — the conversation `/resume`d there — is the first one's only;
    /// once that process is gone, it is the id's.
    func testANoticeForAProcessIsNotTakenByAnotherUnderTheSameId() throws {
        try box.post("yours", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("anyone's", vendor: .claude, sessionID: "a1")
        let both: Set = [leftIn, resumedIn]

        let theirs = box.take(vendor: .claude, sessionID: "a1", reader: reader(resumedIn, running: both))
        XCTAssertEqual(theirs, "anyone's")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "a1", reader: reader(resumedIn, running: both)))
        let gone = box.take(vendor: .claude, sessionID: "a1", reader: reader(resumedIn, running: [resumedIn]))
        XCTAssertEqual(gone, "yours")
    }

    /// A notice told a process under the id it left with `/clear`, after the
    /// cycle renamed its notices, is taken by its calls under the new id, in
    /// the order of the moments.
    func testANoticeForAProcessIsTakenUnderAnyIdItGoesBy() throws {
        try box.post("first", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("second", vendor: .claude, sessionID: "a2", process: leftIn)
        try box.post("not ours", vendor: .claude, sessionID: "b1", process: resumedIn)
        try box.post("codex", vendor: .codex, sessionID: "a1", process: leftIn)
        let both: Set = [leftIn, resumedIn]

        let ours = box.take(vendor: .claude, sessionID: "a2", reader: reader(leftIn, running: both))

        XCTAssertEqual(ours, "first\n\nsecond")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "a1", reader: reader(leftIn, running: both)))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "b1"), "not ours")
        XCTAssertEqual(box.take(vendor: .codex, sessionID: "a1"), "codex")
    }

    /// `/clear` in a process hands on its notices and those of no process,
    /// and leaves those of another process that runs under the old id.
    func testAHandOnOfAProcessLeavesAnotherRunningProcesssNotices() throws {
        try box.post("ours", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("theirs", vendor: .claude, sessionID: "a1", process: resumedIn)
        try box.post("anyone's", vendor: .claude, sessionID: "a1")

        box.handOn(vendor: .claude, from: "a1", to: "a2", process: leftIn, running: { _ in true })

        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a2"), "ours\n\nanyone's")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a1"), "theirs")
    }

    /// The process of a notice is read back from its name, and a name of no
    /// process gives none.
    func testTheProcessOfANoticeComesBackFromItsName() throws {
        try box.post("x", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("y", vendor: .claude, sessionID: "a2")
        let names = try FileManager.default.contentsOfDirectory(atPath: box.directory.path).sorted()
        let processes = names.map(LeaseNoticeBox.process(ofNotice:))
        XCTAssertEqual(Set(processes.map { $0 }), [leftIn, nil])
        XCTAssertNil(LeaseNoticeBox.process(ofNotice: "claude-0a1b"))
    }

    /// The bridge's own reader counts a process running by its start time.
    func testTheOwnReaderKnowsWhatRuns() throws {
        let own = NoticeReader.own(vendor: .claude)
        let parent = try XCTUnwrap(SystemServices.libprocSystem().processMetadata(pid: getppid())).identity
        XCTAssertTrue(own.running(parent))
        XCTAssertFalse(own.running(ProcessIdentity(pid: parent.pid, startTime: parent.startTime + 1, uid: parent.uid)))
    }

    private let outer = ProcessIdentity(pid: 30, startTime: 3, uid: 501)
    private let shell = ProcessIdentity(pid: 31, startTime: 4, uid: 501)
    private let supervisor = ProcessIdentity(pid: 34, startTime: 7, uid: 501)

    /// A session started inside another one's command — `claude` run from
    /// the outer session's Bash — takes none of the outer session's notices:
    /// its own process is the nearest agent above its bridge, not every
    /// process up the tree (task 179, the fourth review).
    func testANestedSessionTakesNoneOfTheOuterSessionsNotices() throws {
        try box.post("outer's", vendor: .claude, sessionID: "outer", process: outer)
        try box.post("inner's", vendor: .claude, sessionID: "inner", process: leftIn)
        let chain = [
            NoticeReader.Step(process: shell, invocation: "/bin/zsh", first: "-c"),
            NoticeReader.Step(process: leftIn, invocation: "claude", first: nil),
            NoticeReader.Step(process: ProcessIdentity(pid: 32, startTime: 5, uid: 501), invocation: "zsh", first: nil),
            NoticeReader.Step(process: outer, invocation: "/Users/a/.local/bin/claude", first: nil),
        ]
        let reader = NoticeReader.reading(chain, vendor: .claude) { _ in true }

        XCTAssertEqual(reader.ancestors, [leftIn])
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "inner", reader: reader), "inner's")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "outer"), "outer's")
    }

    /// A thread of Codex's shared server: its bridge runs under the server,
    /// not under the window that shows it, and a notice under the thread's
    /// id is its own whatever process it names (task 179).
    func testAThreadOfTheSharedServerTakesItsNoticesByItsId() throws {
        try box.post("yours", vendor: .codex, sessionID: "019a-thread", process: leftIn)
        let chain = [
            NoticeReader.Step(process: shell, invocation: "/bin/zsh", first: "-c"),
            NoticeReader.Step(process: outer, invocation: "codex", first: "app-server"),
        ]
        let reader = NoticeReader.reading(chain, vendor: .codex) { _ in true }

        XCTAssertTrue(reader.anyProcess)
        XCTAssertEqual(box.take(vendor: .codex, sessionID: "019a-thread", reader: reader), "yours")
    }

    /// A background session of claude titles itself `claude bg-spare` and
    /// runs under its terminal `claude bg-pty-host` and the shared
    /// supervisor `claude daemon`: the session is its own process, not the
    /// supervisor, or the owner's words in its console count for nothing
    /// (2026-12-09, as 2.1.340 runs it).
    func testABackgroundSessionIsItsOwnProcessNotTheSupervisor() {
        let pty = ProcessIdentity(pid: 33, startTime: 6, uid: 501)
        let chain = [
            NoticeReader.Step(process: shell, invocation: "/bin/zsh", first: "-c"),
            NoticeReader.Step(process: leftIn, invocation: "claude bg-spare", first: "--bg-spare"),
            NoticeReader.Step(process: pty, invocation: "claude bg-pty-host", first: "--bg-pty-host"),
            NoticeReader.Step(process: supervisor, invocation: "/Users/a/.local/bin/claude", first: "daemon"),
            NoticeReader.Step(process: outer, invocation: "claude", first: "--resume"),
        ]
        let reader = NoticeReader.reading(chain, vendor: .claude) { _ in true }

        XCTAssertEqual(reader.session, leftIn)
        XCTAssertEqual(reader.ancestors, [leftIn])
    }

    /// A background session whose title the bridge cannot read as claude's
    /// is neither its terminal, nor the supervisor, nor the session that
    /// started the supervisor and lives above it: no process is named, and
    /// the owner's words go by the session's id.
    func testAnUnknownTitleNamesNoProcessAboveTheSupervisor() {
        let pty = ProcessIdentity(pid: 33, startTime: 6, uid: 501)
        let chain = [
            NoticeReader.Step(process: leftIn, invocation: "claude-next spare", first: "--spare"),
            NoticeReader.Step(process: pty, invocation: "/Applications/Claude.app/Contents/MacOS/claude", first: "--bg-pty-host"),
            NoticeReader.Step(process: supervisor, invocation: "/Users/a/.local/bin/claude", first: "daemon"),
            NoticeReader.Step(process: outer, invocation: "claude", first: "--resume"),
        ]
        let reader = NoticeReader.reading(chain, vendor: .claude) { _ in true }

        XCTAssertNil(reader.session)
        XCTAssertEqual(reader.ancestors, [leftIn])
    }

    /// A service of claude's started from another session's Bash —
    /// `claude rc` — is not that session's process.
    func testAServiceUnderASessionNamesNoProcess() {
        let chain = [
            NoticeReader.Step(process: leftIn, invocation: "claude", first: "rc"),
            NoticeReader.Step(process: shell, invocation: "/bin/zsh", first: "-c"),
            NoticeReader.Step(process: outer, invocation: "claude", first: nil),
        ]
        XCTAssertNil(NoticeReader.reading(chain, vendor: .claude) { _ in true }.session)
    }

    /// A bridge with no agent above it — a session started some other way —
    /// reads as before: every process above is its own.
    func testABridgeWithNoAgentAboveKeepsItsWholeChain() {
        let chain = [
            NoticeReader.Step(process: shell, invocation: "/bin/zsh", first: "-c"),
            NoticeReader.Step(process: outer, invocation: "node", first: "cli.js"),
        ]
        XCTAssertEqual(NoticeReader.reading(chain, vendor: .claude) { _ in true }.ancestors, [shell, outer])
    }

    /// The process's `/clear` hands on every notice for it, one told under
    /// an id it left before as well (task 179, the fourth review).
    func testAHandOnTakesTheProcesssNoticesUnderAnyId() throws {
        try box.post("late", vendor: .claude, sessionID: "a0", process: leftIn)
        try box.post("now", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("theirs", vendor: .claude, sessionID: "a0", process: resumedIn)

        box.handOn(vendor: .claude, from: "a1", to: "a2", process: leftIn, running: { _ in true })

        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a2"), "late\n\nnow")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a0"), "theirs")
    }

    /// Another running process carries the old id: a notice of no process
    /// stays under it, for nothing says whose it is (task 179).
    func testAHandOnLeavesABareNoticeWhenAnotherProcessCarriesTheId() throws {
        try box.post("anyone's", vendor: .claude, sessionID: "a1")
        try box.post("ours", vendor: .claude, sessionID: "a1", process: leftIn)

        box.handOn(vendor: .claude, from: "a1", to: "a2", process: leftIn, running: { _ in true }, bare: false)

        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a2"), "ours")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "a1"), "anyone's")
    }

    /// A bridge before task 179 looks for `.notice-` after the session's
    /// file name: a notice for a process is named otherwise, and it passes
    /// it by instead of taking another process's (task 179).
    func testABridgeOfTheOldRuleDoesNotSeeANoticeForAProcess() throws {
        try box.post("for a process", vendor: .claude, sessionID: "a1", process: leftIn)
        try box.post("for anyone", vendor: .claude, sessionID: "a1")
        let own = box.file(vendor: .claude, sessionID: "a1").lastPathComponent
        let names = try FileManager.default.contentsOfDirectory(atPath: box.directory.path)

        let old = names.filter { $0.hasPrefix(own + ".notice-") }

        XCTAssertEqual(old.count, 1)
        XCTAssertNil(LeaseNoticeBox.process(ofNotice: old[0]))
    }

    /// The owner's «Забрать» takes the note of the process it was told,
    /// not the same words told another process under the same id.
    func testAWithdrawOfAProcessLeavesAnotherProcesssNote() throws {
        try box.post("granted", vendor: .claude, sessionID: "alice", process: leftIn)
        try box.post("granted", vendor: .claude, sessionID: "alice", process: resumedIn)

        XCTAssertTrue(box.withdraw("granted", vendor: .claude, sessionID: "alice", process: resumedIn))
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice", process: resumedIn))

        let rest = try FileManager.default.contentsOfDirectory(atPath: box.directory.path)
            .compactMap(LeaseNoticeBox.process(ofNotice:))
        XCTAssertEqual(rest, [leftIn])
    }

    /// The one file a session's word or an older helper's notices are kept
    /// in goes on as the oldest notice of the new id.
    func testTheOneFileOfTheOldIdIsHandedOnAsItsOldestNotice() throws {
        try box.put("older", vendor: .claude, sessionID: "old")
        try box.post("newer", vendor: .claude, sessionID: "new")
        box.handOn(vendor: .claude, from: "old", to: "new")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "old"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "older\n\nnewer")
    }

    func testTwoNoticesBeforeATakeAreTakenTogetherInOrder() throws {
        try box.post("first", vendor: .codex, sessionID: "019a-thread")
        try box.post("second", vendor: .codex, sessionID: "019a-thread")
        XCTAssertEqual(box.take(vendor: .codex, sessionID: "019a-thread"), "first\n\nsecond")
    }

    /// The window typed one notice into the console: it comes out, the rest
    /// stays in order.
    func testAWithdrawnNoticeLeavesTheRest() throws {
        try box.post("first", vendor: .claude, sessionID: "alice")
        try box.post("granted", vendor: .claude, sessionID: "alice")
        try box.post("third", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "first\n\nthird")
    }

    func testTheOnlyNoticeWithdrawnLeavesNoFile() throws {
        try box.post("granted", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: box.directory.path), [])
    }

    /// A box of one word: `put` writes over what was there, notices posted
    /// before it too.
    func testAPutWordTakesThePlaceOfWhatWasThere() throws {
        try box.post("first", vendor: .claude, sessionID: "alice")
        try box.put("due", vendor: .claude, sessionID: "alice")
        try box.put("due again", vendor: .claude, sessionID: "alice")
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "due again")
        box.remove(vendor: .claude, sessionID: "alice")
        XCTAssertNil(box.read(vendor: .claude, sessionID: "alice"))
    }

    /// A helper before 2026-12-01 kept a session's notices in one file, a
    /// paragraph each: a bridge of today takes them first, and the window
    /// takes one of them out.
    func testTheFileOfAnOlderHelperIsTakenFirst() throws {
        try FileManager.default.createDirectory(at: box.directory, withIntermediateDirectories: true)
        try Data("old one\n\nold two".utf8).write(to: box.file(vendor: .claude, sessionID: "alice"))
        try box.post("new", vendor: .claude, sessionID: "alice")
        XCTAssertTrue(box.withdraw("old one", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "old two\n\nnew")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "old two\n\nnew")
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }

    /// Past the limit, a long notice is cut and the notices after it wait
    /// for the next call.
    func testNoticesPastTheLimitWaitForTheNextCall() throws {
        let long = String(repeating: "x", count: LeaseNoticeBox.maximumBytes + 10)
        try box.post(long, vendor: .claude, sessionID: "alice")
        try box.post("after", vendor: .claude, sessionID: "alice")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice")?.utf8.count, LeaseNoticeBox.maximumBytes)
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "after")
    }

    /// Not there, or only part of a paragraph: nothing is taken out.
    func testANoticeNotThereIsNotWithdrawn() throws {
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        try box.post("granted until 12:27", vendor: .claude, sessionID: "alice")
        XCTAssertFalse(box.withdraw("granted", vendor: .claude, sessionID: "alice"))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice"), "granted until 12:27")
    }

    func testTheBoxLivesBesideTheSocket() {
        XCTAssertEqual(
            box.directory.standardizedFileURL,
            directory.appendingPathComponent("run/lease-notices", isDirectory: true).standardizedFileURL)
    }

    /// A session id is the agent's to choose; it never names a path outside
    /// the box.
    func testASessionIdCannotLeaveTheBox() throws {
        for id in ["../escape", "a/b", "", ".", "..", String(repeating: "x", count: 300)] {
            let file = box.file(vendor: .claude, sessionID: id)
            XCTAssertEqual(
                file.deletingLastPathComponent().standardizedFileURL, box.directory.standardizedFileURL,
                id)
            XCTAssertFalse(file.lastPathComponent.contains("/"), id)
            XCTAssertLessThanOrEqual(file.lastPathComponent.utf8.count, 255, id)
        }
        try box.post("x", vendor: .claude, sessionID: "../escape")
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "../escape"), "x")
    }

    /// Two of the helper's threads post at once (the daemon's actor and the
    /// lease desk's) while two bridges take (calls of one session at once):
    /// every notice comes out once. Before 2026-12-01 a post read the file and
    /// wrote it anew, and `tool/notice_model` found both ways that breaks: a
    /// take between the read and the write brought what it took back, and two
    /// posts at once kept only one of them.
    func testNoticesPostedAndTakenAtOnceComeOutOnceEach() throws {
        let box = self.box
        let shared = TakenNotices()
        let perPoster = 400
        let posters = DispatchGroup()
        for poster in 0..<2 {
            DispatchQueue.global().async(group: posters) {
                for k in 0..<perPoster {
                    try? box.post("p\(poster)-\(k)", vendor: .claude, sessionID: "alice")
                }
            }
        }
        let takers = DispatchGroup()
        for _ in 0..<2 {
            DispatchQueue.global().async(group: takers) {
                while true {
                    let over = shared.postersDone
                    if let text = box.take(vendor: .claude, sessionID: "alice") {
                        shared.add(text.components(separatedBy: "\n\n"))
                    } else if over {
                        return
                    }
                }
            }
        }
        posters.wait()
        shared.postersDone = true
        takers.wait()
        let expected = (0..<2).flatMap { poster in (0..<perPoster).map { "p\(poster)-\($0)" } }
        let taken = shared.all
        XCTAssertEqual(taken.count, expected.count, "taken \(taken.count), posted \(expected.count)")
        let lost = Set(expected).subtracting(taken)
        XCTAssertTrue(lost.isEmpty, "lost \(lost.count), such as \(lost.sorted().prefix(3))")
    }

    func testNoBoxIsNoNotice() {
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }
}

/// What the takers of a test took, shared between their threads.
private final class TakenNotices: @unchecked Sendable {
    private let lock = NSLock()
    private var taken: [String] = []
    private var done = false

    var postersDone: Bool {
        get { lock.withLock { done } }
        set { lock.withLock { done = newValue } }
    }

    var all: [String] { lock.withLock { taken } }

    func add(_ notices: [String]) {
        lock.withLock { taken.append(contentsOf: notices) }
    }
}

// Notices that wake a session asleep (task 277).
extension LeaseNoticeBoxTests {
    /// A waking notice names its item in its name: the box lists it among
    /// the session's wakes, and reads and takes it by its words as any
    /// other, a process's one too.
    func testAWakingNoticeIsReadByItsWords() throws {
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        try box.post("first", vendor: .claude, sessionID: "alice", wake: 7)
        try box.post("second", vendor: .claude, sessionID: "alice")
        try box.post("third", vendor: .claude, sessionID: "alice", process: process, wake: 0)

        let wakes = box.wakes(vendor: .claude, sessionID: "alice")
        XCTAssertEqual(wakes.map(\.item), [7, 0])
        XCTAssertTrue(wakes[0].posted > 0 && wakes[0].posted < wakes[1].posted)
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "bob").count, 0)
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "first\n\nsecond\n\nthird")
        let other = NoticeReader(ancestors: [ProcessIdentity(pid: 20, startTime: 2, uid: 501)]) { _ in true }
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice", reader: other), "first\n\nsecond")
        let own = NoticeReader(ancestors: [process]) { _ in true }
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "alice", reader: own), "third")
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "alice").count, 0)
    }

    /// `lend` lends the notices one by one, oldest first, each by the name
    /// it had as its id, with the item each waking one is about: neither a
    /// second lender nor a bridge sees them while lent, and `finish` lets
    /// them go for good (task 277).
    func testLendSetsTheNoticesAsideTillTheyAreFinished() throws {
        try box.post("first", vendor: .claude, sessionID: "alice", wake: 3)
        try box.post("second", vendor: .claude, sessionID: "alice")
        let named = box.wakingNames(vendor: .claude, sessionID: "alice")

        let lent = box.lend(vendor: .claude, sessionID: "alice", at: 5, by: "one")

        XCTAssertEqual(lent.map(\.text), ["first", "second"])
        XCTAssertEqual(lent.map(\.wake), [3, nil])
        XCTAssertEqual(lent.first?.id, named.first)
        XCTAssertEqual(box.lend(vendor: .claude, sessionID: "alice", at: 6, by: "one").count, 0)
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
        let reader = NoticeReader(ancestors: [ProcessIdentity(pid: 10, startTime: 1, uid: 501)]) { _ in true }
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice", reader: reader))
        XCTAssertEqual(box.lent().map(\.id), lent.map(\.id))
        XCTAssertEqual(box.lent().map(\.lentAt), [5, 5])
        XCTAssertEqual(box.lent().map(\.lender), ["one", "one"])

        XCTAssertEqual(box.finish([lent[0].id, "claude-none"]), [lent[0].id])
        XCTAssertEqual(box.lent().map(\.id), [lent[1].id])
        XCTAssertNil(box.take(vendor: .claude, sessionID: "alice"))
    }

    /// A notice left for a process that is gone is the session's, whatever
    /// process it was brought back in (task 480).
    func testANoticeOfAProcessGoneIsLentToTheNextOne() throws {
        let gone = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let back = ProcessIdentity(pid: 20, startTime: 1, uid: 501)
        try box.post("sim", vendor: .claude, sessionID: "alice", process: gone)
        func lend(running: @escaping (ProcessIdentity) -> Bool) -> String? {
            box.lendNewest(
                vendor: .claude, sessionID: "alice", process: back, at: 5, by: "one", running: running
            ) { _ in true }?.text
        }
        XCTAssertNil(lend { _ in true })
        XCTAssertEqual(lend { $0 == back }, "sim")
        XCTAssertTrue(box.isLent(
            vendor: .claude, sessionID: "alice", process: back, running: { $0 == back }) { _ in true })
        box.forget(vendor: .claude, sessionID: "alice", process: back, running: { $0 == back }) { _ in true }
        XCTAssertEqual(box.lent().count, 0)

        try box.post("words", vendor: .claude, sessionID: "alice", process: gone)
        XCTAssertFalse(box.withdraw("words", vendor: .claude, sessionID: "alice", process: back))
        XCTAssertTrue(box.withdraw(
            "words", vendor: .claude, sessionID: "alice", process: back, running: { $0 == back }))
    }

    /// `lendNewest` lends the newest of the notices picked and throws the
    /// older ones away; `forget` takes the picked ones, lent or not. Neither
    /// touches another's words, session or process (task 468).
    func testTheNewestPickedIsLentAndThePickedAreForgotten() throws {
        let mine = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 20, startTime: 1, uid: 501)
        let picks = { (text: String) in text.hasPrefix("sim") }
        try box.post("sim old", vendor: .claude, sessionID: "alice", process: mine)
        try box.post("sim new", vendor: .claude, sessionID: "alice", process: mine)
        try box.post("sim theirs", vendor: .claude, sessionID: "alice", process: other)
        try box.post("phone", vendor: .claude, sessionID: "alice", process: mine)
        try box.post("sim bob's", vendor: .claude, sessionID: "bob")
        func lendNewest() -> (id: String, text: String)? {
            box.lendNewest(vendor: .claude, sessionID: "alice", process: mine, at: 5, by: "one", where: picks)
        }
        func isLent() -> Bool {
            box.isLent(vendor: .claude, sessionID: "alice", process: mine, where: picks)
        }
        XCTAssertFalse(isLent())

        let lent = try XCTUnwrap(lendNewest())

        XCTAssertEqual(lent.text, "sim new")
        XCTAssertTrue(isLent())
        XCTAssertFalse(box.isLent(vendor: .claude, sessionID: "alice", process: other, where: picks))
        XCTAssertFalse(box.isLent(vendor: .claude, sessionID: "bob", where: picks))
        XCTAssertNil(lendNewest(), "the older one is gone with it")
        XCTAssertEqual(box.lent().map(\.lentAt), [5])
        box.giveBack([lent.id])
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "sim new\n\nsim theirs\n\nphone")

        for borrowed in [false, true] {
            if borrowed {
                try box.post("sim again", vendor: .claude, sessionID: "alice", process: mine)
                XCTAssertNotNil(lendNewest())
            }
            box.forget(vendor: .claude, sessionID: "alice", process: mine, where: picks)
            XCTAssertFalse(isLent())
            XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "sim theirs\n\nphone")
        }
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "bob"), "sim bob's")
    }

    /// Given back, a lent notice is in the box as it was: its moment among
    /// the others, its waking and its process; given back by the box itself
    /// too.
    func testALentNoticeGoesBackAsItWas() throws {
        let process = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        try box.post("first", vendor: .claude, sessionID: "alice", process: process, wake: 3)
        let lent = box.lend(vendor: .claude, sessionID: "alice", at: 5, by: "one")
        try box.post("second", vendor: .claude, sessionID: "alice")

        XCTAssertEqual(box.giveBack(Set(lent.map(\.id))), [lent[0].id: lent[0].id])

        XCTAssertEqual(box.wakingNames(vendor: .claude, sessionID: "alice"), lent.map(\.id))
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "alice").map(\.item), [3])
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "first\n\nsecond")
        XCTAssertEqual(
            box.wakingNames(vendor: .claude, sessionID: "alice").first.flatMap(LeaseNoticeBox.process(ofNotice:)),
            process)

        let again = box.lend(vendor: .claude, sessionID: "alice", at: 7, by: "one")
        XCTAssertEqual(again.count, 2)
        XCTAssertEqual(box.giveBackLent { $0.lentAt < 7 }, [:])
        XCTAssertEqual(box.giveBackLent { $0.lender == "one" }.count, 2)
        XCTAssertEqual(box.read(vendor: .claude, sessionID: "alice"), "first\n\nsecond")
        XCTAssertEqual(box.lent().count, 0)
    }

    /// A notice lent while its session goes on under a new id goes along,
    /// lent still: the window names it by the id it lent it under, and the
    /// box gives it back under the new id (task 277).
    func testALentNoticeGoesOnWithItsSession() throws {
        try box.post("first", vendor: .claude, sessionID: "old", wake: 4)
        try box.post("second", vendor: .claude, sessionID: "old")
        let lent = box.lend(vendor: .claude, sessionID: "old", at: 5, by: "one")

        box.handOn(vendor: .claude, from: "old", to: "new")

        XCTAssertEqual(box.lent().count, 2)
        XCTAssertEqual(box.finish([lent[1].id]), [lent[1].id], "by the id it was lent under")
        XCTAssertEqual(box.giveBackLent { _ in true }.count, 1)
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "new").map(\.item), [4])
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "old").count, 0)
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "first")
    }

    /// A notice lent before its session went on under a new id, given back
    /// by the id it was lent under, goes into the new id's box: the one the
    /// session's calls and its grey row name (the second review of task 277,
    /// finding 1).
    func testALentNoticeGivenBackAfterAHandOverGoesToTheNewId() throws {
        try box.post("first", vendor: .claude, sessionID: "old", wake: 4)
        let lent = box.lend(vendor: .claude, sessionID: "old", at: 5, by: "one")
        box.handOn(vendor: .claude, from: "old", to: "new")

        let given = box.giveBack([lent[0].id])

        XCTAssertEqual(given.keys.sorted(), [lent[0].id])
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "new").map(\.item), [4])
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "old").count, 0)
        XCTAssertEqual(given[lent[0].id], box.wakingNames(vendor: .claude, sessionID: "new").first)
    }

    /// A waking notice handed on to a new id wakes under it.
    func testAWakingNoticeHandedOnWakesUnderTheNewId() throws {
        try box.post("first", vendor: .claude, sessionID: "old", wake: 4)

        box.handOn(vendor: .claude, from: "old", to: "new")

        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "new").map(\.item), [4])
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "new"), "first")
    }

    /// The bridge that takes a waking notice leaves a receipt of it, in the
    /// box of the session it was for, about the item it bade it read: no
    /// bridge takes the receipt, and a notice that wakes nobody leaves none
    /// (task 277).
    func testTheBridgeLeavesAReceiptOfAWakingNotice() throws {
        let name = try box.post("first", vendor: .claude, sessionID: "one", wake: 4)
        try box.post("second", vendor: .claude, sessionID: "one")
        try box.post("third", vendor: .claude, sessionID: "two", wake: 5)

        XCTAssertEqual(box.take(vendor: .claude, sessionID: "one"), "first\n\nsecond")

        let receipts = box.receipts()
        XCTAssertEqual(receipts.map(\.notice), [name])
        XCTAssertEqual(receipts.map(\.item), [4])
        XCTAssertEqual(box.receipts(vendor: .claude, sessionID: "one").map(\.notice), [name])
        XCTAssertEqual(box.receipts(vendor: .claude, sessionID: "two").count, 0)
        XCTAssertNil(box.take(vendor: .claude, sessionID: "one"), "the receipt is no notice")
        XCTAssertEqual(box.wakes(vendor: .claude, sessionID: "one").count, 0)
        XCTAssertTrue(box.discard(receipts[0]))
        XCTAssertFalse(box.discard(receipts[0]), "taken once")
        XCTAssertEqual(box.receipts().count, 0)
    }

    /// A receipt goes on with its session to a new id (`/clear`), as its
    /// notices do (task 277).
    func testAReceiptGoesOnWithItsSession() throws {
        try box.post("first", vendor: .claude, sessionID: "old", wake: 4)
        XCTAssertEqual(box.take(vendor: .claude, sessionID: "old"), "first")

        box.handOn(vendor: .claude, from: "old", to: "new")

        XCTAssertEqual(box.receipts(vendor: .claude, sessionID: "new").map(\.item), [4])
        XCTAssertEqual(box.receipts(vendor: .claude, sessionID: "old").count, 0)
    }

    /// The item of a name is read only after a notice's mark, and only as
    /// digits before the process's.
    func testTheItemOfAWakingNoticeIsReadFromItsName() {
        let name = "claude-ab12.notice-00000000000000000001-6F9619FF-8B86-D011-B42D-00C04FC964FF"
        XCTAssertNil(LeaseNoticeBox.wake(ofNotice: name))
        XCTAssertEqual(LeaseNoticeBox.wake(ofNotice: name + ".w12"), 12)
        XCTAssertEqual(LeaseNoticeBox.wake(ofNotice: name + ".w0.p10-1-501"), 0)
        XCTAssertNil(LeaseNoticeBox.wake(ofNotice: name + ".wx"))
        XCTAssertNil(LeaseNoticeBox.wake(ofNotice: "claude-ab12.w5"))
        XCTAssertEqual(LeaseNoticeBox.posted(ofNotice: name), 1)
        XCTAssertEqual(
            LeaseNoticeBox.process(ofNotice: name.replacingOccurrences(of: ".notice-", with: ".pnotice-") + ".w3.p10-1-501"),
            ProcessIdentity(pid: 10, startTime: 1, uid: 501))
    }
}

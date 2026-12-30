import Foundation
#if canImport(os)
import os
#endif
import XCTest

@testable import SaqlumeCore

final class TrackerWatchTests: XCTestCase {
    private var project = ""
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func makeWatch(_ onChange: @escaping @Sendable () -> Void) -> TrackerWatch {
        TrackerWatch(folder: project, latency: 0.1, onChange: onChange)
    }

    func testIgnoresSiblingsOutsideTracker() throws {
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeWatch { heard.fulfill() }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/other.txt", atomically: false, encoding: .utf8)
        try fm.createDirectory(atPath: project + "/.saqlume-old", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume-old/b.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1.5)
    }

    /// The tracker's own git is the desk's: its commits would wake a
    /// rescan for each attempt they make. Checked on the filter, as FSEvents
    /// names the paths: a watch that must stay silent failed under load on
    /// an event from before it listened, told late (tasks 178 and 180).
    func testIgnoresTheTrackersOwnGit() {
        let root = testTemporaryRoot + "/df-project"
        for path in [
            "/.saqlume/.git/index.lock",
            "/.saqlume/.git/objects/ab/cdef",
            "/other.txt",
            "/.saqlume-old/b.md",
            "",
        ] {
            XCTAssertFalse(TrackerWatch.heard([root + path], in: root), path)
        }
        for path in ["/.saqlume", "/.saqlume/notes/a.md", "/.saqlume/tracker", "/.saqlume/tracker/a.md", "/.saqlume/.git", "/.saqlume/tracker/186-x/task.md"] {
            XCTAssertTrue(TrackerWatch.heard([root + path], in: root), path)
        }
        XCTAssertTrue(
            TrackerWatch.heard([root + "/.saqlume/.git/HEAD", root + "/.saqlume/tracker/a.md"], in: root),
            "one path of the tracker among git's")
    }

    func testStopSilences() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "no change after stop")
        heard.isInverted = true
        // FSEvents may still deliver what happened just before `start`; only
        // a call after `stop` returned counts.
        let afterStop = OSAllocatedUnfairLock(initialState: false)
        let watch = makeWatch { if afterStop.withLock({ $0 }) { heard.fulfill() } }
        startAfterTheFileClockTicks(watch)
        watch.waitUntilStarted()
        watch.stop()
        afterStop.withLock { $0 = true }
        watch.stop()
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1)
    }

    func testStopBeforeStartIsHarmless() {
        let watch = makeWatch {}
        watch.stop()
        watch.stop()
    }

    // MARK: - The backstop, as if macOS lost every event (task 210)

    /// A watch that hears no event of the system's and looks often.
    private func makeBlind(_ onChange: @escaping @Sendable () -> Void) -> TrackerWatch {
        TrackerWatch(folder: project, events: false, every: 0.1, onChange: onChange)
    }

    func testTheBackstopHearsAFileWrittenInside() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        heard.assertForOverFulfill = false
        let watch = makeBlind { heard.fulfill() }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 10)
    }

    func testTheBackstopHearsTheFolderAppearingAFileWrittenAndItGoing() throws {
        let appeared = expectation(description: "appeared")
        let written = expectation(description: "written")
        let gone = expectation(description: "gone")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = makeBlind {
            switch calls.withLock({ $0 += 1; return $0 }) {
            case 1: appeared.fulfill()
            case 2: written.fulfill()
            case 3: gone.fulfill()
            default: break
            }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        wait(for: [appeared], timeout: 10)
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [written], timeout: 10)
        try fm.removeItem(atPath: project + "/.saqlume/tracker/a.md")
        wait(for: [gone], timeout: 10)
    }

    func testTheBackstopIgnoresTheTrackersOwnGit() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/.git", withIntermediateDirectories: true)
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeBlind { heard.fulfill() }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.saqlume/.git/index", atomically: false, encoding: .utf8)
        try "x".write(toFile: project + "/other.txt", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1)
    }

    func testTheBackstopTellsAChangeOnce() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = makeBlind {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { heard.fulfill() }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// An event that comes after the look told its change calls nothing;
    /// one of a change the look has not seen calls `onChange`.
    func testAnEventOfAChangeTheLookToldCallsNothing() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = makeBlind {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { heard.fulfill() }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        let file = project + "/.saqlume/tracker/a.md"
        try "x".write(toFile: file, atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 10)
        let real = watch.realRoot + "/.saqlume/tracker/a.md"
        watch.hear([real])
        watch.hear([real, real])
        XCTAssertEqual(calls.withLock { $0 }, 1, "the look told it already, each event of it")
        watch.stop()
        let again = TrackerWatch(folder: project, events: false, every: 60) {
            calls.withLock { $0 += 1 }
        }
        startAfterTheFileClockTicks(again)
        defer { again.stop() }
        again.waitUntilStarted()
        try "yy".write(toFile: file, atomically: false, encoding: .utf8)
        again.hear([real])
        XCTAssertEqual(calls.withLock { $0 }, 2, "a change no look has seen")
    }

    /// An event of a change made before the first look, after the owner
    /// read the tracker, calls `onChange` (codex review of task 210, round 1).
    func testAnEventOfAChangeTheFirstLookFoundCallsOnChange() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let file = project + "/.saqlume/tracker/a.md"
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 60) {
            calls.withLock { $0 += 1 }
        }
        try "x".write(toFile: file, atomically: false, encoding: .utf8)
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        watch.hear([watch.realRoot + "/.saqlume/tracker/a.md"])
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }

    /// An event of a task's folder renamed brings what is under it up to
    /// date, so that the looks after tell nothing more.
    func testAnEventOfAFolderRenamedTellsItsFilesOnce() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            calls.withLock { $0 += 1 }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        let real = watch.realRoot + "/.saqlume/tracker"
        // Renamed and told on the queue, before a look can see it.
        try watch.onQueue {
            try self.fm.moveItem(atPath: self.project + "/.saqlume/tracker/1-a", toPath: self.project + "/.saqlume/tracker/1-b")
            watch.handleForTests([real + "/1-a", real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 1)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// The desk's temporary files and the Finder's are no change of the
    /// tracker's to a look: the scan does not read them.
    func testTheBackstopPassesOverHiddenAndAtomicWriteFiles() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker/1-a", withIntermediateDirectories: true)
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeBlind { heard.fulfill() }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        for name in [".task.md.tmp-0000abcd", ".DS_Store", "task.md.sb-0123abcd-AbCdEf"] {
            try "x".write(toFile: project + "/.saqlume/tracker/1-a/" + name, atomically: false, encoding: .utf8)
        }
        try fm.createDirectory(atPath: project + "/.saqlume/tracker/.hidden", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/.hidden/b.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1)
    }

    /// The look keeps what the scan reads: a task's files and folders, a
    /// folder by an atomic write's shape among them, and beside the tracker
    /// the routines, `queues.json`, a file of the owner's and `.git` itself.
    func testTheLookKeepsWhatTheScanReads() throws {
        let home = project + "/.saqlume"
        for folder in ["tracker/1-a", "tracker/1-a/notes.sb-0123abcd-AbCdEf", "routines/mail", ".git/objects", ".hidden"] {
            try fm.createDirectory(atPath: home + "/" + folder, withIntermediateDirectories: true)
        }
        for file in [
            "tracker/1-a/task.md", "tracker/1-a/.task.md.tmp-0000abcd", "tracker/1-a/.DS_Store",
            "tracker/1-a/task.md.sb-0123abcd-AbCdEf", ".git/HEAD", ".hidden/b.md", "tracker/.last-number",
            "tracker/1-a/.last-number", "routines/mail/routine.md", "queues.json", "draft.txt",
        ] {
            try "x".write(toFile: home + "/" + file, atomically: false, encoding: .utf8)
        }
        let kept = Set(TrackerWatch.look(project).keys.map { String($0.dropFirst(home.count)) })
        XCTAssertEqual(
            kept,
            [
                "", "/.git", "/tracker", "/tracker/.last-number", "/tracker/1-a", "/tracker/1-a/task.md",
                "/tracker/1-a/notes.sb-0123abcd-AbCdEf", "/routines", "/routines/mail", "/routines/mail/routine.md",
                "/queues.json", "/draft.txt",
            ])
    }

    /// A file of the owner's, or `queues.json`, is told apart: no scan reads
    /// it. The tracker's, a routine's and git's own are not (task 616).
    func testAFileOutsideTheTrackerIsToldAsForeign() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: project + "/.saqlume/routines/mail", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: project + "/.saqlume/notes", withIntermediateDirectories: true)
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let watch = TrackerWatch(
            folder: project, events: false, every: 60, onForeign: { calls.withLock { $0.append("foreign") } }
        ) { calls.withLock { $0.append("change") } }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        calls.withLock { $0 = [] }
        for (path, told) in [
            ("tracker/a.md", "change"), ("routines/mail/routine.md", "change"), ("queues.json", "foreign"),
            ("notes/a.md", "foreign"), ("tracker-old.md", "foreign"),
        ] {
            try "x".write(toFile: project + "/.saqlume/" + path, atomically: false, encoding: .utf8)
            watch.hear([watch.realRoot + "/.saqlume/" + path])
            XCTAssertEqual(calls.withLock { $0 }, [told], path)
            calls.withLock { $0 = [] }
        }
        // By a look alone too, the event lost.
        XCTAssertTrue(TrackerWatch.isForeign("/p/.saqlume/x", home: "/p/.saqlume"))
        XCTAssertFalse(TrackerWatch.isForeign("/p/.saqlume", home: "/p/.saqlume"))
        XCTAssertFalse(TrackerWatch.isForeign("/p/.saqlume/.git", home: "/p/.saqlume"))
    }

    /// A task's folder renamed and told by the look, then a file under it
    /// changed: the late events of the folder's two names tell that change
    /// (codex review of task 210, round 2).
    func testALateEventOfAFolderTellsAChangeUnderIt() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let renamed = expectation(description: "renamed")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { renamed.fulfill() }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.moveItem(atPath: project + "/.saqlume/tracker/1-a", toPath: project + "/.saqlume/tracker/1-b")
        wait(for: [renamed], timeout: 10)
        let real = watch.realRoot + "/.saqlume/tracker"
        try watch.onQueue {
            try "changed".write(toFile: self.project + "/.saqlume/tracker/1-b/task.md", atomically: false, encoding: .utf8)
            watch.handleForTests([real + "/1-a", real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 2)
    }

    /// A rename told by the new name's event alone is told once: the looks
    /// after find nothing more.
    func testAnEventOfTheNewNameAloneTellsARenameOnce() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            calls.withLock { $0 += 1 }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        let real = watch.realRoot + "/.saqlume/tracker"
        try watch.onQueue {
            try self.fm.moveItem(atPath: self.project + "/.saqlume/tracker/1-a", toPath: self.project + "/.saqlume/tracker/1-b")
            watch.handleForTests([real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 1)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// What the look told is not told again for `toldFor`, and then is:
    /// what is kept of the changes told stays bounded.
    func testAChangeToldIsForgottenAfterItsTime() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        let told = expectation(description: "told")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1, toldFor: 0.3) {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { told.fulfill() }
        }
        startAfterTheFileClockTicks(watch)
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [told], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        watch.hear([watch.realRoot + "/.saqlume/tracker/a.md"])
        XCTAssertEqual(calls.withLock { $0 }, 2)
    }

    /// The first look calls `onChange` for what changed after `start`: the
    /// owner may have read the tracker before (codex review of task 210,
    /// round 2). What changed before does not call it.
    func testTheFirstLookTellsWhatChangedSinceStart() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/old.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let quiet = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        startAfterTheFileClockTicks(quiet)
        quiet.waitUntilStarted()
        quiet.stop()
        XCTAssertEqual(calls.withLock { $0 }, 0, "nothing changed since start")
        let watch = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        defer { watch.stop() }
        try watch.onQueue {
            startAfterTheFileClockTicks(watch)
            try "x".write(toFile: self.project + "/.saqlume/tracker/new.md", atomically: false, encoding: .utf8)
        }
        watch.waitUntilStarted()
        XCTAssertEqual(calls.withLock { $0 }, 1)
        watch.hear([watch.realRoot + "/.saqlume/tracker/new.md"])
        XCTAssertEqual(calls.withLock { $0 }, 1, "the first look told it, its late event calls nothing")
    }

    /// The tracker gone between the owner's read and the first look calls
    /// `onChange` (codex review of task 210, round 3).
    func testTheFirstLookTellsTheTrackerGoneSinceStart() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        defer { watch.stop() }
        try watch.onQueue {
            startAfterTheFileClockTicks(watch)
            try self.fm.removeItem(atPath: self.project + "/.saqlume/tracker")
        }
        watch.waitUntilStarted()
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }

    /// A stopped watch is let go of at once, not at its next look.
    func testAStoppedWatchIsLetGoOf() {
        weak var gone: TrackerWatch?
        autoreleasepool {
            let watch = TrackerWatch(folder: project, events: false, every: 60) {}
            gone = watch
            startAfterTheFileClockTicks(watch)
            watch.waitUntilStarted()
            watch.stop()
            watch.waitUntilStarted()
        }
        XCTAssertNil(gone)
    }

    func testTheBackstopWaitsAHundredTimesItsShortestRecentLook() {
        XCTAssertEqual(TrackerWatch.backstopDelay(looks: [0.001], floor: 2), 2)
        XCTAssertEqual(TrackerWatch.backstopDelay(looks: [0.05], floor: 2), 5, accuracy: 1e-9)
        // One look kept waiting by a loaded machine does not stretch the wait.
        XCTAssertEqual(TrackerWatch.backstopDelay(looks: [0.06, 0.05, 1.5], floor: 2), 5, accuracy: 1e-9)
    }
}

/// Starts `watch` a tick of the file clock after what the case wrote: a
/// change in the start's own tick counts as after it (`fileClockNow`), and
/// the case's own writing would be told as news.
private func startAfterTheFileClockTicks(_ watch: TrackerWatch) {
    waitForTheFileClockToTick()
    watch.start()
}

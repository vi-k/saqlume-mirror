import Foundation
import os
import XCTest

@testable import SaqlumeCore

final class TrackerWatchTests: XCTestCase {
    private var project = ""
    private let fm = FileManager.default

    override func setUp() {
        super.setUp()
        project = "/private/tmp/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try? fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(atPath: project)
        super.tearDown()
    }

    private func makeWatch(_ onChange: @escaping @Sendable () -> Void) -> TrackerWatch {
        TrackerWatch(folder: project, latency: 0.1, onChange: onChange)
    }

    /// How long a case waits for an event it expects: beside other
    /// sessions' builds `fseventsd` told one more than ten seconds late
    /// (tasks 178 and 180). A case that hears it waits no longer.
    private let heardWithin: TimeInterval = 30

    func testHearsAFileWrittenInside() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        heard.assertForOverFulfill = false
        // Events from before `start` must not satisfy the test: only the
        // write after the barrier counts.
        let armed = OSAllocatedUnfairLock(initialState: false)
        let watch = makeWatch { if armed.withLock({ $0 }) { heard.fulfill() } }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        armed.withLock { $0 = true }
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: heardWithin)
    }

    func testHearsTheFolderAppearing() throws {
        let heard = expectation(description: "change")
        heard.assertForOverFulfill = false
        let watch = makeWatch { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        wait(for: [heard], timeout: heardWithin)
    }

    func testIgnoresSiblingsOutsideTracker() throws {
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeWatch { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/other.txt", atomically: false, encoding: .utf8)
        try fm.createDirectory(atPath: project + "/.tracker-old", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker-old/b.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1.5)
    }

    /// The tracker's own git is the desk's: its commits would wake a
    /// rescan for each attempt they make. Checked on the filter, as FSEvents
    /// names the paths: a watch that must stay silent failed under load on
    /// an event from before it listened, told late (tasks 178 and 180).
    func testIgnoresTheTrackersOwnGit() {
        let root = "/private/tmp/df-project"
        for path in [
            "/.tracker/.git/index.lock",
            "/.tracker/.git/objects/ab/cdef",
            "/other.txt",
            "/.tracker-old/b.md",
            "",
        ] {
            XCTAssertFalse(TrackerWatch.heard([root + path], in: root), path)
        }
        for path in ["/.tracker", "/.tracker/a.md", "/.tracker/.git", "/.tracker/186-x/task.md"] {
            XCTAssertTrue(TrackerWatch.heard([root + path], in: root), path)
        }
        XCTAssertTrue(
            TrackerWatch.heard([root + "/.tracker/.git/HEAD", root + "/.tracker/a.md"], in: root),
            "one path of the tracker among git's")
    }

    func testStopSilences() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "no change after stop")
        heard.isInverted = true
        // FSEvents may still deliver what happened just before `start`; only
        // a call after `stop` returned counts.
        let afterStop = OSAllocatedUnfairLock(initialState: false)
        let watch = makeWatch { if afterStop.withLock({ $0 }) { heard.fulfill() } }
        watch.start()
        watch.waitUntilStarted()
        watch.stop()
        afterStop.withLock { $0 = true }
        watch.stop()
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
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
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        heard.assertForOverFulfill = false
        let watch = makeBlind { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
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
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        wait(for: [appeared], timeout: 10)
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [written], timeout: 10)
        try fm.removeItem(atPath: project + "/.tracker/a.md")
        wait(for: [gone], timeout: 10)
    }

    func testTheBackstopIgnoresTheTrackersOwnGit() throws {
        try fm.createDirectory(atPath: project + "/.tracker/.git", withIntermediateDirectories: true)
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeBlind { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.tracker/.git/index", atomically: false, encoding: .utf8)
        try "x".write(toFile: project + "/other.txt", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1)
    }

    func testTheBackstopTellsAChangeOnce() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = makeBlind {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { heard.fulfill() }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// An event that comes after the look told its change calls nothing;
    /// one of a change the look has not seen calls `onChange`.
    func testAnEventOfAChangeTheLookToldCallsNothing() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let heard = expectation(description: "change")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = makeBlind {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { heard.fulfill() }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        let file = project + "/.tracker/a.md"
        try "x".write(toFile: file, atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 10)
        let real = watch.realRoot + "/.tracker/a.md"
        watch.hear([real])
        watch.hear([real, real])
        XCTAssertEqual(calls.withLock { $0 }, 1, "the look told it already, each event of it")
        watch.stop()
        let again = TrackerWatch(folder: project, events: false, every: 60) {
            calls.withLock { $0 += 1 }
        }
        again.start()
        defer { again.stop() }
        again.waitUntilStarted()
        try "yy".write(toFile: file, atomically: false, encoding: .utf8)
        again.hear([real])
        XCTAssertEqual(calls.withLock { $0 }, 2, "a change no look has seen")
    }

    /// An event of a change made before the first look, after the owner
    /// read the tracker, calls `onChange` (codex review of task 210, round 1).
    func testAnEventOfAChangeTheFirstLookFoundCallsOnChange() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let file = project + "/.tracker/a.md"
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 60) {
            calls.withLock { $0 += 1 }
        }
        try "x".write(toFile: file, atomically: false, encoding: .utf8)
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        watch.hear([watch.realRoot + "/.tracker/a.md"])
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }

    /// An event of a task's folder renamed brings what is under it up to
    /// date, so that the looks after tell nothing more.
    func testAnEventOfAFolderRenamedTellsItsFilesOnce() throws {
        try fm.createDirectory(atPath: project + "/.tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            calls.withLock { $0 += 1 }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        let real = watch.realRoot + "/.tracker"
        // Renamed and told on the queue, before a look can see it.
        try watch.onQueue {
            try self.fm.moveItem(atPath: self.project + "/.tracker/1-a", toPath: self.project + "/.tracker/1-b")
            watch.handleForTests([real + "/1-a", real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 1)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// The desk's temporary files and the Finder's are no change of the
    /// tracker's to a look: the scan does not read them.
    func testTheBackstopPassesOverHiddenAndAtomicWriteFiles() throws {
        try fm.createDirectory(atPath: project + "/.tracker/1-a", withIntermediateDirectories: true)
        let heard = expectation(description: "no change")
        heard.isInverted = true
        let watch = makeBlind { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        for name in [".task.md.tmp-0000abcd", ".DS_Store", "task.md.sb-0123abcd-AbCdEf"] {
            try "x".write(toFile: project + "/.tracker/1-a/" + name, atomically: false, encoding: .utf8)
        }
        try fm.createDirectory(atPath: project + "/.tracker/.hidden", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/.hidden/b.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: 1)
    }

    /// The look keeps what the scan reads: a task's files and folders, a
    /// folder by an atomic write's shape among them, `.git` itself.
    func testTheLookKeepsWhatTheScanReads() throws {
        let tracker = project + "/.tracker"
        for folder in ["1-a", "1-a/notes.sb-0123abcd-AbCdEf", ".git/objects", ".hidden"] {
            try fm.createDirectory(atPath: tracker + "/" + folder, withIntermediateDirectories: true)
        }
        for file in [
            "1-a/task.md", "1-a/.task.md.tmp-0000abcd", "1-a/.DS_Store", "1-a/task.md.sb-0123abcd-AbCdEf",
            ".git/HEAD", ".hidden/b.md", ".last-number", "1-a/.last-number",
        ] {
            try "x".write(toFile: tracker + "/" + file, atomically: false, encoding: .utf8)
        }
        let kept = Set(TrackerWatch.look(project).keys.map { String($0.dropFirst(tracker.count)) })
        XCTAssertEqual(
            kept, ["", "/1-a", "/1-a/task.md", "/1-a/notes.sb-0123abcd-AbCdEf", "/.git", "/.last-number"])
    }

    /// A task's folder renamed and told by the look, then a file under it
    /// changed: the late events of the folder's two names tell that change
    /// (codex review of task 210, round 2).
    func testALateEventOfAFolderTellsAChangeUnderIt() throws {
        try fm.createDirectory(atPath: project + "/.tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let renamed = expectation(description: "renamed")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { renamed.fulfill() }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.moveItem(atPath: project + "/.tracker/1-a", toPath: project + "/.tracker/1-b")
        wait(for: [renamed], timeout: 10)
        let real = watch.realRoot + "/.tracker"
        try watch.onQueue {
            try "changed".write(toFile: self.project + "/.tracker/1-b/task.md", atomically: false, encoding: .utf8)
            watch.handleForTests([real + "/1-a", real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 2)
    }

    /// A rename told by the new name's event alone is told once: the looks
    /// after find nothing more.
    func testAnEventOfTheNewNameAloneTellsARenameOnce() throws {
        try fm.createDirectory(atPath: project + "/.tracker/1-a", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/1-a/task.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1) {
            calls.withLock { $0 += 1 }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        let real = watch.realRoot + "/.tracker"
        try watch.onQueue {
            try self.fm.moveItem(atPath: self.project + "/.tracker/1-a", toPath: self.project + "/.tracker/1-b")
            watch.handleForTests([real + "/1-b"])
        }
        XCTAssertEqual(calls.withLock { $0 }, 1)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(calls.withLock { $0 }, 1, "ten looks more tell nothing new")
    }

    /// What the look told is not told again for `toldFor`, and then is:
    /// what is kept of the changes told stays bounded.
    func testAChangeToldIsForgottenAfterItsTime() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        let told = expectation(description: "told")
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 0.1, toldFor: 0.3) {
            if calls.withLock({ $0 += 1; return $0 }) == 1 { told.fulfill() }
        }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [told], timeout: 10)
        Thread.sleep(forTimeInterval: 1)
        watch.hear([watch.realRoot + "/.tracker/a.md"])
        XCTAssertEqual(calls.withLock { $0 }, 2)
    }

    /// The first look calls `onChange` for what changed after `start`: the
    /// owner may have read the tracker before (codex review of task 210,
    /// round 2). What changed before does not call it.
    func testTheFirstLookTellsWhatChangedSinceStart() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/old.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let quiet = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        quiet.start()
        quiet.waitUntilStarted()
        quiet.stop()
        XCTAssertEqual(calls.withLock { $0 }, 0, "nothing changed since start")
        let watch = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        defer { watch.stop() }
        try watch.onQueue {
            watch.start()
            try "x".write(toFile: self.project + "/.tracker/new.md", atomically: false, encoding: .utf8)
        }
        watch.waitUntilStarted()
        XCTAssertEqual(calls.withLock { $0 }, 1)
        watch.hear([watch.realRoot + "/.tracker/new.md"])
        XCTAssertEqual(calls.withLock { $0 }, 1, "the first look told it, its late event calls nothing")
    }

    /// The tracker gone between the owner's read and the first look calls
    /// `onChange` (codex review of task 210, round 3).
    func testTheFirstLookTellsTheTrackerGoneSinceStart() throws {
        try fm.createDirectory(atPath: project + "/.tracker", withIntermediateDirectories: true)
        try "x".write(toFile: project + "/.tracker/a.md", atomically: false, encoding: .utf8)
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let watch = TrackerWatch(folder: project, events: false, every: 60) { calls.withLock { $0 += 1 } }
        defer { watch.stop() }
        try watch.onQueue {
            watch.start()
            try self.fm.removeItem(atPath: self.project + "/.tracker")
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
            watch.start()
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

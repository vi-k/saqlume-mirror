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
}

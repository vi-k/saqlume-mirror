import Foundation
#if canImport(os)
import os
#endif
import XCTest

@testable import SaqlumeCore

/// A tracker's watch hearing macOS's own folder events. Their own class:
/// `scripts/swift_test_shards.sh` runs it alone, after the shards, with
/// nothing of the suite's own waiting on `fseventsd` beside it (task 253).
/// The watch looks every two seconds too, as the helper's does. The rest of
/// the watch is TrackerWatchTests.
final class TrackerWatchEventsTests: XCTestCase {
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

    /// How long a case waits for an event it expects: beside other
    /// sessions' builds `fseventsd` told one more than ten seconds late
    /// (tasks 178 and 180). A case that hears it waits no longer.
    private let heardWithin: TimeInterval = 30

    func testHearsAFileWrittenInside() throws {
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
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
        try "x".write(toFile: project + "/.saqlume/tracker/a.md", atomically: false, encoding: .utf8)
        wait(for: [heard], timeout: heardWithin)
    }

    func testHearsTheFolderAppearing() throws {
        let heard = expectation(description: "change")
        heard.assertForOverFulfill = false
        let watch = makeWatch { heard.fulfill() }
        watch.start()
        defer { watch.stop() }
        watch.waitUntilStarted()
        try fm.createDirectory(atPath: project + "/.saqlume/tracker", withIntermediateDirectories: true)
        wait(for: [heard], timeout: heardWithin)
    }
}

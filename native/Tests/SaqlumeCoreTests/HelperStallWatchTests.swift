import Foundation
import XCTest
@testable import SaqlumeCore

/// The watch that samples the helper's threads when its actor stops
/// answering: when it samples, how often, what it says, and that it lets the
/// helper shut down in the middle of a stall.
final class HelperStallWatchTests: XCTestCase {
    private let quick = HelperStallWatch.Timing(interval: 0.01, patience: 0.2, rest: 600)

    func testAnAnsweringHelperIsNeitherSampledNorLogged() {
        let heard = Heard()
        let watch = HelperStallWatch(
            timing: quick, probe: {}, sample: { heard.sampled(); return "sampled" }, note: heard.note
        )

        watch.start()
        Thread.sleep(forTimeInterval: 0.5)
        watch.stop()

        XCTAssertEqual(heard.samples, 0)
        XCTAssertEqual(heard.lines, [])
    }

    /// A probe that does not come back is sampled once, said with what the
    /// sample said, and said again when it comes back.
    func testAStallIsSampledAndItsEndIsSaid() throws {
        let heard = Heard()
        let gate = Gate()
        let watch = HelperStallWatch(
            timing: quick,
            probe: { await gate.pass() },
            sample: { heard.sampled(); return "threads sampled to stalls/x" },
            note: heard.note
        )

        watch.start()
        try heard.waitFor(lines: 1)
        gate.open()
        try heard.waitFor(lines: 2)
        watch.stop()

        XCTAssertEqual(heard.samples, 1)
        XCTAssertEqual(heard.lines.first, "the helper did not answer its own probe in 0 s; threads sampled to stalls/x")
        XCTAssertTrue(heard.lines[1].hasPrefix("the helper answered its probe again after "))
    }

    /// A stall that comes back within `rest` is said, not sampled again.
    func testASecondStallSoonAfterIsNotSampledAgain() throws {
        let heard = Heard()
        let gate = Gate()
        let watch = HelperStallWatch(
            timing: quick,
            probe: { await gate.pass() },
            sample: { heard.sampled(); return "sampled" },
            note: heard.note
        )

        watch.start()
        try heard.waitFor(lines: 1)
        gate.open()
        try heard.waitFor(lines: 2)
        gate.close()
        try heard.waitFor(lines: 3)
        gate.open()
        watch.stop()

        XCTAssertEqual(heard.samples, 1)
        XCTAssertTrue(heard.lines[2].contains("not sampled again"), heard.lines[2])
    }

    /// Shutting down in the middle of a stall is not held by it.
    func testStopDoesNotWaitForAStall() throws {
        let heard = Heard()
        let gate = Gate()
        let watch = HelperStallWatch(
            timing: quick, probe: { await gate.pass() }, sample: { "sampled" }, note: heard.note
        )

        watch.start()
        try heard.waitFor(lines: 1)
        let started = Date()
        watch.stop()

        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        gate.open()
    }

    func testStopOfAWatchNeverStartedReturns() {
        HelperStallWatch(timing: quick, probe: {}, sample: { "" }, note: { _ in }).stop()
    }

    // MARK: - The sampler

    func testASampleIsWrittenAndTheOldestPastTheKeepAreRemoved() throws {
        let folder = try temporaryFolder()
        let tool = try script(folder, #"echo sampled > "$5""#)
        let stalls = folder.appendingPathComponent("stalls")
        try FileManager.default.createDirectory(at: stalls, withIntermediateDirectories: true)
        for day in 10...15 {
            FileManager.default.createFile(
                atPath: stalls.appendingPathComponent("2026-11-\(day)-120000-helper-stall.txt").path,
                contents: Data()
            )
        }
        FileManager.default.createFile(atPath: stalls.appendingPathComponent("other.txt").path, contents: Data())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sampler = ThreadSampler(directory: stalls, keep: 3, executable: tool, now: { now })

        let said = sampler.sample(pid: 1)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = formatter.string(from: now) + "-helper-stall.txt"
        XCTAssertEqual(said, "threads sampled to stalls/\(name)")
        let left = try FileManager.default.contentsOfDirectory(atPath: stalls.path).sorted()
        XCTAssertEqual(left, [
            "2026-11-14-120000-helper-stall.txt", "2026-11-15-120000-helper-stall.txt", name, "other.txt",
        ].sorted())
        XCTAssertEqual(
            try String(contentsOf: stalls.appendingPathComponent(name), encoding: .utf8), "sampled\n"
        )
    }

    /// A `sample` that refuses: the answer says what it said instead of a
    /// path.
    func testARefusedSampleSaysWhy() throws {
        let folder = try temporaryFolder()
        let tool = try script(folder, "echo 'cannot examine process' >&2; exit 1")

        let said = ThreadSampler(directory: folder.appendingPathComponent("stalls"), executable: tool)
            .sample(pid: 1)

        XCTAssertEqual(said, "no sample: sample exited 1: cannot examine process")
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("stall-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A stand-in for `/usr/bin/sample`, called the same way: pid, seconds,
    /// `-mayDie`, `-file`, path.
    private func script(_ folder: URL, _ body: String) throws -> URL {
        let url = folder.appendingPathComponent("sample.sh")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }
}

/// What the watch said and how often it sampled.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var said: [String] = []
    private var count = 0

    var lines: [String] { lock.withLock { said } }
    var samples: Int { lock.withLock { count } }

    func sampled() { lock.withLock { count += 1 } }

    var note: @Sendable (String) -> Void {
        { [self] line in lock.withLock { said.append(line) } }
    }

    func waitFor(lines wanted: Int, within seconds: TimeInterval = 5) throws {
        let end = Date().addingTimeInterval(seconds)
        while lines.count < wanted {
            guard Date() < end else {
                throw Unheard(wanted: wanted, heard: lines)
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

/// The helper's actor as the probe meets it: passed at once while open, held
/// while closed.
private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var closed = true
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        await withCheckedContinuation { continuation in
            let now = lock.withLock {
                guard closed else { return true }
                waiting.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
    }

    func open() {
        let released = lock.withLock {
            closed = false
            defer { waiting = [] }
            return waiting
        }
        released.forEach { $0.resume() }
    }

    func close() {
        lock.withLock { closed = true }
    }
}

/// The watch said fewer lines than a case waited for.
private struct Unheard: Error {
    let wanted: Int
    let heard: [String]
}

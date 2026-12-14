import Foundation
import XCTest
@testable import SaqlumeCore

final class SpawnedProcessTests: XCTestCase {
    private var folder: String!

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "spawned-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    private func spawn(_ script: String, log: String) -> pid_t? {
        let descriptor = open(log, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        defer { close(descriptor) }
        return SpawnedProcess.spawn(
            "/bin/sh", ["-c", script], folder: folder, environment: ["PATH": "/usr/bin:/bin"],
            output: descriptor, errors: descriptor)
    }

    func testWritesItsOutputToTheFileAndRunsInTheFolder() throws {
        let log = folder + "/out.log"
        let pid = try XCTUnwrap(spawn("pwd; echo oops >&2; exit 3", log: log))
        XCTAssertEqual(SpawnedProcess.wait(pid), 3)
        let said = try String(contentsOfFile: log, encoding: .utf8)
        let real = try XCTUnwrap(realpath(folder, nil).map { String(cString: $0) })
        XCTAssertEqual(said, real + "\noops\n")
    }

    func testRunsInAGroupOfItsOwn() throws {
        let pid = try XCTUnwrap(spawn("sleep 5", log: folder + "/out.log"))
        defer { killpg(pid, SIGKILL); _ = SpawnedProcess.wait(pid) }
        XCTAssertEqual(getpgid(pid), pid)
        XCTAssertNotEqual(getpgid(pid), getpgrp())
    }

    func testKillingTheGroupReachesWhatItStarted() throws {
        let pidFile = folder + "/grandchild"
        let pid = try XCTUnwrap(spawn("sleep 30 & echo $! > \(pidFile); wait", log: folder + "/out.log"))
        var grandchild: pid_t = 0
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: pidFile, encoding: .utf8),
                let read = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                grandchild = read
                break
            }
            usleep(20_000)
        }
        XCTAssertGreaterThan(grandchild, 0)
        XCTAssertNil(SpawnedProcess.ended(pid), "it runs")
        XCTAssertEqual(killpg(pid, SIGTERM), 0)
        XCTAssertEqual(SpawnedProcess.wait(pid), 128 + SIGTERM)
        // The grandchild is not ours to reap: it goes to launchd once dead.
        var gone = false
        for _ in 0..<100 {
            if kill(grandchild, 0) != 0 { gone = true; break }
            usleep(20_000)
        }
        XCTAssertTrue(gone, "the grandchild outlived the group's kill")
    }

    func testAToolThatIsNotThereDoesNotStart() {
        let descriptor = open("/dev/null", O_WRONLY)
        defer { close(descriptor) }
        let pid = SpawnedProcess.spawn(
            "/no/such/tool", [], folder: folder, environment: [:], output: descriptor,
            errors: descriptor)
        XCTAssertNil(pid)
    }
}

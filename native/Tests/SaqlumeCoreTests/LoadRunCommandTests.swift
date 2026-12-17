#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// How `saqlume-run` wakes the tree it stood with (task 152).
final class LoadRunCommandTests: XCTestCase {
    /// The table of the whole machine failed once, as one process of it
    /// going away mid-read fails it under load: the stopped step is still
    /// woken, not left to stand for good.
    func testATableThatFailsOnceStillWakesTheStoppedStep() throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "sleep 30 & wait"]
        try shell.run()
        defer {
            shell.terminate()
            shell.waitUntilExit()
        }
        let root = shell.processIdentifier
        let provider = LibprocProcessProvider()
        let step = try XCTUnwrap(eventually { try provider.snapshot().first { $0.parentPID == root } })
        defer { kill(step.identity.pid, SIGKILL) }
        kill(step.identity.pid, SIGSTOP)
        XCTAssertNotNil(eventually { try provider.snapshot().first { $0.identity == step.identity && $0.stopped } })

        var reads = 0
        LoadRunCommand.wakeTree(root) {
            reads += 1
            if reads == 1 { throw LibprocProcessError.operationFailed(operation: "proc_pidinfo", pid: 1, code: EIO) }
            return try provider.snapshot()
        }

        XCTAssertEqual(reads, 2)
        XCTAssertNotNil(
            eventually { try provider.snapshot().first { $0.identity == step.identity && !$0.stopped } },
            "the step stands for good")
    }

    private func eventually<T>(_ read: () throws -> T?) -> T? {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let found = try? read() { return found }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return nil
    }
}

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

final class PmsetDisplaySleepCommandTests: XCTestCase {
    #if os(macOS)
    func testRunsOnlyTheDisplaySleepRequestAndWaitsForItsCompletion() throws {
        let fixture = try commandFixture("""
        [ "$#" -eq 1 ] && [ "$1" = displaysleepnow ] || exit 64
        printf requested > "$0.result"
        """)

        try MacDisplaySleepManager(command: fixture.command).sleepDisplays()

        XCTAssertEqual(try String(contentsOf: fixture.result, encoding: .utf8), "requested")
    }
    #endif

    func testPmsetErrorOnStderrIsNotSuccessEvenWithZeroExitStatus() throws {
        let fixture = try commandFixture("printf 'Unable to sleep displays, error 1002\\n' >&2\nexit 0")

        XCTAssertThrowsError(try fixture.command.run()) { error in
            XCTAssertTrue(error.localizedDescription.contains("1002"))
        }
    }

    func testNonzeroExitIsReportedEvenWithoutStderr() throws {
        let fixture = try commandFixture("exit 23")

        XCTAssertThrowsError(try fixture.command.run()) { error in
            guard case DisplaySleepError.requestFailed(23) = error else {
                return XCTFail("Expected the failed command status, got \(error)")
            }
        }
    }

    func testMissingCommandDoesNotPretendToSleep() {
        let command = PmsetDisplaySleepCommand(executable: URL(fileURLWithPath: "/nonexistent/pmset"))

        XCTAssertThrowsError(try command.run())
    }

    func testTimeoutKillsAndReapsTheChildBeforeReturning() throws {
        let fixture = try commandFixture("printf '%s' $$ > \"$0.result\"\nexec /bin/sleep 30", timeout: 0.5)
        let start = ProcessInfo.processInfo.systemUptime

        XCTAssertThrowsError(try fixture.command.run()) { error in
            guard case DisplaySleepError.timedOut = error else {
                return XCTFail("Expected a bounded command timeout, got \(error)")
            }
        }

        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
        let pid = try XCTUnwrap(Int32(String(contentsOf: fixture.result, encoding: .utf8)))
        XCTAssertEqual(kill(pid, 0), -1, "A delayed display command must not survive its owner")
        XCTAssertEqual(errno, ESRCH)
    }

    func testFullStderrPipeCannotDeadlockTheHoldTimer() throws {
        let fixture = try commandFixture("printf started > \"$0.result\"\nexec /usr/bin/yes diagnostic >&2", timeout: 0.2)
        let start = ProcessInfo.processInfo.systemUptime

        XCTAssertThrowsError(try fixture.command.run())

        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
        XCTAssertEqual(try String(contentsOf: fixture.result, encoding: .utf8), "started")
    }

    private func commandFixture(_ body: String, timeout: TimeInterval = 2) throws
        -> (command: PmsetDisplaySleepCommand, result: URL)
    {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("display command \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("pmset fixture")
        let script = "#!/bin/sh\n[ \"${1:-}\" = --prewarm ] && exit 0\n" + body + "\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        // Gatekeeper's first execution of a new script can outlast a short
        // watchdog. Warm only its harmless branch before timing child cleanup.
        let prewarm = Process()
        prewarm.executableURL = executable
        prewarm.arguments = ["--prewarm"]
        try prewarm.run()
        prewarm.waitUntilExit()
        XCTAssertEqual(prewarm.terminationStatus, 0)
        return (PmsetDisplaySleepCommand(executable: executable, timeout: timeout),
                URL(fileURLWithPath: executable.path + ".result"))
    }
}

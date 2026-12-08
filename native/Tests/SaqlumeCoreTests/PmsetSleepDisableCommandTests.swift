import Foundation
import XCTest
@testable import SaqlumeCore

/// How a write of the machine-wide flag ended, as its caller needs to know it:
/// refused and over, or past its limit and still going, and then how it ended.
final class PmsetSleepDisableCommandTests: XCTestCase {
    func testARefusalIsReportedWithWhatSudoSaid() throws {
        let command = try sudoFixture("printf 'sudo: a password is required\\n' >&2\nexit 1")

        XCTAssertThrowsError(try command.write(
            disabled: true, started: { _ in }
        ) { _ in
            XCTFail("a command over in time has no late end")
        }) { error in
            XCTAssertEqual(
                error as? SystemSleepFlagError,
                .commandRejected("sudo: a password is required")
            )
        }
    }

    /// Not a refusal: the command is past its limit, not over, and whoever
    /// keeps the marker has to know.
    func testACommandPastItsLimitIsATimeoutRatherThanARefusal() throws {
        let command = try sudoFixture("exec /bin/sleep 1", timeout: 0.3)
        let ended = expectation(description: "the command ends")

        XCTAssertThrowsError(
            try command.write(disabled: true, started: { _ in }) { _ in
                ended.fulfill()
            }
        ) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .commandTimedOut)
        }
        wait(for: [ended], timeout: 5)
    }

    /// Killing `sudo` at the limit would not stop `pmset` under it: it runs
    /// as root, out of our reach, and would write when nobody waits for it.
    /// So the command is left to finish, and its end is heard.
    func testACommandPastItsLimitIsLeftToFinish() throws {
        let landed = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-late-write-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: landed) }
        let command = try sudoFixture(
            "/bin/sleep 1\n/usr/bin/touch '\(landed.path)'", timeout: 0.3
        )
        let ended = expectation(description: "the command ends")

        XCTAssertThrowsError(try command.write(
            disabled: true, started: { _ in }
        ) { how in
            XCTAssertEqual(how, .landed)
            ended.fulfill()
        })

        wait(for: [ended], timeout: 5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: landed.path))
    }

    func testALateRefusalIsHeardAsOne() throws {
        let command = try sudoFixture("/bin/sleep 1\nexit 1", timeout: 0.3)
        let ended = expectation(description: "the command ends")

        XCTAssertThrowsError(try command.write(
            disabled: true, started: { _ in }
        ) { how in
            XCTAssertEqual(how, .refused)
            ended.fulfill()
        })

        wait(for: [ended], timeout: 5)
    }

    /// The pid heard is the one process that lives as long as the write:
    /// `sudo`, which waits for `pmset`.
    func testTheWriteNamesItsSudo() throws {
        let command = try sudoFixture("printf '%s\\n' \"$$\" >&2\nexit 1")
        var named: Int32?

        XCTAssertThrowsError(
            try command.write(disabled: true, started: { named = $0 }) { _ in }
        ) { error in
            XCTAssertEqual(
                error as? SystemSleepFlagError,
                named.map { .commandRejected(String($0)) }
            )
        }
        XCTAssertNotNil(named)
    }

    /// `sudo` killed by a signal passes it on to `pmset`, which may be
    /// anywhere in its write by then.
    func testAnEndBySignalCannotBeTold() {
        XCTAssertEqual(PmsetSleepDisableCommand.lateWrite(nil), .unknown)
        XCTAssertEqual(
            PmsetSleepDisableCommand.lateWrite(
                CommandOutcome(exitStatus: 128 + SIGKILL, standardError: "")
            ),
            .unknown
        )
        XCTAssertEqual(
            PmsetSleepDisableCommand.lateWrite(
                CommandOutcome(exitStatus: 0, standardError: "")
            ),
            .landed
        )
    }

    private func sudoFixture(_ body: String, timeout: TimeInterval = 2) throws
        -> PmsetSleepDisableCommand
    {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sleep flag command \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("sudo fixture")
        let script = "#!/bin/sh\n[ \"${1:-}\" = --prewarm ] && exit 0\n" + body + "\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: executable.path
        )
        // Gatekeeper's first execution of a new script can outlast a short
        // limit. Warm only its harmless branch before timing the command.
        let prewarm = Process()
        prewarm.executableURL = executable
        prewarm.arguments = ["--prewarm"]
        try prewarm.run()
        prewarm.waitUntilExit()
        XCTAssertEqual(prewarm.terminationStatus, 0)
        return PmsetSleepDisableCommand(sudo: executable, timeout: timeout)
    }
}

import Foundation
import XCTest
@testable import SaqlumeCore

/// The one privilege Saqlume asks for, and the shape of asking.
///
/// Holding a shut lid needs the machine-wide sleep-disable flag, which only root
/// may write — measured 2026-09-19, and no unprivileged door exists, see
/// `docs/records/2026-09-19-what-root-buys-for-the-lid-report.md`. The grant
/// is therefore a file under `/etc/sudoers.d`, installed by hand, and it outlives
/// every version of Saqlume: what it allows has to stay exactly two commands.
final class LidGrantScriptTests: XCTestCase {
    /// `--print` is what both the owner and this test read: the grant line
    /// without touching the machine.
    func testPrintedGrantNamesTheUserAndExactlyTwoCommands() throws {
        let printed = try run(arguments: ["--print", "--user", "tester"])

        XCTAssertTrue(printed.contains("tester ALL=(root) NOPASSWD:"), printed)
        XCTAssertTrue(printed.contains("/usr/bin/pmset -a disablesleep 1"), printed)
        XCTAssertTrue(printed.contains("/usr/bin/pmset -a disablesleep 0"), printed)
        // Nothing wider than those two: no wildcard, no bare pmset.
        XCTAssertFalse(printed.contains("*"), printed)
    }

    /// A broken drop-in breaks `sudo` for the whole machine, so the file the
    /// script would install has to satisfy the same checker sudo uses.
    func testThePrintedGrantPassesVisudo() throws {
        let printed = try run(arguments: ["--print", "--user", "tester"])
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-lid-grant-\(UUID().uuidString)")
        try printed.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/sbin/visudo")
        check.arguments = ["-cf", file.path]
        let output = Pipe()
        check.standardOutput = output
        check.standardError = output
        try check.run()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        check.waitUntilExit()

        XCTAssertEqual(check.terminationStatus, 0, String(decoding: said, as: UTF8.self))
    }

    func testRefusesToGrantToRoot() throws {
        let failure = try runExpectingFailure(arguments: ["--print", "--user", "root"])

        XCTAssertTrue(failure.contains("root"), failure)
    }

    /// Run outside sudo and without a name, the script has nobody to grant to,
    /// and guessing would be the one mistake that cannot be taken back quietly.
    func testRefusesWithoutAUserToGrantTo() throws {
        let failure = try runExpectingFailure(arguments: ["--print"], stripSudoUser: true)

        XCTAssertTrue(failure.contains("no user"), failure)
    }

    /// Taking the grant away is the moment the machine can be left awake
    /// forever: the flag has no owner and no expiry, and Saqlume lowers it
    /// through the very grant that is being removed. So `--remove` puts the flag
    /// down itself — and it does that after the grant is gone, never before,
    /// because while the grant stood Saqlume could raise the flag again between
    /// the two and then nobody would be left who is allowed to lower it.
    func testRemovingTheGrantLowersTheFlagItRaisedAfterTakingTheGrantAway() throws {
        let machine = try FakeMachine(flagStands: true, markerExists: true)

        let said = try run(arguments: ["--remove"], environment: machine.environment)

        XCTAssertEqual(machine.pmsetCalls, ["-a disablesleep 0 grant=absent"])
        XCTAssertFalse(machine.markerExists, said)
        XCTAssertFalse(machine.grantExists, said)
        XCTAssertTrue(said.contains("lowered"), said)
    }

    /// A standing flag nobody claimed belongs to somebody else — the owner's own
    /// `pmset`, say — and taking Saqlume's grant away is no reason to touch it.
    func testAFlagWithoutAMarkerIsLeftStanding() throws {
        let machine = try FakeMachine(flagStands: true, markerExists: false)

        let said = try run(arguments: ["--remove"], environment: machine.environment)

        XCTAssertEqual(machine.pmsetCalls, [], said)
        XCTAssertFalse(machine.grantExists, said)
    }

    func testAMarkerWithoutAFlagIsCleared() throws {
        let machine = try FakeMachine(flagStands: false, markerExists: true)

        let said = try run(arguments: ["--remove"], environment: machine.environment)

        XCTAssertEqual(machine.pmsetCalls, [], said)
        XCTAssertFalse(machine.markerExists, said)
        XCTAssertTrue(said.contains("marker"), said)
    }

    /// A command that exits zero without the flag moving would leave the Mac
    /// unable to sleep with nobody left to fix it, so the script says the one
    /// thing a human can act on instead of reporting success.
    func testAFlagThatWillNotComeDownIsSaidOutLoud() throws {
        let machine = try FakeMachine(flagStands: true, markerExists: true, stubborn: true)

        let failure = try runExpectingFailure(
            arguments: ["--remove"],
            environment: machine.environment
        )

        XCTAssertTrue(failure.contains("/usr/bin/pmset -a disablesleep 0"), failure)
        // The marker stays: it is the only thing that will let the next run,
        // once the grant is back, put the flag down.
        XCTAssertTrue(machine.markerExists, failure)
    }

    private var scriptURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("scripts/install-lid-grant.sh")
    }

    private func run(
        arguments: [String],
        environment: [String: String] = [:]
    ) throws -> String {
        let (status, output) = try invoke(
            arguments,
            stripSudoUser: false,
            extraEnvironment: environment
        )
        XCTAssertEqual(status, 0, output)
        return output
    }

    private func runExpectingFailure(
        arguments: [String],
        stripSudoUser: Bool = false,
        environment: [String: String] = [:]
    ) throws -> String {
        let (status, output) = try invoke(
            arguments,
            stripSudoUser: stripSudoUser,
            extraEnvironment: environment
        )
        XCTAssertNotEqual(status, 0, output)
        return output
    }

    private func invoke(
        _ arguments: [String],
        stripSudoUser: Bool,
        extraEnvironment: [String: String] = [:]
    ) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path] + arguments
        var environment = ProcessInfo.processInfo.environment
        if stripSudoUser {
            environment.removeValue(forKey: "SUDO_USER")
        }
        environment.merge(extraEnvironment) { _, new in new }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// A Mac small enough to put in a test: a grant file, a marker, a flag that
/// stands or does not, and the two commands that touch it.
///
/// The script's own seams for this are the four `SAQLUME_TEST_*` variables, and
/// all four are inert when unset — without them it writes `/etc/sudoers.d`, calls
/// the real `pmset` and reads the real `ioreg`, and refuses to do any of that
/// without root. They exist because `--remove` has an order that matters, and an
/// order deserves a test.
private final class FakeMachine {
    let directory: URL
    private let files = FileManager.default

    init(flagStands: Bool, markerExists: Bool, stubborn: Bool = false) throws {
        directory = files.temporaryDirectory
            .appendingPathComponent("saqlume-fake-machine-\(UUID().uuidString)")
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try "yes-a-grant".write(to: grant, atomically: true, encoding: .utf8)
        try (flagStands ? "yes" : "no").write(to: state, atomically: true, encoding: .utf8)
        if markerExists {
            try Data().write(to: marker)
        }
        // Writes the state the fake ioreg reads, and records both its arguments
        // and whether the grant was still there when it ran — the order is the
        // thing under test. The stubborn one exits zero and moves nothing, which
        // is how a privileged command lies.
        try write(
            stub: """
            #!/bin/sh
            if [ -f "\(grant.path)" ]; then grant=present; else grant=absent; fi
            echo "$* grant=${grant}" >> "\(log.path)"
            \(stubborn ? "exit 0" : "echo no > \"\(state.path)\"")
            """,
            to: pmset
        )
        try write(
            stub: """
            #!/bin/sh
            if [ "$(cat "\(state.path)" 2>/dev/null)" = no ]; then
                echo '    "SleepDisabled" = No'
            else
                echo '    "SleepDisabled" = Yes'
            fi
            """,
            to: ioreg
        )
    }

    deinit { try? files.removeItem(at: directory) }

    var environment: [String: String] {
        [
            "SAQLUME_TEST_GRANT_FILE": grant.path,
            "SAQLUME_TEST_MARKER": marker.path,
            "SAQLUME_TEST_PMSET": pmset.path,
            "SAQLUME_TEST_IOREG": ioreg.path,
        ]
    }

    var pmsetCalls: [String] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    var markerExists: Bool { files.fileExists(atPath: marker.path) }

    var grantExists: Bool { files.fileExists(atPath: grant.path) }

    private var grant: URL { directory.appendingPathComponent("saqlume-lid-hold") }
    private var marker: URL { directory.appendingPathComponent("lid-flag-owned") }
    private var state: URL { directory.appendingPathComponent("flag-state") }
    private var log: URL { directory.appendingPathComponent("pmset-calls") }
    private var pmset: URL { directory.appendingPathComponent("pmset") }
    private var ioreg: URL { directory.appendingPathComponent("ioreg") }

    private func write(stub: String, to file: URL) throws {
        try stub.write(to: file, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }
}

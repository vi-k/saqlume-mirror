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

/// Naming a process for good: its pid and when it started, read from the
/// kernel, for a process of any user.
final class ProcessStartTests: XCTestCase {
    func testAProcessHasOneStart() throws {
        let starts = SystemServices.processStarts()

        let own = try XCTUnwrap(starts.startTime(of: getpid()))

        XCTAssertEqual(starts.startTime(of: getpid()), own)
        let age = Date().timeIntervalSince1970 - TimeInterval(own.seconds)
        XCTAssertGreaterThanOrEqual(age, 0)
        XCTAssertLessThan(age, 24 * 60 * 60)
    }

    /// `sudo` runs as root, and so does `launchd`.
    func testAProcessOfRootIsReadWithoutPrivileges() {
        XCTAssertNotNil(SystemServices.processStarts().startTime(of: 1))
    }

    func testAProcessGoneHasNone() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try child.run()
        child.waitUntilExit()

        XCTAssertNil(SystemServices.processStarts().startTime(of: child.processIdentifier))
    }
}

/// What a caller of a bounded command hears of its child.
final class BoundedCommandSpawnTests: XCTestCase {
    /// Heard before the wait, so the caller can leave word of a child that
    /// may outlive it.
    func testTheChildIsNamedAsItRuns() throws {
        var named: pid_t?

        let outcome = try BoundedCommand(executable: URL(fileURLWithPath: "/bin/sh"))
            .run(["-c", "echo $$ >&2"], spawned: { named = $0 })

        XCTAssertEqual(outcome.standardError, named.map { String($0) })
    }
}

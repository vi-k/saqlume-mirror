import Foundation
import XCTest
@testable import SaqlumeCore

/// The terminal a session is shown in, named the way `ps` names it. One fact,
/// read where the helper already reads processes, carried unread to the host —
/// which is the only side that can turn a terminal name into a window.
final class SessionTerminalTests: XCTestCase {
    /// `NODEV` is a process with no controlling terminal — a daemon, a service
    /// run of the agent — and it has no name to give.
    func testAProcessWithoutATerminalHasNoTerminalName() {
        XCTAssertNil(terminalName(device: UInt32.max))
    }

    #if os(macOS)
    /// The console exists on every Mac, so its device number is the one fixed
    /// point a case can name without depending on which terminals are open.
    func testAKnownDeviceIsNamedAsTheKernelNamesIt() throws {
        var status = stat()
        guard stat("/dev/console", &status) == 0 else {
            throw XCTSkip("no /dev/console on this machine")
        }
        XCTAssertEqual(terminalName(device: UInt32(status.st_rdev)), "console")
    }
    #endif

    func testTheNameTravelsWithTheSessionAndIsAbsentHonestly() throws {
        let shown = AgentSession(
            id: "s", vendor: .claude, state: "working", cwdBasename: "saqlume",
            startedAt: Date(timeIntervalSince1970: 1_777_000_000), pid: 42, tty: "ttys041"
        )
        let payload = try ProtocolCodec.encodeDomain(shown)
        XCTAssertEqual(payload["tty"], .string("ttys041"))
        XCTAssertEqual(try ProtocolCodec.decodeDomain(AgentSession.self, from: payload).tty, "ttys041")

        var older = payload
        older["tty"] = nil
        XCTAssertNil(try ProtocolCodec.decodeDomain(AgentSession.self, from: older).tty)
    }

    /// Fixtures written before the field still read; a process in them simply has
    /// no terminal.
    func testAProcessFixtureWithoutTheFieldStillReads() throws {
        let json = """
        {"pid":1,"ppid":0,"startTime":1,"uid":501,"cpuPercent":0,"residentBytes":0,"basename":"launchd"}
        """
        let process = try JSONDecoder().decode(ProcessSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(process.tty)
        XCTAssertFalse(process.stopped)
    }
}

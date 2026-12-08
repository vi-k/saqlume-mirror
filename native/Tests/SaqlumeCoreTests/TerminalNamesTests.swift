import Foundation
import XCTest
@testable import SaqlumeCore

/// `devname` walks `/dev`; a terminal's name is found once and kept.
final class TerminalNamesTests: XCTestCase {
    func testANameFoundIsNotLookedUpAgain() {
        let asked = AskedDevices()
        let names = TerminalNames { device in
            asked.note(device)
            return "ttys\(device)"
        }

        XCTAssertEqual(names.name(device: 12), "ttys12")
        XCTAssertEqual(names.name(device: 12), "ttys12")
        XCTAssertEqual(names.name(device: 7), "ttys7")

        XCTAssertEqual(asked.devices, [12, 7])
    }

    /// No name may be a node not made yet: asked again next time.
    func testNoNameIsAskedAgain() {
        let asked = AskedDevices()
        let names = TerminalNames { device in
            asked.note(device)
            return nil
        }

        XCTAssertNil(names.name(device: 3))
        XCTAssertNil(names.name(device: 3))

        XCTAssertEqual(asked.devices, [3, 3])
    }

    func testNoTerminalIsNotLookedUp() {
        let asked = AskedDevices()
        let names = TerminalNames { device in
            asked.note(device)
            return "ttys\(device)"
        }

        XCTAssertNil(names.name(device: UInt32.max))
        XCTAssertEqual(asked.devices, [])
    }

    /// The real lookup still answers: the terminal of this test, when it has
    /// one, names a node under `/dev`.
    func testTheRealLookupNamesARealTerminal() throws {
        var info = stat()
        guard isatty(STDIN_FILENO) == 1, fstat(STDIN_FILENO, &info) == 0 else {
            throw XCTSkip("no terminal on standard input")
        }
        let name = try XCTUnwrap(TerminalNames.devname(UInt32(truncatingIfNeeded: info.st_rdev)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: "/dev/\(name)"))
    }
}

private final class AskedDevices: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [UInt32] = []
    var devices: [UInt32] { lock.withLock { asked } }
    func note(_ device: UInt32) { lock.withLock { asked.append(device) } }
}

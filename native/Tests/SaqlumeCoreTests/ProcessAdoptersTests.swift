import Foundation
import XCTest

@testable import SaqlumeCore

/// What adopts an orphan (task 428): launchd on the Mac; on Linux process 1
/// and the user's own `systemd --user`, which a session's orphans go to
/// first (measured on Fedora under Plasma). The manager is not in the table
/// of our own processes (its `exe` is closed), so it is found among the
/// parents, by name and user.
final class ProcessAdoptersTests: XCTestCase {
    private func process(pid: Int32, parentPID: Int32) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: UInt64(pid), uid: 1000),
            parentPID: parentPID,
            resolvedExecutablePath: nil,
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 0,
            basename: "sleep"
        )
    }

    /// The stand's table: the user's manager 1051, the login screen's 1680,
    /// plasmashell 1179 under the manager.
    private let lookup: ProcessAdopters.Lookup = { pid in
        switch pid {
        case 1051: ("systemd", 1000)
        case 1680: ("systemd", 60578)
        case 1179: ("plasmashell", 1000)
        default: nil
        }
    }

    private var ours: [ProcessSnapshot] {
        [
            process(pid: 1179, parentPID: 1051),
            process(pid: 3038, parentPID: 1051),
            process(pid: 3039, parentPID: 1680),
            process(pid: 3040, parentPID: 1179),
            process(pid: 3041, parentPID: 1),
        ]
    }

    func testOnLinuxTheUsersOwnManagerAdoptsAndNoOtherUsers() {
        let adopters = ProcessAdopters(processes: ours, uid: 1000, userManagers: true, lookup: lookup)
        XCTAssertEqual(adopters.pids, [1, 1051])
        XCTAssertTrue(adopters.adopted(ours[1]))
        XCTAssertFalse(adopters.adopted(ours[2]))
        XCTAssertFalse(adopters.adopted(ours[3]))
        XCTAssertTrue(adopters.adopted(ours[4]))
    }

    func testOnTheMacProcessOneAlone() {
        let adopters = ProcessAdopters(processes: ours, uid: 1000, userManagers: false, lookup: lookup)
        XCTAssertEqual(adopters.pids, [1])
        XCTAssertEqual(ProcessAdopters.processOne.pids, [1])
    }
}

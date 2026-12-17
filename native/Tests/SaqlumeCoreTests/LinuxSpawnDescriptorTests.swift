#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest
@testable import SaqlumeCore

/// The child of `posix_spawn` gets only the descriptors named (task 109):
/// glibc before 2.34 and musl have no `addclosefrom_np`, so the stand-in
/// marks this process's descriptors close-on-exec instead.
final class LinuxSpawnDescriptorTests: XCTestCase {
    private func heldDescriptor(at least: Int32) -> Int32 {
        let opened = open("/dev/null", O_RDONLY)
        XCTAssertGreaterThanOrEqual(opened, 0)
        let held = fcntl(opened, F_DUPFD, least)
        close(opened)
        XCTAssertGreaterThanOrEqual(held, least)
        return held
    }

    func testTheStandInMarksTheRestCloseOnExec() {
        let held = heldDescriptor(at: 300)
        defer { close(held) }
        XCTAssertEqual(fcntl(held, F_GETFD) & FD_CLOEXEC, 0)
        var actions: posix_spawn_file_actions_t?
        XCTAssertEqual(posix_spawn_file_actions_init(&actions), 0)
        defer { _ = posix_spawn_file_actions_destroy(&actions) }

        XCTAssertEqual(posix_spawn_file_actions_addclosefrom_np(&actions, 3), 0)

        XCTAssertNotEqual(fcntl(held, F_GETFD) & FD_CLOEXEC, 0)
    }

    func testTheChildGetsWhatWasNamedAndNothingElse() {
        let stray = heldDescriptor(at: 300)
        defer { close(stray) }
        let named = heldDescriptor(at: 310)
        defer { close(named) }
        var actions: posix_spawn_file_actions_t?
        XCTAssertEqual(posix_spawn_file_actions_init(&actions), 0)
        defer { _ = posix_spawn_file_actions_destroy(&actions) }
        XCTAssertEqual(posix_spawn_file_actions_addinherit_np(&actions, named), 0)
        XCTAssertEqual(posix_spawn_file_actions_addclosefrom_np(&actions, 3), 0)
        let script = "test -e /proc/self/fd/\(stray) && exit 1; test -e /proc/self/fd/\(named) || exit 2; exit 0"
        let words: [String] = ["/bin/sh", "-c", script]
        let argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        defer { for pointer in argv { free(pointer) } }

        var child: pid_t = 0
        XCTAssertEqual(posix_spawn(&child, "/bin/sh", &actions, nil, argv, nil), 0)
        var status: Int32 = 0
        XCTAssertEqual(waitpid(child, &status, 0), child)

        XCTAssertEqual(status, 0, "1: the stray descriptor reached the child; 2: the named one did not")
    }
}
#endif

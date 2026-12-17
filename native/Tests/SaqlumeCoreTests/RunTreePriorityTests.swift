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

/// R19: a run's tree goes at a lower priority while the owner is back, and
/// gets the usual one again.
final class RunTreePriorityTests: XCTestCase {
    private final class World: @unchecked Sendable {
        let lock = NSLock()
        var processes: [ProcessSnapshot] = []
        var lowered: Set<Int32> = []
        var looks = 0

        func add(_ pid: Int32, parent: Int32) {
            lock.withLock {
                processes.append(ProcessSnapshot(
                    identity: RunTreePriorityTests.id(pid), parentPID: parent, resolvedExecutablePath: nil, cwd: nil,
                    cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0, basename: "x"))
                // A child is born with its parent's.
                if lowered.contains(parent) { lowered.insert(pid) }
            }
        }

        func end(_ pid: Int32) {
            lock.withLock { processes.removeAll { $0.identity.pid == pid } }
        }

        /// launchd adopts it.
        func orphan(_ pid: Int32) {
            end(pid)
            add(pid, parent: 1)
        }

        var priority: RunTreePriority {
            RunTreePriority(
                table: { self.lock.withLock { self.looks += 1; return self.processes } },
                lower: { process, lowered in
                    self.lock.withLock {
                        if lowered { self.lowered.insert(process.pid) } else { self.lowered.remove(process.pid) }
                    }
                })
        }
    }

    private static func id(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: UInt64(pid), uid: 501)
    }

    func testATreeIsLoweredWholeAndItsLateChildrenToo() async {
        let world = World()
        world.add(100, parent: 1)
        world.add(101, parent: 100)
        world.add(200, parent: 1)
        let priority = world.priority
        await priority.settle([])
        XCTAssertEqual(world.looks, 0, "nothing to do reads nothing")
        await priority.settle([Self.id(100)])
        XCTAssertEqual(world.lowered, [100, 101])
    }

    /// Lowered by the helper before (task 357): given back once when the run
    /// is not to go on so, and kept when it is.
    func testWhatTheHelperBeforeLoweredIsGivenBackOnce() async {
        let world = World()
        world.add(100, parent: 1)
        world.add(101, parent: 100)
        world.add(200, parent: 1)
        world.lowered = [100, 101, 200]
        let priority = world.priority
        let left: Set = [Self.id(100), Self.id(200)]
        await priority.settle([Self.id(200)], left: left)
        XCTAssertEqual(world.lowered, [200])
        for _ in 0..<5 { await priority.settle([Self.id(200)], left: left) }
        let looks = world.looks
        await priority.settle([], left: left)
        XCTAssertEqual(world.lowered, [])
        XCTAssertEqual(world.looks, looks + 1)
        world.lowered = [100]
        for _ in 0..<5 { await priority.settle([], left: left) }
        XCTAssertEqual(world.lowered, [100], "told once, not each time")
    }

    /// A child born between the look and the word keeps the lower one: the
    /// next looks find it.
    func testThePriorityIsGivenBackToThoseBornMeanwhile() async {
        let world = World()
        world.add(100, parent: 1)
        let priority = world.priority
        await priority.settle([Self.id(100)])
        await priority.settle([])
        world.lock.withLock { _ = world.lowered.insert(102) }
        world.add(102, parent: 100)
        await priority.settle([])
        XCTAssertEqual(world.lowered, [])
        await priority.settle([])
        let looks = world.looks
        await priority.settle([])
        XCTAssertEqual(world.looks, looks, "given back, it is left alone")
    }

    /// A server the command started and left behind (Gradle's, adb's) gets
    /// the usual priority back with what it starts, the command gone or not.
    func testWhatOutlivesTheCommandGetsItsPriorityBack() async {
        let world = World()
        world.add(100, parent: 1)
        world.add(101, parent: 100)
        let priority = world.priority
        await priority.settle([Self.id(100)])
        world.orphan(101)
        await priority.settle([Self.id(100)])
        world.add(102, parent: 101)
        world.end(100)
        XCTAssertEqual(world.lowered, [100, 101, 102])
        await priority.settle([])
        XCTAssertEqual(world.lowered, [100])
    }

    #if os(macOS)
    func testARealProcessIsLoweredAndRaised() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        defer { process.terminate() }
        let identity = try XCTUnwrap(ProcessIdentity.current(process.processIdentifier))
        func ticks() -> Int32 {
            var info = proc_taskallinfo()
            let size = Int32(MemoryLayout<proc_taskallinfo>.size)
            _ = proc_pidinfo(identity.pid, PROC_PIDTASKALLINFO, 0, &info, size)
            return info.ptinfo.pti_priority
        }
        let usual = ticks()
        let priority = RunHands.live.priority
        await priority.settle([identity])
        XCTAssertLessThan(ticks(), usual)
        await priority.settle([])
        XCTAssertEqual(ticks(), usual)
    }
    #endif
}

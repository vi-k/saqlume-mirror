#if os(Linux)
import Foundation
import XCTest
@testable import SaqlumeCore

/// A run for while the owner is away in its own systemd scope (task 397):
/// its name, finding a process's scope, the keeper's move into it and its
/// weight.
final class LinuxRunScopeTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("run-scope-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private func order(project: String, id: String) -> RoutineRunOrder {
        RoutineRunOrder(
            project: project, owner: .routine(.of("mail")), title: "Почта", id: id, shell: "/bin/sh",
            command: "true", log: "/dev/null", boot: nil)
    }

    /// Two projects may each have a run of the same id: the project's digest
    /// tells their scopes apart. Only a run for while the owner is away has
    /// one.
    func testOnlyAnAwayRunHasAScopeAndItsNameIsItsProjects() throws {
        let idle = ["SAQLUME_RUN_CLASS": "idle"]
        let one = try XCTUnwrap(RoutineKeeper.scope(of: order(project: "/home/a/one", id: "mail-1"), environment: idle))
        let two = try XCTUnwrap(RoutineKeeper.scope(of: order(project: "/home/a/two", id: "mail-1"), environment: idle))
        XCTAssertNotEqual(one, two)
        XCTAssertTrue(one.hasPrefix("saqlume-run-") && one.hasSuffix("-mail-1.scope"), one)
        XCTAssertEqual(one, RoutineKeeper.scope(of: order(project: "/home/a/one", id: "mail-1"), environment: idle))
        XCTAssertNil(RoutineKeeper.scope(of: order(project: "/home/a/one", id: "mail-1"), environment: [:]))
        XCTAssertNil(RoutineKeeper.scope(
            of: order(project: "/home/a/one", id: "mail-1"), environment: ["SAQLUME_RUN_CLASS": "work"]))
        XCTAssertEqual(LinuxRunScope.unit(projectDigest: "ab", id: "a b/c"), "saqlume-run-ab-a_b_c.scope")
    }

    /// `/proc/<pid>/cgroup` of a test, with the scope's own folder under a
    /// cgroup root of the test.
    private func process(_ pid: pid_t, in path: String, controllers: String?) throws {
        let folder = root.appendingPathComponent("proc/\(pid)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "0::\(path)\n".write(to: folder.appendingPathComponent("cgroup"), atomically: true, encoding: .utf8)
        let group = root.appendingPathComponent("cgroup" + path)
        try fm.createDirectory(at: group, withIntermediateDirectories: true)
        if let controllers {
            try controllers.write(to: group.appendingPathComponent("cgroup.controllers"), atomically: true, encoding: .utf8)
        }
    }

    func testARunIsLoweredOnlyInItsScopeWithTheCPUController() throws {
        let app = "/user.slice/user-1000.slice/user@1000.service/app.slice"
        try process(11, in: app + "/saqlume-run-ab-mail-1.scope", controllers: "cpu io memory pids\n")
        try process(12, in: app + "/saqlume-run-ab-mail-2.scope", controllers: "memory pids\n")
        try process(13, in: app + "/app-saqlume.service", controllers: "cpu memory pids\n")
        try process(14, in: app + "/saqlume-run-ab-mail-4.scope", controllers: nil)
        let proc = root.appendingPathComponent("proc").path
        let cgroup = root.appendingPathComponent("cgroup").path
        XCTAssertEqual(LinuxRunScope.scope(of: 11, proc: proc, cgroupRoot: cgroup)?.unit, "saqlume-run-ab-mail-1.scope")
        XCTAssertNil(LinuxRunScope.scope(of: 13, proc: proc, cgroupRoot: cgroup))
        XCTAssertNil(LinuxRunScope.scope(of: 99, proc: proc, cgroupRoot: cgroup), "gone")
        XCTAssertTrue(LinuxRunScope.canLower(11, proc: proc, cgroupRoot: cgroup))
        XCTAssertFalse(LinuxRunScope.canLower(12, proc: proc, cgroupRoot: cgroup), "no cpu controller")
        XCTAssertFalse(LinuxRunScope.canLower(13, proc: proc, cgroupRoot: cgroup), "no scope of a run")
        XCTAssertFalse(LinuxRunScope.canLower(14, proc: proc, cgroupRoot: cgroup), "controllers not read")
        XCTAssertFalse(LinuxRunScope.canLower(99, proc: proc, cgroupRoot: cgroup))
    }

    private func systemd(refuse: Bool = false) -> (StubDBus, SharedDBusConnection) {
        let bus = StubDBus { message in
            guard message.destination == "org.freedesktop.systemd1" else { return [] }
            if refuse { return [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.AccessDenied")] }
            return [DBusMessage(kind: .reply, body: [.objectPath("/org/freedesktop/systemd1/job/7")])]
        }
        return (bus, SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) })
    }

    /// The keeper asks systemd for its scope, itself in it, at the usual
    /// weight, and goes on once `/proc` shows it there; a refusal or a
    /// scope that never comes is no scope, and the run goes as before.
    func testTheKeeperMovesItselfIntoItsScope() throws {
        let unit = "saqlume-run-ab-mail-1.scope"
        let proc = root.appendingPathComponent("proc").path
        try process(21, in: "/user.slice/app.slice/" + unit, controllers: "cpu\n")
        let (bus, shared) = systemd()
        XCTAssertTrue(LinuxRunScope.enter(unit, bus: shared, pid: 21, proc: proc, patience: 1))
        let asked = try XCTUnwrap(bus.messages.first { $0.member == "StartTransientUnit" })
        XCTAssertEqual(asked.body.first, .string(unit))
        XCTAssertEqual(asked.body.dropFirst().first, .string("fail"))
        let properties = asked.body[2].elements ?? []
        XCTAssertTrue(properties.contains(.structure([
            .string("PIDs"), .variant(.array(element: "u", [.uint32(21)])),
        ])))
        XCTAssertTrue(properties.contains(.structure([.string("CPUWeight"), .variant(.uint64(100))])))

        try process(22, in: "/user.slice/app.slice/app-saqlume.service", controllers: "cpu\n")
        let started = Date()
        XCTAssertFalse(LinuxRunScope.enter(unit, bus: systemd().1, pid: 22, proc: proc, patience: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertFalse(LinuxRunScope.enter(unit, bus: systemd(refuse: true).1, pid: 21, proc: proc, patience: 1))
    }

    func testAWeightIsSetForTheScopesLife() throws {
        let (bus, shared) = systemd()
        try LinuxRunScope.setWeight("saqlume-run-ab-mail-1.scope", 1, bus: shared)
        let asked = try XCTUnwrap(bus.messages.first { $0.member == "SetUnitProperties" })
        XCTAssertEqual(asked.body, [
            .string("saqlume-run-ab-mail-1.scope"), .boolean(true),
            .array(element: "(sv)", [.structure([.string("CPUWeight"), .variant(.uint64(1))])]),
        ])
        XCTAssertThrowsError(try LinuxRunScope.setWeight("x.scope", 1, bus: systemd(refuse: true).1))
    }

    /// One refusal of the bus as the command ends does not leave what it
    /// left behind lowered: the keeper asks again (task 397, round 1).
    func testTheUsualWeightIsAskedForAgainAfterARefusal() {
        let refusals = Counter(refusing: 2)
        let bus = StubDBus { message in
            guard message.member == "SetUnitProperties" else { return [] }
            return refusals.next()
                ? [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.NoReply")]
                : [DBusMessage(kind: .reply)]
        }
        let shared = SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) }
        XCTAssertTrue(LinuxRunScope.giveBack("saqlume-run-ab-mail-1.scope", bus: shared, pause: 0.01))
        let asked = bus.messages.filter { $0.member == "SetUnitProperties" }
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(asked.last?.body[2], .array(element: "(sv)", [
            .structure([.string("CPUWeight"), .variant(.uint64(100))]),
        ]))
        XCTAssertFalse(LinuxRunScope.giveBack("x.scope", bus: systemd(refuse: true).1, tries: 3, pause: 0.01))
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Int
        init(refusing: Int) { left = refusing }
        func next() -> Bool { lock.withLock { left -= 1; return left >= 0 } }
    }

    /// The priority is lowered process by process and every process of a run
    /// shares its scope: systemd hears of a scope's weight once a change.
    func testAScopesWeightIsSetOnceAChange() {
        let calls = Calls()
        let weights = LinuxScopeWeights(
            scope: { $0 == 9 ? nil : "saqlume-run-ab-mail-1.scope" },
            apply: { unit, weight in try calls.take(unit, weight) })
        for pid: pid_t in [1, 2, 3] { weights.lower(pid, true) }
        weights.lower(9, true)
        XCTAssertEqual(calls.seen, [1])
        for pid: pid_t in [1, 2] { weights.lower(pid, false) }
        XCTAssertEqual(calls.seen, [1, 100])
        calls.refuse = true
        weights.lower(1, true)
        calls.refuse = false
        weights.lower(2, true)
        XCTAssertEqual(calls.seen, [1, 100, 1, 1], "a refusal is tried again")
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var weights: [UInt64] = []
        private var refusing = false
        var refuse: Bool {
            get { lock.withLock { refusing } }
            set { lock.withLock { refusing = newValue } }
        }

        var seen: [UInt64] { lock.withLock { weights } }

        func take(_ unit: String, _ weight: UInt64) throws {
            try lock.withLock {
                weights.append(weight)
                if refusing { throw DBusError.noBus }
            }
        }
    }
}
#endif

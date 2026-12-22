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

final class StopValidatorTests: XCTestCase {
    func testFixtureCasesRejectOrSuppressUnsafeTargetsAndPreserveLeafToRootOrder() throws {
        let fixture = try loadStopFixture()
        let validator = StopValidator(effectiveUID: 501)

        for item in fixture.cases {
            let snapshot = item.snapshot
            let result = validator.prepare(root: item.root.identity, snapshot: snapshot)
            if let expectedRejection = item.expectedRejection {
                XCTAssertNil(result.plan, item.name)
                XCTAssertEqual(result.rejection?.rawValue, expectedRejection, item.name)
                continue
            }

            let plan = try XCTUnwrap(result.plan, item.name)
            XCTAssertEqual(
                plan.targetsLeafToRoot.map(\.identity.pid),
                item.expectedLeafToRootPIDs ?? [],
                item.name
            )
            XCTAssertEqual(
                result.exclusions.map(\.reason.rawValue).sorted(),
                (item.expectedExcludedReasons ?? []).sorted(),
                item.name
            )
            XCTAssertTrue(plan.targets.allSatisfy { $0.identity.uid == 501 }, item.name)
            XCTAssertTrue(plan.targets.allSatisfy { $0.identity.pid > 1 }, item.name)
        }
    }

    func testInterruptTargetsUseOnlyWhollyValidatedGroupsAndNeverCallerGroup() throws {
        let fixture = try loadStopFixture()
        let validator = StopValidator(effectiveUID: 501)
        let safe = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let safePlan = try XCTUnwrap(validator.prepare(
            root: safe.root.identity,
            snapshot: safe.snapshot
        ).plan)

        XCTAssertEqual(
            validator.interruptTargets(for: safePlan, snapshot: safe.snapshot),
            [.processGroup(10), .processGroup(11)]
        )

        let unsafe = try XCTUnwrap(fixture.cases.first { $0.name == "unsafe-group-membership" })
        let unsafePlan = try XCTUnwrap(validator.prepare(
            root: unsafe.root.identity,
            snapshot: unsafe.snapshot
        ).plan)
        XCTAssertEqual(
            validator.interruptTargets(for: unsafePlan, snapshot: unsafe.snapshot),
            [.process(unsafePlan.targetsLeafToRoot[0].identity),
             .process(unsafePlan.targetsLeafToRoot[1].identity)]
        )

        let callerSnapshot = StopControlSnapshot(
            processes: safe.snapshot.processes,
            protectedIdentities: safe.snapshot.protectedIdentities,
            callerProcessGroupID: 10
        )
        XCTAssertEqual(
            validator.interruptTargets(for: safePlan, snapshot: callerSnapshot),
            [
                .process(safePlan.targetsLeafToRoot[0].identity),
                .process(safePlan.targetsLeafToRoot[1].identity),
                .process(safePlan.targetsLeafToRoot[3].identity),
                .processGroup(11),
            ]
        )
    }

    /// A row of the panel is one process, and the guards a tree gets are the
    /// guards it gets: another user's process, a role this program must never
    /// signal, and pid 1 are refused exactly as they are refused as a root.
    func testOneProcessKeepsEveryGuardTheTreeHas() throws {
        let fixture = try loadStopFixture()
        let validator = StopValidator(effectiveUID: 501)
        let safe = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let root = safe.root.identity

        let one = try XCTUnwrap(validator.prepareOne(root: root, snapshot: safe.snapshot).plan)
        XCTAssertEqual(one.targets.map(\.identity), [root])
        XCTAssertTrue(one.exclusions.isEmpty)
        // The tree from the same root is more than one process, which is the
        // whole difference being tested.
        let tree = try XCTUnwrap(validator.prepare(root: root, snapshot: safe.snapshot).plan)
        XCTAssertGreaterThan(tree.targets.count, one.targets.count)

        let elsewhere = ProcessIdentity(pid: root.pid, startTime: root.startTime, uid: 502)
        XCTAssertEqual(
            validator.prepareOne(root: elsewhere, snapshot: safe.snapshot).rejection,
            .otherUID
        )
        let protectedSnapshot = StopControlSnapshot(
            processes: safe.snapshot.processes,
            protectedIdentities: [root],
            callerProcessGroupID: safe.snapshot.callerProcessGroupID
        )
        XCTAssertEqual(
            validator.prepareOne(root: root, snapshot: protectedSnapshot).rejection,
            .explicitlyProtected
        )
    }

    /// And one process alone is never signalled through its group: the group
    /// goes only when every process in it is a target, which for a plan of one
    /// means a group of one. A sibling in the same group is somebody else's.
    func testOneProcessIsSignalledAloneWhenItSharesItsGroup() throws {
        let fixture = try loadStopFixture()
        let validator = StopValidator(effectiveUID: 501)
        let safe = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let root = safe.root.identity
        let plan = try XCTUnwrap(validator.prepareOne(root: root, snapshot: safe.snapshot).plan)

        XCTAssertEqual(
            validator.interruptTargets(for: plan, snapshot: safe.snapshot),
            [.process(root)],
            "a group with anybody else in it is not this plan's to signal"
        )
    }

    func testRevalidationExcludesReusedChangedAndProtectedEntriesButKeepsSafeSibling() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan)
        let root = item.snapshot.processes[0]
        let changedParent = item.snapshot.processes[1].replacing(parentPID: 999)
        let reused = item.snapshot.processes[2].replacing(
            identity: ProcessIdentity(pid: 102, startTime: 9_999, uid: 501)
        )
        let protected = item.snapshot.processes[3].replacing(role: .saqlumeHelper)
        let current = StopControlSnapshot(
            processes: [root, changedParent, reused, protected],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )

        let result = validator.revalidate(plan: plan, snapshot: current)

        XCTAssertEqual(result.targetsLeafToRoot.map(\.identity.pid), [100])
        XCTAssertEqual(Set(result.exclusions.map(\.reason)), [
            .changedAncestry, .pidReused, .protectedRole,
        ])
    }

    func testRevalidationSuppressesDescendantsOfChangedOrProtectedAncestors() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan)
        let root = item.snapshot.processes[0]
        let parent = item.snapshot.processes[1]
        let leaf = item.snapshot.processes[3]

        let changed = validator.revalidate(
            plan: plan,
            snapshot: StopControlSnapshot(
                processes: [root, parent.replacing(parentPID: 999), leaf],
                protectedIdentities: [],
                callerProcessGroupID: 90
            )
        )
        XCTAssertEqual(changed.targetsLeafToRoot.map(\.identity.pid), [100])
        XCTAssertTrue(changed.exclusions.contains {
            $0.identity == leaf.process.identity && $0.reason == .changedAncestry
        })

        let protected = validator.revalidate(
            plan: plan,
            snapshot: StopControlSnapshot(
                processes: [root, parent.replacing(role: .saqlumeHelper), leaf],
                protectedIdentities: [],
                callerProcessGroupID: 90
            )
        )
        XCTAssertEqual(protected.targetsLeafToRoot.map(\.identity.pid), [100])
        XCTAssertTrue(protected.exclusions.contains {
            $0.identity == leaf.process.identity && $0.reason == .unsafeAncestor
        })
    }

    func testGracefulSignalsSurvivorsAfterTheOriginalParentExited() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(
            validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan
        )
        let child = item.snapshot.processes[1]
        let leaf = item.snapshot.processes[3]
        let survivors = plan.restricted(to: Set([
            child.process.identity,
            leaf.process.identity,
        ]))
        let afterRootExited = StopControlSnapshot(
            processes: [child.replacing(parentPID: 50), leaf],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )

        let graceful = validator.revalidate(plan: survivors, snapshot: afterRootExited)

        XCTAssertEqual(graceful.targetsLeafToRoot.map(\.identity.pid), [103, 101])
        XCTAssertFalse(graceful.exclusions.contains { $0.reason == .changedAncestry })
    }

    func testNaturalReparentingIsAllowedOnlyAfterTheExactOriginalParentExited() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan)
        let child = item.snapshot.processes[1]
        let leaf = item.snapshot.processes[3]
        let forceTargets = Set([child.process.identity, leaf.process.identity])
        let forcePlan = plan.restricted(to: forceTargets)

        let naturallyReparented = StopControlSnapshot(
            processes: [
                child.replacing(parentPID: 50),
                leaf,
            ],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )
        let natural = validator.revalidate(
            plan: forcePlan,
            snapshot: naturallyReparented
        )
        XCTAssertEqual(natural.targetsLeafToRoot.map(\.identity.pid), [103, 101])

        let arbitrary = StopControlSnapshot(
            processes: [
                child.replacing(parentPID: 999),
                leaf,
                item.snapshot.processes[2].replacing(
                    identity: ProcessIdentity(pid: 999, startTime: 777, uid: 501),
                    parentPID: 50
                ),
            ],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )
        let changed = validator.revalidate(plan: forcePlan, snapshot: arbitrary)
        XCTAssertFalse(changed.targetsLeafToRoot.contains { $0.identity == child.process.identity })
        XCTAssertTrue(changed.exclusions.contains {
            $0.identity == child.process.identity && $0.reason == .changedAncestry
        })

        let absentArbitraryParent = StopControlSnapshot(
            processes: [
                child.replacing(parentPID: 998),
                leaf,
            ],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )
        let absentChanged = validator.revalidate(
            plan: forcePlan,
            snapshot: absentArbitraryParent
        )
        XCTAssertFalse(absentChanged.targetsLeafToRoot.contains {
            $0.identity == child.process.identity
        })
        XCTAssertTrue(absentChanged.exclusions.contains {
            $0.identity == child.process.identity && $0.reason == .changedAncestry
        })
    }

    /// On Linux the user's `systemd` adopts the orphan, not process 1 (task
    /// 428): a child it took in after its parent exited is still stopped, as
    /// one launchd took in, whether the table holds the manager or not (it
    /// does not: its `exe` is closed); the manager itself never is. Another
    /// process of ours on that number, or a number no adopter, is a changed
    /// ancestry.
    func testAChildTheUsersManagerAdoptedIsStillStopped() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan)
        let child = item.snapshot.processes[1]
        let leaf = item.snapshot.processes[3]
        let forcePlan = plan.restricted(to: Set([child.process.identity, leaf.process.identity]))
        let manager = item.snapshot.processes[2].replacing(
            identity: ProcessIdentity(pid: 1051, startTime: 5, uid: 501),
            parentPID: 1
        )
        func adopted(_ held: StopProcessRole?, adopters: Set<Int32> = [1, 1051]) -> StopControlSnapshot {
            StopControlSnapshot(
                processes: [child.replacing(parentPID: 1051), leaf] + (held.map { [manager.replacing(role: $0)] } ?? []),
                protectedIdentities: held?.isProtected == true ? [manager.process.identity] : [],
                callerProcessGroupID: 90,
                adopters: adopters
            )
        }

        for held in [nil, StopProcessRole.launchd] {
            let underManager = validator.revalidate(plan: forcePlan, snapshot: adopted(held))
            XCTAssertEqual(underManager.targetsLeafToRoot.map(\.identity.pid), [103, 101], String(describing: held))
        }

        for (held, adopters) in [(StopProcessRole.ordinary, Set<Int32>([1, 1051])), (nil, [1])] {
            let changed = validator.revalidate(plan: forcePlan, snapshot: adopted(held, adopters: adopters))
            XCTAssertTrue(changed.exclusions.contains {
                $0.identity == child.process.identity && $0.reason == .changedAncestry
            }, String(describing: (held, adopters)))
        }
    }

    func testNewDescendantsNeverEnterPreparedPlan() throws {
        let fixture = try loadStopFixture()
        let item = try XCTUnwrap(fixture.cases.first { $0.name == "valid-safe-multiple-groups" })
        let validator = StopValidator(effectiveUID: 501)
        let plan = try XCTUnwrap(validator.prepare(root: item.root.identity, snapshot: item.snapshot).plan)
        let newDescendant = item.snapshot.processes[1].replacing(
            identity: ProcessIdentity(pid: 150, startTime: 5_000, uid: 501),
            parentPID: 101
        )
        let current = StopControlSnapshot(
            processes: item.snapshot.processes + [newDescendant],
            protectedIdentities: [],
            callerProcessGroupID: 90
        )

        let result = validator.revalidate(plan: plan, snapshot: current)

        XCTAssertFalse(result.targetsLeafToRoot.contains {
            $0.identity == newDescendant.process.identity
        })
        XCTAssertTrue(result.exclusions.contains {
            $0.identity == newDescendant.process.identity && $0.reason == .newDescendant
        })
    }
}

private struct StopFixture: Decodable {
    let cases: [StopFixtureCase]
}

private struct StopFixtureCase: Decodable {
    let name: String
    let root: StopFixtureProcess
    let callerProcessGroupID: Int32
    let protectedPIDs: [Int32]?
    let processes: [StopFixtureProcess]
    let expectedLeafToRootPIDs: [Int32]?
    let expectedIndividualInterruptPIDs: [Int32]?
    let expectedExcludedReasons: [String]?
    let expectedRejection: String?

    var snapshot: StopControlSnapshot {
        let protectedPIDs = Set(protectedPIDs ?? [])
        return StopControlSnapshot(
            processes: processes.map(\.controlSnapshot),
            protectedIdentities: Set(processes.filter {
                protectedPIDs.contains($0.pid)
            }.map(\.identity)),
            callerProcessGroupID: callerProcessGroupID
        )
    }
}

private struct StopFixtureProcess: Decodable {
    let pid: Int32
    let ppid: Int32?
    let startTime: UInt64
    let uid: uid_t
    let processGroupID: Int32?
    let role: StopProcessRole?
    let residentBytes: UInt64?

    var identity: ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: startTime, uid: uid)
    }

    var controlSnapshot: StopControlProcess {
        StopControlProcess(
            process: ProcessSnapshot(
                identity: identity,
                parentPID: ppid ?? 0,
                resolvedExecutablePath: "/private/TAINT_EXECUTABLE",
                cwd: "/private/TAINT_CWD",
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: residentBytes ?? 0,
                basename: "TAINT_COMMAND"
            ),
            processGroupID: processGroupID ?? 0,
            role: role ?? .ordinary
        )
    }
}

private extension StopControlProcess {
    func replacing(
        identity: ProcessIdentity? = nil,
        parentPID: Int32? = nil,
        role: StopProcessRole? = nil
    ) -> StopControlProcess {
        StopControlProcess(
            process: ProcessSnapshot(
                identity: identity ?? process.identity,
                parentPID: parentPID ?? process.parentPID,
                resolvedExecutablePath: process.resolvedExecutablePath,
                cwd: process.cwd,
                cpuPercent: process.cpuPercent,
                residentBytes: process.residentBytes,
                basename: process.basename
            ),
            processGroupID: processGroupID,
            role: role ?? self.role
        )
    }
}

private func loadStopFixture() throws -> StopFixture {
    let testsURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let url = testsURL
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/process-snapshots/stop-cases.json")
    return try JSONDecoder().decode(StopFixture.self, from: Data(contentsOf: url))
}

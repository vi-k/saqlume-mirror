import Foundation
import Testing
@testable import SaqlumeCore

/// The sums the snapshot carries for the load block (task 606).
@Suite struct MachineLoadComposerTests {
    private static let gigabyte: UInt64 = 1 << 30

    private func id(_ pid: Int32) -> ProcessIdentity { ProcessIdentity(pid: pid, startTime: 1_000_000, uid: 501) }

    private func compose(
        _ table: [(Int32, LoadPlace, String, Double?, UInt64)], busy: Double = 10, cpus: Int = 14
    ) -> MachineLoad {
        let names = Dictionary(uniqueKeysWithValues: table.map { (id($0.0), $0.2) })
        return MachineLoadComposer(
            cpus: cpus, busyCores: busy, memoryUsed: 20 * Self.gigabyte, memoryTotal: 36 * Self.gigabyte,
            places: Dictionary(uniqueKeysWithValues: table.map { (id($0.0), $0.1) }),
            loads: Dictionary(uniqueKeysWithValues: table.map { (id($0.0), ProcessLoad(cores: $0.3, bytes: $0.4)) }),
            titles: [RunKey(project: "/p", run: "r"): "Ночной прогон"],
            deviceTitle: { $0 == "Pixel_9" ? "Pixel 9" : nil }, name: { names[$0] ?? "" }
        ).compose()
    }

    private func session(_ part: LoadPart) -> LoadPlace { LoadPlace(group: .session("a"), part: part) }

    @Test func aSessionIsItsAgentItsRunsAndItsPrograms() {
        let load = compose([
            (1, session(.agent), "claude", 0.1, Self.gigabyte), (2, session(.run("t")), "swift", 5, Self.gigabyte),
            (3, session(.run("t")), "clang", 1, Self.gigabyte), (4, session(.other), "dart", 1, 0),
            (5, session(.other), "dart", 0.5, 0), (6, session(.other), "zsh", 0, 1),
        ])
        #expect(load.groups.map(\.kind) == [.run, .program, .session])
        #expect(load.groups.map(\.cores) == [6, 1.5, 0.1])
        #expect(load.groups[0].token == "t")
        #expect(load.groups[0].bytes == 2 * Self.gigabyte)
        #expect(load.groups[1].name == "dart")
        #expect(load.groups[1].processes?.map(\.pid) == [4, 5])
        #expect(load.ownCores == 7.6)
        #expect(load.cores == 10)
    }

    @Test func theSeventhProgramGoesWithTheAgent() {
        let table = (1...7).map { (Int32($0), session(.other), "p\($0)", Optional(Double($0)), UInt64(0)) }
        let load = compose(table)
        #expect(load.groups.filter { $0.kind == .program }.map(\.name) == ["p7", "p6", "p5", "p4", "p3", "p2"])
        #expect(load.groups.last?.kind == .session)
        #expect(load.groups.last?.cores == 1)
    }

    @Test func pastTheLimitTheLightestProgramsGoBackToTheirOwnSession() {
        let table = (6..<246).map { pid -> (Int32, LoadPlace, String, Double?, UInt64) in
            (Int32(pid), LoadPlace(group: .session("s\(pid / 6)"), part: pid % 6 == 0 ? .agent : .other), "p\(pid)", 1, 0)
        }
        let load = compose(table)
        #expect(load.groups.count == MachineLoadComposer.groupLimit)
        #expect(load.groups.map(\.cores).reduce(0, +) == 240)
        #expect(load.ownCores == 240)
    }

    @Test func nothingIsCountedAtTheFirstLook() {
        let load = compose([(1, session(.agent), "claude", nil, Self.gigabyte)])
        #expect(load.cores == nil)
        #expect(load.ownCores == nil)
        #expect(load.groups[0].bytes == Self.gigabyte)
    }

    @Test func aGroupIsNeverMoreThanTheMachine() {
        #expect(compose([(1, session(.agent), "claude", 90, 0)], cpus: 8).groups[0].cores == 8)
    }

    @Test func aTrembleBelowAStepIsTheSameAnswer() {
        let one = compose([(1, session(.agent), "claude", 1.01, Self.gigabyte)], busy: 3.01)
        let other = compose([(1, session(.agent), "claude", 0.99, Self.gigabyte + 1_000)], busy: 2.99)
        #expect(one == other)
    }

    @Test func eachKindNamesWhatItIsBy() {
        let load = compose([
            (1, LoadPlace(group: .routine(RunKey(project: "/p", run: "r")), part: .other), "zsh", 9, 0),
            (2, LoadPlace(group: .device(platform: .emulator, id: "Pixel_9"), part: .other), "qemu", 8, 0),
            (3, LoadPlace(group: .buildDaemon(.gradle), part: .other), "java", 7, 0),
            (4, LoadPlace(group: .left(session: "z", name: "sq"), part: .other), "node", 6, 0),
            (5, LoadPlace(group: .windowChild(id(50), tty: "ttys004"), part: .other), "htop", 5, 0),
            (6, LoadPlace(group: .agents(.codex), part: .other), "codex", 4, 0),
        ])
        #expect(load.groups.map(\.kind) == [.routine, .device, .buildDaemon, .left, .windowChild, .agents])
        #expect(load.groups[0].title == "Ночной прогон")
        #expect(load.groups[1].platform == "android_emulator")
        #expect(load.groups[1].device == "Pixel_9")
        #expect(load.groups[1].title == "Pixel 9")
        #expect(load.groups[2].name == "gradle")
        #expect(load.groups[3].sessionName == "sq")
        #expect(load.groups[3].name == "node")
        #expect(load.groups[4].processes?.map(\.pid) == [50])
        #expect(load.groups[5].name == "codex")
    }

    @Test func itReadsBackAsWritten() throws {
        let load = compose([(2, session(.run("t")), "swift", 5, Self.gigabyte), (4, session(.other), "dart", 1, 0)])
        #expect(try JSONDecoder().decode(MachineLoad.self, from: JSONEncoder().encode(load)) == load)
    }
}

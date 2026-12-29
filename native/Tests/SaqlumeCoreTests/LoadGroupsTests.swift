import Foundation
import Testing
@testable import SaqlumeCore

/// Whose load each process is: one place each, by the first rule that fits
/// (task 606).
@Suite struct LoadGroupsTests {
    private static let window = "/Applications/saqlume.app/Contents/MacOS/saqlume"
    private static let udid = "8B1E2988-05D8-4FAB-9A10-0A8AD3F0C6E1"

    private func id(_ pid: Int32) -> ProcessIdentity { ProcessIdentity(pid: pid, startTime: 1_000, uid: 501) }

    private func process(_ pid: Int32, under parent: Int32, _ name: String, path: String? = nil, tty: String? = nil)
        -> ProcessSnapshot {
        ProcessSnapshot(
            identity: id(pid), parentPID: parent, resolvedExecutablePath: path ?? "/usr/bin/\(name)", cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0, basename: name, tty: tty)
    }

    private func session(_ name: String, _ pid: Int32, parent: String? = nil, own: Bool = true) -> LoadGroupSession {
        LoadGroupSession(id: name, vendor: .claude, root: id(pid), parent: parent, own: own)
    }

    private func groups(_ processes: [ProcessSnapshot], _ sessions: [LoadGroupSession] = []) -> LoadGroups {
        LoadGroups(processes: processes, sessions: sessions, windowExecutable: Self.window, helperPID: 900)
    }

    @Test func aSessionHoldsItsTreeAndItsRunByToken() {
        var input = groups(
            [
                process(10, under: 1, "claude"), process(11, under: 10, "zsh"), process(12, under: 11, "saqlume-run"),
                process(13, under: 12, "swift"), process(14, under: 10, "node"), process(15, under: 14, "xcodebuild"),
            ], [session("a", 10)])
        input.runs = [id(12): "t1"]
        input.sessionRuns = [id(15): "15-1000"]
        let places = input.assign()
        #expect(places[id(10)] == LoadPlace(group: .session("a"), part: .agent))
        #expect(places[id(11)] == LoadPlace(group: .session("a"), part: .other))
        #expect(places[id(13)] == LoadPlace(group: .session("a"), part: .run("t1")))
        #expect(places[id(15)] == LoadPlace(group: .session("a"), part: .sessionRun("15-1000")))
    }

    @Test func aChildSessionCountsToTheOutermostOwnOne() {
        let places = groups(
            [process(10, under: 1, "claude"), process(11, under: 10, "codex"), process(12, under: 11, "rg")],
            [session("a", 10), session("b", 11, parent: "a")]
        ).assign()
        #expect(places[id(12)]?.group == .session("a"))
        #expect(places[id(11)] == LoadPlace(group: .session("a"), part: .agent))
    }

    @Test func aForeignSessionIsOutsideButItsSimulatorIsADevice() {
        var input = groups(
            [
                process(10, under: 1, "claude"), process(11, under: 10, "node"),
                process(12, under: 10, "launchd_sim"), process(13, under: 12, "MobileSafari"),
            ], [session("x", 10, own: false)])
        input.commandLine = { [udid = Self.udid] _ in
            ["launchd_sim", "/Users/u/Library/Developer/CoreSimulator/Devices/\(udid)/data/var/run/launchd_bootstrap.plist"]
        }
        let places = input.assign()
        #expect(places[id(10)] == nil)
        #expect(places[id(11)] == nil)
        #expect(places[id(13)]?.group == .device(platform: .simulator, id: Self.udid))
    }

    @Test func anEmulatorIsADeviceWhoeverStartedItAndOtherQemuIsNot() {
        var input = groups(
            [
                process(10, under: 1, "claude"), process(11, under: 10, "emulator"),
                process(12, under: 11, "qemu-system-aarch64"), process(13, under: 12, "netsimd"),
                process(14, under: 10, "qemu-system-x86_64"),
            ], [session("a", 10)])
        input.commandLine = { $0.pid == 14 ? ["qemu-system-x86_64", "-m", "4096"] : ["emulator", "-avd", "Pixel_9"] }
        let places = input.assign()
        for pid in [11, 12, 13] as [Int32] {
            #expect(places[id(pid)]?.group == .device(platform: .emulator, id: "Pixel_9"))
        }
        #expect(places[id(14)]?.group == .session("a"))
    }

    @Test func theSimulatorServiceIsNobodysDevice() {
        let path = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/S.xpc/S"
        let places = groups([process(20, under: 1, "S", path: path)]).assign()
        #expect(places[id(20)]?.group == .simulatorService)
    }

    @Test func aRoutinesCommandIsItsOwnAndASessionUnderItIsASession() {
        let key = RunKey(project: "/p", run: "r1")
        var input = groups(
            [
                process(900, under: 1, "SaqlumeHelper"), process(30, under: 900, "zsh"), process(31, under: 30, "dart"),
                process(32, under: 30, "claude"), process(33, under: 32, "node"),
                // One the helper before started: in no tree of this one.
                process(40, under: 1, "zsh"), process(41, under: 40, "make"),
            ], [session("a", 32)])
        let adopted = RunKey(project: "/p", run: "r2")
        input.routines = [id(30): key, id(40): adopted]
        let places = input.assign()
        #expect(places[id(31)]?.group == .routine(key))
        #expect(places[id(33)]?.group == .session("a"))
        #expect(places[id(41)]?.group == .routine(adopted))
        #expect(places[id(900)]?.group == .saqlume)
    }

    @Test func aBuildDaemonIsItsSessionsUntilItIsLetGo() {
        var input = groups(
            [process(10, under: 1, "claude"), process(11, under: 10, "java"), process(12, under: 1, "java"),
             process(13, under: 12, "java")],
            [session("a", 10)])
        input.buildDaemons = [id(11): .gradle, id(12): .gradle, id(13): .kotlin]
        input.membership.remember(sessionID: "a", label: "sq", descendants: [id(11), id(12)])
        let places = input.assign()
        #expect(places[id(11)]?.group == .session("a"))
        #expect(places[id(12)]?.group == .buildDaemon(.gradle))
        #expect(places[id(13)]?.group == .buildDaemon(.kotlin))
    }

    /// A daemon somebody else's session let go is no work of saqlume's, nor
    /// is the one it started; while the session lives and after.
    @Test func aBuildDaemonOfAForeignSessionIsOutside() {
        var input = groups(
            [process(10, under: 1, "claude"), process(12, under: 1, "java"), process(13, under: 12, "java")],
            [session("x", 10, own: false)])
        input.buildDaemons = [id(12): .gradle, id(13): .kotlin]
        input.membership.remember(sessionID: "x", label: "theirs", descendants: [id(12)])
        input.membership.mark("x", own: false)
        for sessions in [input.sessions, []] {
            input.sessions = sessions
            let places = input.assign()
            #expect(places[id(12)] == nil)
            #expect(places[id(13)] == nil)
        }
    }

    /// `/new` in a window of codex gives the conversation before it a row of
    /// its own, with no process, and its command still runs on the server.
    @Test func aCommandOfAThreadNoWindowShowsIsThatThreads() {
        let row = ProcessIdentity(pid: 0, startTime: 7, uid: 501)
        var input = groups(
            [
                process(10, under: 1, "codex"), process(70, under: 1, "codex"), process(71, under: 70, "zsh"),
                process(72, under: 71, "swift"),
            ],
            [
                session("window", 10),
                LoadGroupSession(id: "before", vendor: .codex, root: row, parent: nil, own: true),
            ])
        input.shape = ProcessTreeShape(
            detached: [id(70)], threadServers: [id(70)], rowByThread: ["t": row],
            environments: [id(71): RunEnvironment(carries: true, thread: "t")])
        input.runs = [id(71): "token"]
        #expect(input.assign()[id(72)] == LoadPlace(group: .session("before"), part: .run("token")))
        // The window claimed it while it showed the conversation.
        input.membership.remember(sessionID: "window", label: "w", descendants: [id(71), id(72)])
        #expect(input.assign()[id(72)] == LoadPlace(group: .session("before"), part: .run("token")))
        input.sessions[1] = LoadGroupSession(id: "before", vendor: .codex, root: row, parent: nil, own: false)
        #expect(input.assign()[id(72)] == nil)
    }

    /// macOS tells the environment of no shell of its own, so the thread is
    /// named by what the shell started, below the root of the run.
    @Test func aRunOfAThreadIsARunWhenOnlyItsChildNamesTheThread() {
        let row = ProcessIdentity(pid: 0, startTime: 7, uid: 501)
        var input = groups(
            [
                process(70, under: 1, "codex"), process(71, under: 70, "zsh"), process(72, under: 71, "java"),
                process(73, under: 70, "zsh"), process(74, under: 73, "java"),
                process(75, under: 70, "zsh"), process(76, under: 75, "java"),
            ], [LoadGroupSession(id: "before", vendor: .codex, root: row, parent: nil, own: true)])
        let named = RunEnvironment(carries: true, thread: "t")
        input.shape = ProcessTreeShape(
            detached: [id(70)], threadServers: [id(70)], rowByThread: ["t": row],
            environments: [id(72): named, id(74): named, id(76): named])
        input.runs = [id(71): "token"]
        input.sessionRuns = [id(73): "73-1000"]
        let places = input.assign()
        #expect(places[id(72)] == LoadPlace(group: .session("before"), part: .run("token")))
        #expect(places[id(74)] == LoadPlace(group: .session("before"), part: .sessionRun("73-1000")))
        #expect(places[id(76)] == LoadPlace(group: .session("before"), part: .other))
    }

    @Test func aStrayIsItsSessionsAndThenWhatTheSessionLeft() {
        var input = groups([process(10, under: 1, "claude"), process(50, under: 1, "node")], [session("a", 10)])
        input.membership.remember(sessionID: "a", label: "sq", descendants: [id(50)])
        #expect(input.assign()[id(50)]?.group == .session("a"))
        input.sessions = []
        #expect(input.assign()[id(50)]?.group == .left(session: "a", name: "sq"))
        input.membership.mark("a", own: false)
        #expect(input.assign()[id(50)] == nil)
    }

    @Test func eachChildOfTheWindowIsAGroup() {
        let places = groups([
            process(60, under: 1, "saqlume", path: Self.window), process(61, under: 60, "zsh", tty: "ttys004"),
            process(62, under: 61, "htop", tty: "ttys004"), process(63, under: 60, "dart"),
        ]).assign()
        #expect(places[id(60)]?.group == .saqlume)
        #expect(places[id(62)]?.group == .windowChild(id(61), tty: "ttys004"))
        #expect(places[id(63)]?.group == .windowChild(id(63), tty: nil))
    }

    @Test func whatAgentsShareIsSaqlumesWhileItHasASessionOfTheAgent() {
        let path = "/Users/u/.local/bin/claude"
        var input = groups(
            [process(70, under: 1, "claude", path: path), process(71, under: 70, "claude", path: path),
             process(10, under: 71, "claude", path: path)],
            [session("a", 10)])
        input.shape = ProcessTreeShape(detached: [id(70)])
        #expect(input.assign()[id(71)]?.group == .agents(.claude))
        input.sessions = [session("a", 10, own: false)]
        #expect(input.assign()[id(71)] == nil)
    }

    @Test func aProcessOfNobodyIsOutside() {
        #expect(groups([process(80, under: 1, "Safari")]).assign().isEmpty)
    }

    @Test func aLoopOfParentsEnds() {
        #expect(groups([process(81, under: 82, "a"), process(82, under: 81, "b")]).assign().isEmpty)
    }
}

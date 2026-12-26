import Foundation
import XCTest
@testable import SaqlumeCore

/// What the list of the busiest programs calls them.
///
/// The owner reads it to find out who is eating his machine, and it used to
/// answer with two rows saying «2.1.259» between Finder and WindowServer.
final class TopConsumerNameTests: XCTestCase {
    func testAProcessIsCalledWhatItWasStartedAs() {
        let reader = RecordingArgumentReader(invocations: [
            4688: "/Users/owner/.local/bin/claude",
        ])

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [process(pid: 4688, basename: "2.1.259", path: "/Users/owner/.local/share/claude/versions/2.1.259", cpu: 0.4)],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        XCTAssertEqual(consumers.map(\.programName), ["claude"])
    }

    /// The kernel stops its own name at thirty-one characters, which turned a
    /// helper of the owner's editor into «Antigravity IDE Helper (Rendere».
    func testANameTheKernelCutIsTakenWhole() {
        let path = "/Applications/Antigravity IDE.app/Contents/MacOS/Antigravity IDE Helper (Renderer)"

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [process(pid: 65452, basename: "Antigravity IDE Helper (Rendere", path: path, cpu: 0.3)],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:])
        ).rows

        XCTAssertEqual(consumers.map(\.programName), ["Antigravity IDE Helper (Renderer)"])
    }

    /// A login shell is started as `-zsh`. The dash is the shell's signal to
    /// itself, and the owner is not looking for a program called «-zsh».
    func testALoginShellDoesNotWearItsDash() {
        let reader = RecordingArgumentReader(invocations: [77: "-zsh"])

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [process(pid: 77, basename: "zsh", path: "/bin/zsh", cpu: 0.2)],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        XCTAssertEqual(consumers.map(\.programName), ["zsh"])
    }

    /// Nothing readable, nothing invented: the kernel's name is what is left.
    func testAProcessThatSaysNothingKeepsTheNameTheKernelGaveIt() {
        let consumers = LiveHelperDaemon.topConsumers(
            processes: [process(pid: 90, basename: "mysteryd", path: nil, cpu: 0.1)],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:])
        ).rows

        XCTAssertEqual(consumers.map(\.programName), ["mysteryd"])
    }

    /// Another user's process is not ours to ask about, and its path already is
    /// a whole name.
    func testAProcessOfAnotherUserIsNotAskedAnything() {
        let reader = RecordingArgumentReader(invocations: [1: "/sbin/launchd"])

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [],
            measuredSystemProcesses: [(
                sample: systemSample(pid: 1, path: "/usr/libexec/WindowServer"),
                cores: CoreEquivalents(cores: 0.5)
            )],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        XCTAssertEqual(consumers.map(\.programName), ["WindowServer"])
        XCTAssertEqual(reader.asked(), [])
    }

    /// The good name costs a read of the process arguments, and the machine has
    /// six hundred processes to the list's five. Only the rows that made the list
    /// are asked — and their parents, once each however many rows share one: here
    /// all forty processes are children of `p1`, which is itself the busiest row.
    func testOnlyTheRowsThatMadeTheListAndTheirParentsAreAsked() {
        let reader = RecordingArgumentReader(invocations: [:])
        let many = (1...40).map {
            process(pid: Int32($0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 100)
        }

        let consumers = LiveHelperDaemon.topConsumers(
            processes: many,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        XCTAssertEqual(consumers.count, LiveHelperDaemon.topConsumerCount)
        XCTAssertEqual(
            reader.asked().count,
            LiveHelperDaemon.topConsumerCount + 1,
            "five rows and the one parent they share, not five parents"
        )
        XCTAssertEqual(Set(consumers.map(\.parentName)), ["p1"])
    }

    /// What the row carries besides its name, because a name is not an answer:
    /// which process it is, what it holds, where it came from and who started it.
    func testARowCarriesTheFactsTheCardWillSay() throws {
        let reader = RecordingArgumentReader(invocations: [:])
        let parent = process(pid: 300, basename: "cmux", path: "/opt/homebrew/bin/cmux", cpu: 0.1)
        let child = process(
            pid: 4242,
            basename: "node",
            path: "/Users/owner/development/my/saqlume/node_modules/.bin/node",
            cpu: 0.5,
            parentPID: 300,
            startTime: 1_777_000_000_000_000,
            residentBytes: 912 * 1024 * 1024
        )

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [child, parent],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        let node = try XCTUnwrap(consumers.first)
        XCTAssertEqual(node.pid, 4242)
        XCTAssertEqual(node.startedAt, Date(timeIntervalSince1970: 1_777_000_000))
        XCTAssertEqual(node.residentBytes, 912 * 1024 * 1024)
        // The home folded away on this side, so the owner's user name is not on the
        // wire at all — the same rule the working directory of a session follows.
        XCTAssertEqual(node.programPath, "~/development/my/saqlume/node_modules/.bin/node")
        XCTAssertEqual(node.parentName, "cmux")
    }

    /// A process of another user carries the same facts, from `ps` instead of
    /// `libproc`, and its path is not folded — it is not in our home to fold.
    func testAForeignRowCarriesThemToo() throws {
        let sample = SystemProcessSample(
            pid: 400,
            parentPID: 1,
            uid: 88,
            startedAt: Date(timeIntervalSince1970: 1_776_999_000),
            programPath: "/System/Library/PrivateFrameworks/SkyLight.framework/"
                + "Resources/WindowServer",
            cpuTimeNanoseconds: 0,
            residentBytes: 121_307_136
        )
        let launchd = SystemProcessSample(
            pid: 1,
            parentPID: 0,
            uid: 0,
            startedAt: Date(timeIntervalSince1970: 1_776_000_000),
            programPath: "/sbin/launchd",
            cpuTimeNanoseconds: 0,
            residentBytes: 23_576_576
        )

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [],
            measuredSystemProcesses: [(sample: sample, cores: CoreEquivalents(cores: 0.5))],
            systemProcesses: [sample, launchd],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:])
        ).rows

        let windowServer = try XCTUnwrap(consumers.first)
        XCTAssertEqual(windowServer.pid, 400)
        XCTAssertEqual(windowServer.startedAt, Date(timeIntervalSince1970: 1_776_999_000))
        XCTAssertEqual(windowServer.residentBytes, 121_307_136)
        XCTAssertEqual(
            windowServer.programPath,
            "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer"
        )
        XCTAssertEqual(windowServer.parentName, "launchd")
    }

    /// Which session a process came out of, for the card that has to answer «who
    /// started this». Read from the claim rather than from the tree: the tree is
    /// gone exactly when the question is worth asking, and the claim is not.
    func testARowCarriesTheSessionItCameOutOf() throws {
        let agent = process(pid: 300, basename: "claude", path: "/usr/local/bin/claude", cpu: 0.1)
        let child = process(pid: 4242, basename: "grep", path: "/usr/bin/grep", cpu: 0.9, parentPID: 300)
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a",
            label: "skills",
            descendants: [child.identity]
        )

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [child, agent],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        let grep = try XCTUnwrap(consumers.first)
        XCTAssertEqual(grep.programName, "grep")
        XCTAssertEqual(grep.sessionID, "session-a")
        XCTAssertEqual(grep.sessionName, "skills")
    }

    /// The agent's own process is its session, and nothing has to be claimed to
    /// know it: the session names it as its root. The owner's word of 2026-10-19,
    /// «у процессов сразу в названии пиши сессию, если она известна или можно
    /// вычислить».
    func testTheAgentsOwnProcessCarriesItsSession() throws {
        let agent = process(pid: 300, basename: "claude", path: "/usr/local/bin/claude", cpu: 0.9)

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [agent],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            sessionRoots: [agent.identity: (id: "session-a", name: "skills")]
        ).rows

        let claude = try XCTUnwrap(consumers.first)
        XCTAssertEqual(claude.sessionID, "session-a")
        XCTAssertEqual(claude.sessionName, "skills")
    }

    /// A session started inside another is a descendant of the outer one and
    /// the root of its own. Its process is its own session's, not the session
    /// that happens to have started it.
    func testASessionsRootIsItsOwnRatherThanItsParents() throws {
        let inner = process(pid: 400, basename: "claude", path: "/usr/local/bin/claude", cpu: 0.9, parentPID: 300)
        var membership = DescendantMembership()
        membership.remember(sessionID: "outer", label: "solo", descendants: [inner.identity])

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [inner],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            sessionRoots: [inner.identity: (id: "inner", name: "solo-2")]
        ).rows

        let claude = try XCTUnwrap(consumers.first)
        XCTAssertEqual(claude.sessionID, "inner")
        XCTAssertEqual(claude.sessionName, "solo-2")
    }

    /// And says nothing about a session when no session claimed the process or
    /// stands on it: another user's, anything the owner started himself.
    func testARowNobodyClaimedSaysNothingAboutASession() throws {
        let lone = process(pid: 4242, basename: "grep", path: "/usr/bin/grep", cpu: 0.9)

        let consumers = LiveHelperDaemon.topConsumers(
            processes: [lone],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: DescendantMembership()
        ).rows

        let grep = try XCTUnwrap(consumers.first)
        XCTAssertNil(grep.sessionID)
        XCTAssertNil(grep.sessionName)
    }

    // MARK: - Orphans

    /// A process a session claimed whose parent died: launchd has it now, and
    /// nobody waits for it. It stands in a group of its own under the busy rows,
    /// and it stands there idle too — three idle `flutter_tester` sat that way
    /// for an hour and a half on 2026-11-05 in a list that took only busy
    /// processes. The busy rows are as many as before: the group is not paid
    /// for out of them.
    func testAnOrphanStandsUnderTheBusyRowsEvenIdle() throws {
        let busy = (1...9).map {
            process(pid: Int32(400 + $0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 10)
        }
        let orphan = process(pid: 4242, basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0)
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "saqlume", descendants: [orphan.identity])

        let rows = LiveHelperDaemon.topConsumers(
            processes: busy + [orphan],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        XCTAssertEqual(rows.count, LiveHelperDaemon.topConsumerCount + 1)
        let last = try XCTUnwrap(rows.last)
        XCTAssertEqual(last.programName, "flutter_tester")
        XCTAssertEqual(last.orphaned, true)
        XCTAssertEqual(last.sessionName, "saqlume")
        XCTAssertEqual(last.cpuCores, CoreEquivalents(cores: 0))
        XCTAssertEqual(rows.dropLast().allSatisfy { $0.orphaned == nil }, true)
    }

    /// A busy orphan is one row, in its group, and not a second one among the
    /// busy rows it would have earned a place in by its load.
    func testABusyOrphanIsOneRowInItsGroup() {
        let orphan = process(pid: 4242, basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0.9)
        let other = process(pid: 4300, basename: "grep", path: "/usr/bin/grep", cpu: 0.1)
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "saqlume", descendants: [orphan.identity])

        let rows = LiveHelperDaemon.topConsumers(
            processes: [orphan, other],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        XCTAssertEqual(rows.map(\.programName), ["grep", "flutter_tester"])
        XCTAssertEqual(rows.map(\.orphaned), [nil, true])
    }

    /// The three things an orphan is, each missing once: a claimed process under
    /// a live parent is work in progress, a session's own root under launchd is
    /// a session, and a process nobody claimed under launchd is the owner's own
    /// daemon. None of them is an orphan, and the idle ones are no rows at all.
    func testOnlyAClaimedNonSessionUnderLaunchdIsAnOrphan() {
        let working = process(pid: 500, basename: "dart", path: "/bin/dart", cpu: 0.5, parentPID: 300)
        let root = process(pid: 600, basename: "claude", path: "/bin/claude", cpu: 0.4)
        let daemon = process(pid: 700, basename: "gradle", path: "/bin/gradle", cpu: 0.3)
        let quietDaemon = process(pid: 800, basename: "adb", path: "/bin/adb", cpu: 0)
        let quietWorker = process(pid: 900, basename: "sleep", path: "/bin/sleep", cpu: 0, parentPID: 300)
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a",
            label: "saqlume",
            descendants: [working.identity, root.identity, quietWorker.identity]
        )

        let rows = LiveHelperDaemon.topConsumers(
            processes: [working, root, daemon, quietDaemon, quietWorker],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            sessionRoots: [root.identity: (id: "session-b", name: "inner")]
        ).rows

        XCTAssertEqual(rows.map(\.programName), ["dart", "claude", "gradle"])
        XCTAssertEqual(rows.allSatisfy { $0.orphaned == nil }, true)
    }

    /// A pinned orphan stays where the owner asked to see it, and says there
    /// what it is; it is not shown a second time in the orphans' group.
    func testAPinnedOrphanStaysWithThePins() {
        let orphan = process(pid: 4242, basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0)
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "saqlume", descendants: [orphan.identity])

        let rows = LiveHelperDaemon.topConsumers(
            processes: [orphan],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            pinnedPrograms: ["flutter_tester"],
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.pinned, true)
        XCTAssertEqual(rows.first?.orphaned, true)
    }

    /// Every orphan is a row whatever the length, the owner's word of
    /// 2026-11-06: «сирот надо показать всех». Twelve orphans in a list of five
    /// are twelve rows, the busiest first.
    func testEveryOrphanIsShownWhateverTheLength() {
        let orphans = (1...12).map {
            process(pid: Int32(700 + $0), basename: "o\($0)", path: "/bin/o\($0)", cpu: Double($0) / 100)
        }
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "saqlume", descendants: orphans.map(\.identity))

        let rows = LiveHelperDaemon.topConsumers(
            processes: orphans,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 5,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        XCTAssertEqual(rows.map(\.programName), (1...12).reversed().map { "o\($0)" })
        XCTAssertEqual(rows.allSatisfy { $0.orphaned == true }, true)
    }

    // MARK: - Processes never stopped

    /// The list says of a process whose stop is always refused why, by the
    /// judge the stop itself goes by (task 535). The rest say nothing, a
    /// session's own process and an orphan among them.
    func testARowSaysWhyItsProcessIsNeverStopped() {
        let window = process(pid: 10, basename: "saqlume", path: "/Applications/saqlume", cpu: 0.9)
        let helper = process(pid: 42, basename: "SaqlumeHelper", path: "/Applications/SaqlumeHelper", cpu: 0.8)
        let terminal = process(pid: 60, basename: "Terminal", path: "/Applications/Terminal", cpu: 0.7)
        let server = process(pid: 90_168, basename: "codex", path: "/bin/codex", cpu: 0.6)
        let session = process(pid: 300, basename: "codex", path: "/bin/codex", cpu: 0.5)
        let node = process(pid: 400, basename: "node", path: "/bin/node", cpu: 0.4)
        let orphan = process(pid: 500, basename: "dart", path: "/bin/dart", cpu: 0)
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "saqlume", descendants: [orphan.identity])

        let rows = LiveHelperDaemon.consumerComposition(
            processes: [window, helper, terminal, server, session, node, orphan],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            pinnedPrograms: ["saqlume"],
            count: 10,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            sessionRoots: [session.identity: (id: "session-b", name: "codex")],
            sharedServers: [server.identity],
            helperPID: 42
        ).cut(to: 10).rows

        XCTAssertEqual(rows.map(\.pid), [10, 42, 60, 90_168, 300, 400, 500])
        XCTAssertEqual(
            rows.map(\.stopProtection),
            ["saqlume", "helper", "terminal", "service", nil, nil, nil])
    }

    // MARK: - Build daemons

    /// A Gradle daemon lets go of the session that started it and works for the
    /// next builds, of other sessions too: it says which daemon it is, and
    /// stands above the orphans, idle or not. The owner's word of 2026-12-26,
    /// «но 9280 отмечен сиротой» (task 524).
    func testABuildDaemonSaysSoAndStandsAboveTheOrphans() {
        let busy = process(pid: 400, basename: "grep", path: "/usr/bin/grep", cpu: 0.1)
        let gradle = process(pid: 9280, basename: "java", path: "/jdk/bin/java", cpu: 0)
        let kotlin = process(pid: 9300, basename: "java", path: "/jdk/bin/java", cpu: 0)
        let orphan = process(pid: 32236, basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0.9)
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a", label: "hb#77",
            descendants: [gradle.identity, kotlin.identity, orphan.identity])

        let rows = LiveHelperDaemon.topConsumers(
            processes: [orphan, kotlin, gradle, busy],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            buildDaemons: [gradle.identity: .gradle, kotlin.identity: .kotlin]
        ).rows

        XCTAssertEqual(rows.first?.pid, 400)
        XCTAssertEqual(Set(rows.dropFirst().prefix(2).map(\.pid)), [9280, 9300])
        XCTAssertEqual(rows.last?.pid, 32236, "the busy orphan is under the idle daemons")
        XCTAssertEqual(rows.first { $0.pid == 9280 }?.buildDaemon, "gradle")
        XCTAssertEqual(rows.first { $0.pid == 9300 }?.buildDaemon, "kotlin")
        XCTAssertNil(rows.first?.buildDaemon)
        XCTAssertNil(rows.last?.buildDaemon)
        XCTAssertEqual(
            rows.first { $0.pid == 9280 }?.programName, "java", "a pin and an incident go by the program")
    }

    /// The Kotlin daemon is a child of the Gradle one that started it, and is
    /// let go with it: idle, it stands beside it, whether a session claimed it
    /// or it came with a later build. One of a Gradle daemon a session still
    /// holds is that session's own, and what else the daemon starts is work.
    func testAKotlinDaemonIsLetGoWithTheGradleDaemonThatStartedIt() {
        func java(_ pid: Int32, cpu: Double = 0, parentPID: Int32 = 1) -> ProcessSnapshot {
            process(pid: pid, basename: "java", path: "/jdk/bin/java", cpu: cpu, parentPID: parentPID)
        }
        let gradle = java(9280)
        let claimed = java(9870, parentPID: 9280)
        let later = java(13008, parentPID: 9280)
        let worker = java(9900, cpu: 0.4, parentPID: 9280)
        let shell = process(pid: 500, basename: "zsh", path: "/bin/zsh", cpu: 0, parentPID: 300)
        let held = java(9500, parentPID: 500)
        let heldKotlin = java(9510, cpu: 0.3, parentPID: 9500)
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a", label: "hb#77",
            descendants: [gradle, claimed, worker, shell, held, heldKotlin].map(\.identity))

        let composition = LiveHelperDaemon.consumerComposition(
            processes: [gradle, claimed, later, worker, shell, held, heldKotlin],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 5,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            buildDaemons: [
                gradle.identity: .gradle, claimed.identity: .kotlin, later.identity: .kotlin,
                held.identity: .gradle, heldKotlin.identity: .kotlin,
            ]
        )

        let strays = composition.orphanRows.flatMap { $0 }
        XCTAssertEqual(Set(strays.map(\.pid)), [9280, 9870, 13008])
        XCTAssertEqual(strays.allSatisfy { $0.orphaned == true }, true)
        let plain = composition.plainRows.flatMap { $0 }
        XCTAssertEqual(plain.map(\.pid), [9900, 9510])
        XCTAssertEqual(plain.allSatisfy { $0.orphaned == nil }, true)
    }

    /// One `java` of a session is not another: its orphaned test JVM, its
    /// Gradle daemon and its Kotlin one are three rows.
    func testTheDaemonsOfASessionAreRowsApartFromItsOtherJava() {
        let gradle = process(pid: 9280, basename: "java", path: "/jdk/bin/java", cpu: 0)
        let kotlin = process(pid: 9300, basename: "java", path: "/jdk/bin/java", cpu: 0)
        let tests = process(pid: 9400, basename: "java", path: "/jdk/bin/java", cpu: 0)
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a", label: "hb#77",
            descendants: [gradle.identity, kotlin.identity, tests.identity])

        let composition = LiveHelperDaemon.consumerComposition(
            processes: [tests, kotlin, gradle],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 5,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership,
            buildDaemons: [gradle.identity: .gradle, kotlin.identity: .kotlin]
        )

        XCTAssertEqual(composition.orphanRows.count, 3)
        XCTAssertEqual(composition.orphanRows.last?.map(\.pid), [9400])
    }

    // MARK: - Rows of one program in one session

    /// The processes of one program in one session are one row, `node ×3`, and
    /// the length counts rows: the owner's word of 2026-11-06, «если мы
    /// склеиваем только из тех 10, которые нам присылает helper, значит
    /// пропускаем те, что он не присылает. и показывать всегда 10 рядов». A
    /// row stands by what its processes hold together: three `node` at a tenth
    /// each are above a lone process at a quarter, and none of them is lost
    /// below the cut.
    func testOneProgramOfOneSessionIsOneRowAndTheLengthCountsRows() {
        let nodes = (1...3).map {
            process(pid: Int32(800 + $0), basename: "node", path: "/bin/node", cpu: 0.1, parentPID: 300)
        }
        let others = (1...6).map {
            process(pid: Int32(400 + $0), basename: "p\($0)", path: "/bin/p\($0)", cpu: 0.2 + Double($0) / 100)
        }
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "skills", descendants: nodes.map(\.identity))

        let rows = LiveHelperDaemon.topConsumers(
            processes: others + nodes,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 5,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        ).rows

        XCTAssertEqual(
            rows.map(\.programName),
            ["node", "node", "node", "p6", "p5", "p4", "p3"],
            "five rows: the three nodes first, by what they hold together"
        )
        XCTAssertEqual(Set(rows.prefix(3).map(\.pid)), [801, 802, 803])
    }

    /// One name is not one program without a session: two `node` nobody
    /// claimed are two rows, and two sessions' `node` are two rows too.
    func testANameIsOneRowOnlyWithinOneSession() {
        let mine = process(pid: 801, basename: "node", path: "/bin/node", cpu: 0.3, parentPID: 300)
        let theirs = process(pid: 802, basename: "node", path: "/bin/node", cpu: 0.2, parentPID: 300)
        let lone = process(pid: 803, basename: "node", path: "/bin/node", cpu: 0.1)
        let alsoLone = process(pid: 804, basename: "node", path: "/bin/node", cpu: 0.05)
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "skills", descendants: [mine.identity])
        membership.remember(sessionID: "session-b", label: "solo", descendants: [theirs.identity])

        let composition = LiveHelperDaemon.consumerComposition(
            processes: [mine, theirs, lone, alsoLone],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 10,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        )

        XCTAssertEqual(composition.plainRows.map { $0.map(\.pid) }, [[801], [802], [803], [804]])
    }

    /// The orphans of a session gather the same way, apart from its busy rows:
    /// an orphaned `flutter_tester` and a working one are two rows.
    func testTheOrphansOfASessionGatherApartFromItsBusyRows() {
        let working = process(pid: 901, basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0.3, parentPID: 300)
        let orphans = (2...4).map {
            process(pid: Int32(900 + $0), basename: "flutter_tester", path: "/bin/flutter_tester", cpu: 0)
        }
        var membership = DescendantMembership()
        membership.remember(
            sessionID: "session-a",
            label: "saqlume",
            descendants: [working.identity] + orphans.map(\.identity)
        )

        let composition = LiveHelperDaemon.consumerComposition(
            processes: [working] + orphans,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            count: 5,
            invocations: RecordingArgumentReader(invocations: [:]),
            membership: membership
        )

        XCTAssertEqual(composition.plainRows.map { $0.map(\.pid) }, [[901]])
        XCTAssertEqual(composition.orphanRows.map { Set($0.map(\.pid)) }, [[902, 903, 904]])
    }

    // MARK: - Pinned programs

    /// A pin puts the program above the line whatever it is doing, and the list
    /// it was competing for is not made shorter by it: the seven busiest are
    /// still seven.
    func testAPinnedProgramStandsAboveTheListAndDoesNotEatIt() {
        let reader = RecordingArgumentReader(invocations: [:])
        let quiet = process(pid: 300, basename: "cmux", path: "/opt/homebrew/bin/cmux", cpu: 0)
        let busy = (1...9).map {
            process(pid: Int32(400 + $0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 10)
        }

        let list = LiveHelperDaemon.topConsumers(
            processes: [quiet] + busy,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            pinnedPrograms: ["cmux"],
            invocations: reader
        )

        XCTAssertEqual(list.rows.first?.programName, "cmux")
        XCTAssertEqual(list.rows.first?.pinned, true)
        // A pinned program holding nothing is the case the pin exists for, and
        // the list's own floor — anything above zero — must not swallow it.
        XCTAssertEqual(list.rows.first?.cpuCores, CoreEquivalents(cores: 0))
        XCTAssertEqual(list.rows.count, 1 + LiveHelperDaemon.topConsumerCount)
        XCTAssertEqual(list.rows.dropFirst().allSatisfy { !$0.pinned }, true)
        XCTAssertEqual(list.pinned, PinnedPrograms())
    }

    /// Two things only the composer of the list can say: that a pinned program
    /// is not running at all, and that some of its processes did not fit.
    func testTheListSaysWhatBecameOfThePinsThatAreNotRows() {
        let many = (1...9).map {
            process(pid: Int32(500 + $0), basename: "node", path: "/bin/node", cpu: Double($0) / 10)
        }

        let list = LiveHelperDaemon.topConsumers(
            processes: many,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            pinnedPrograms: ["node", "cmux"],
            invocations: RecordingArgumentReader(invocations: [:])
        )

        XCTAssertEqual(list.rows.count, LiveHelperDaemon.topConsumerCount)
        XCTAssertEqual(list.rows.allSatisfy(\.pinned), true)
        XCTAssertEqual(list.pinned.hidden, 4, "nine processes of one pinned name, five of them shown")
        XCTAssertEqual(list.pinned.notRunning, ["cmux"])
    }

    /// The cost of the pin is paid only by an owner who has one: without pins
    /// the arguments of six hundred processes are nobody's business.
    func testWithoutAPinNobodyOutsideTheListIsAsked() {
        let reader = RecordingArgumentReader(invocations: [:])
        let many = (1...40).map {
            process(pid: Int32($0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 100)
        }

        _ = LiveHelperDaemon.topConsumers(
            processes: many,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        ).rows

        XCTAssertEqual(reader.asked().count, LiveHelperDaemon.topConsumerCount + 1)
    }

    /// The owner asks for a longer list, and what he pays for it is named: a
    /// row is a program named, and naming reads another process's arguments.
    func testTheListIsAsLongAsItWasAskedFor() {
        let reader = RecordingArgumentReader(invocations: [:])
        let many = (1...40).map {
            process(pid: Int32($0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 100)
        }

        for length in [5, 7, 10] {
            let asking = RecordingArgumentReader(invocations: [:])
            let list = LiveHelperDaemon.topConsumers(
                processes: many,
                measuredSystemProcesses: [],
                systemProcesses: [],
                processorCount: 10,
                home: "/Users/owner",
                count: length,
                invocations: asking
            )

            XCTAssertEqual(list.rows.count, length)
            // The busiest first, whichever length it is.
            XCTAssertEqual(list.rows.first?.programName, "p40")
            XCTAssertEqual(
                asking.asked().count,
                length + 1,
                "a row is a name, and a name is a read"
            )
        }

        // And without a word it is the length the owner had before there was a
        // choice, which is what every case above this one relies on.
        let unasked = LiveHelperDaemon.topConsumers(
            processes: many,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            invocations: reader
        )
        XCTAssertEqual(unasked.rows.count, Settings.defaultCompactProcessRows)
    }

    /// Why the length control answers at once: the cycle composes the longest
    /// length the panel offers, and a shorter list is that one cut. If a cut
    /// were not the same list the composer would have made, the panel would show
    /// one thing on the press and another five seconds later.
    func testACompositionCutShortIsTheListOfThatLength() {
        let busy = (1...40).map {
            process(pid: Int32($0), basename: "p\($0)", path: "/bin/p\($0)", cpu: Double($0) / 100)
        }
        // Nine processes of one pinned name, so both halves of the cut are
        // exercised: the length applies to the pinned rows and to the busy ones
        // separately, and what did not fit is a number the composer reports.
        let pinned = (1...9).map {
            process(pid: Int32(500 + $0), basename: "node", path: "/bin/node", cpu: Double($0) / 10)
        }
        let composition = LiveHelperDaemon.consumerComposition(
            processes: busy + pinned,
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 10,
            home: "/Users/owner",
            pinnedPrograms: ["node"],
            count: LiveHelperDaemon.readyConsumerCount,
            invocations: RecordingArgumentReader(invocations: [:])
        )

        for length in [5, 7, LiveHelperDaemon.readyConsumerCount] {
            let composed = LiveHelperDaemon.topConsumers(
                processes: busy + pinned,
                measuredSystemProcesses: [],
                systemProcesses: [],
                processorCount: 10,
                home: "/Users/owner",
                pinnedPrograms: ["node"],
                count: length,
                invocations: RecordingArgumentReader(invocations: [:])
            )

            let cut = composition.cut(to: length)

            XCTAssertEqual(cut.rows, composed.rows, "a cut to \(length) is the list of \(length)")
            XCTAssertEqual(
                cut.pinned,
                composed.pinned,
                "and it says the same about the pins that are not rows"
            )
        }

        // A length longer than what was composed — a number written into the
        // settings file by hand — gets what there is rather than a short lie
        // about the pins; the next cycle composes the rest.
        let beyond = composition.cut(to: Settings.maximumCompactProcessRows)
        XCTAssertEqual(
            beyond.rows.count,
            composition.pinnedRows.count + composition.plainRows.count
                + composition.orphanRows.count
        )
        XCTAssertEqual(beyond.pinned.hidden, 0)
    }

    // MARK: - Support

    private func process(
        pid: Int32,
        basename: String,
        path: String?,
        cpu: Double,
        parentPID: Int32 = 1,
        startTime: UInt64 = 1,
        residentBytes: UInt64 = 0
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: 501),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: cpu * 100),
            residentBytes: residentBytes,
            basename: basename
        )
    }

    private func systemSample(pid: Int32, path: String) -> SystemProcessSample {
        SystemProcessSample(
            pid: pid,
            parentPID: 0,
            uid: 0,
            startedAt: Date(timeIntervalSince1970: 0),
            programPath: path,
            cpuTimeNanoseconds: 0,
            residentBytes: 0
        )
    }
}

private final class RecordingArgumentReader: EphemeralArgumentReading, @unchecked Sendable {
    private let lock = NSLock()
    private let invocations: [Int32: String]
    private var pids: [Int32] = []

    init(invocations: [Int32: String]) {
        self.invocations = invocations
    }

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        lock.withLock { pids.append(identity.pid) }
        return EphemeralArguments(invocation: invocations[identity.pid])
    }

    func asked() -> [Int32] { lock.withLock { pids } }
}

/// The path a session works in, as it leaves the helper.
final class HomeRelativePathTests: XCTestCase {
    /// Folded before it goes on the wire, so the user name is not there at all —
    /// not in the snapshot, not in the journal, not in an export.
    func testTheOwnersHomeBecomesATilde() {
        XCTAssertEqual(
            LiveHelperDaemon.homeRelative("/Users/owner/development/my", home: "/Users/owner"),
            "~/development/my"
        )
        XCTAssertEqual(
            LiveHelperDaemon.homeRelative("/Users/owner", home: "/Users/owner"),
            "~"
        )
        XCTAssertEqual(
            LiveHelperDaemon.homeRelative("/Users/owner/x", home: "/Users/owner/"),
            "~/x"
        )
    }

    /// `~` there would be a lie, and `/opt/homebrew/var` is not a secret.
    func testAPathOutsideTheHomeIsSentAsItStands() {
        XCTAssertEqual(
            LiveHelperDaemon.homeRelative("/opt/homebrew/var", home: "/Users/owner"),
            "/opt/homebrew/var"
        )
    }

    /// A neighbour whose directory merely starts with the same letters is not
    /// inside the home: `/Users/owner2` is somebody else.
    func testANeighbourWithASimilarNameIsNotInsideTheHome() {
        XCTAssertEqual(
            LiveHelperDaemon.homeRelative("/Users/owner2/work", home: "/Users/owner"),
            "/Users/owner2/work"
        )
    }

    /// Nothing to fold against, so nothing is folded — rather than every path
    /// turning into `~`.
    func testAnEmptyOrRootHomeFoldsNothing() {
        XCTAssertEqual(LiveHelperDaemon.homeRelative("/etc", home: ""), "/etc")
        XCTAssertEqual(LiveHelperDaemon.homeRelative("/etc", home: "/"), "/etc")
    }
}

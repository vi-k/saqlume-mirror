import Foundation
import XCTest

@testable import SaqlumeCore

/// Who started a session that the owner did not, and where that program lives.
final class SessionLauncherTests: XCTestCase {
    /// The case this exists for, measured on the machine: every observer session
    /// of a plugin is a direct child of that plugin's daemon, and the word the
    /// owner recognises — `claude-mem` — is in the path of the script, not in the
    /// name of the runtime running it.
    func testARuntimeIsNamedByItselfAndPointedAtByItsScript() throws {
        let daemon = process(pid: 3075, path: "/Users/owner/.bun/bin/bun")
        let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(
                invocation: "/Users/owner/.bun/bin/bun",
                first: "/Users/owner/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/worker-service.cjs"
            ),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [daemon, session],
            home: "/Users/owner",
            invocations: reader
        )

        let launcher = try XCTUnwrap(launchers[session.identity])
        XCTAssertEqual(launcher.name, "bun")
        XCTAssertEqual(
            launcher.path,
            "~/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/worker-service.cjs"
        )
    }

    /// And the plugin is said by its own name. The owner took the observers of
    /// claude-mem for Claude's own work, by his word of 2026-10-19: «я был
    /// уверен, что это сам claude их запускает». A path under Claude Code's
    /// plugin cache names the plugin in its fifth component, so the helper
    /// reads it there rather than leaving the owner to.
    func testAPluginsDaemonIsNamedByThePlugin() throws {
        let daemon = process(pid: 3075, path: "/Users/owner/.bun/bin/bun")
        let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(
                invocation: "/Users/owner/.bun/bin/bun",
                first: "/Users/owner/.claude/plugins/cache/thedotmack/claude-mem/13.39.0/scripts/worker-service.cjs"
            ),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [daemon, session],
            home: "/Users/owner",
            invocations: reader
        )

        XCTAssertEqual(launchers[session.identity]?.plugin, "claude-mem")
    }

    /// A plugin that runs its session through a shell is still the one that
    /// started it: the shell is the step in between, and the plugin's script is
    /// above it. Its name and path are the plugin's then, not the shell's.
    func testAPluginAboveAShellIsFoundToo() throws {
        let daemon = process(pid: 3075, path: "/opt/homebrew/bin/node")
        let shell = process(pid: 3100, parentPID: 3075, path: "/bin/sh")
        let session = process(pid: 51961, parentPID: 3100, path: "/Users/owner/.local/bin/claude")
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(
                invocation: "node",
                first: "/Users/owner/.claude/plugins/cache/acme/reviewer/1.2.0/dist/run.js"
            ),
            3100: EphemeralArguments(invocation: "/bin/sh", first: "-c"),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [daemon, shell, session],
            home: "/Users/owner",
            invocations: reader
        )

        let launcher = try XCTUnwrap(launchers[session.identity])
        XCTAssertEqual(launcher.plugin, "reviewer")
        XCTAssertEqual(launcher.name, "node")
        XCTAssertEqual(launcher.path, "~/.claude/plugins/cache/acme/reviewer/1.2.0/dist/run.js")
    }

    /// A program of the owner's own is no plugin, and neither is a directory
    /// that only happens to be called `plugins/cache` outside a configuration of
    /// Claude Code: the word says whose a session is, and a guess would say it of
    /// a stranger.
    func testAProgramOutsideClaudesPluginsNamesNoPlugin() throws {
        for script in [
            "/Users/owner/tools/observe.py",
            "/Users/owner/Library/Application Support/Editor/plugins/cache/a/b/1/x.js",
            "/Users/owner/.claude/plugins/cache/thedotmack",
        ] {
            let daemon = process(pid: 3075, path: "/usr/bin/python3")
            let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")
            let reader = FixedArguments(byPID: [
                3075: EphemeralArguments(invocation: "python3", first: script),
            ])

            let launchers = LiveHelperDaemon.launchers(
                of: [tracked(session, origin: .program)],
                among: [daemon, session],
                home: "/Users/owner",
                invocations: reader
            )

            let launcher = try XCTUnwrap(launchers[session.identity], script)
            XCTAssertNil(launcher.plugin, script)
            XCTAssertEqual(launcher.name, "python3", script)
        }
    }

    /// The owner keeps one login of Claude Code per alias, each its own
    /// configuration directory, and a plugin installed under one of them is as
    /// much a plugin as one under the shared one.
    func testAPluginOfAnotherLoginIsAPluginToo() throws {
        let daemon = process(pid: 3075, path: "/Users/owner/.bun/bin/bun")
        let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(
                invocation: "bun",
                first: "/Users/owner/.claude-auth-1/plugins/cache/thedotmack/claude-mem/13.39.0/scripts/worker-service.cjs"
            ),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [daemon, session],
            home: "/Users/owner",
            invocations: reader
        )

        XCTAssertEqual(launchers[session.identity]?.plugin, "claude-mem")
    }

    /// A process in the table under the parent's number but started after the
    /// one it would be the parent of is somebody else, the number reused: the
    /// climb stops there rather than name a stranger's plugin.
    func testAStrangerUnderAReusedNumberIsNoPlugin() throws {
        let shell = process(pid: 3100, parentPID: 3075, path: "/bin/sh")
        let session = process(pid: 51961, parentPID: 3100, path: "/Users/owner/.local/bin/claude")
        let stranger = ProcessSnapshot(
            identity: ProcessIdentity(pid: 3075, startTime: 99_999, uid: 501),
            parentPID: 1,
            resolvedExecutablePath: "/Users/owner/.bun/bin/bun",
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 0,
            basename: "bun"
        )
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(
                invocation: "bun",
                first: "/Users/owner/.claude/plugins/cache/thedotmack/claude-mem/13.39.0/scripts/worker-service.cjs"
            ),
            3100: EphemeralArguments(invocation: "/bin/sh", first: "-c"),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [stranger, shell, session],
            home: "/Users/owner",
            invocations: reader
        )

        let launcher = try XCTUnwrap(launchers[session.identity])
        XCTAssertNil(launcher.plugin)
        XCTAssertEqual(launcher.name, "sh")
    }

    /// An argument that is not a path is not one. The neighbour of this case on
    /// the owner's own machine is `node -e <the whole program>`: there `argv[1]`
    /// is `-e`, and what follows it belongs on no screen ever.
    func testAnArgumentThatIsNotAPathLeavesTheExecutableToSpeak() throws {
        let daemon = process(pid: 3075, path: "/opt/homebrew/bin/node")
        let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")
        let reader = FixedArguments(byPID: [
            3075: EphemeralArguments(invocation: "node", first: "-e"),
        ])

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [daemon, session],
            home: "/Users/owner",
            invocations: reader
        )

        let launcher = try XCTUnwrap(launchers[session.identity])
        XCTAssertEqual(launcher.name, "node")
        XCTAssertEqual(launcher.path, "/opt/homebrew/bin/node")
    }

    /// The owner's own sessions are not asked about: his shell started them, and
    /// the row already says which terminal that is.
    func testASessionTheOwnerStartedIsNotAskedWhoStartedIt() {
        let shell = process(pid: 400, path: "/bin/zsh")
        let session = process(pid: 401, parentPID: 400, path: "/Users/owner/.local/bin/claude")

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .owner)],
            among: [shell, session],
            home: "/Users/owner",
            invocations: FixedArguments(byPID: [:])
        )

        XCTAssertTrue(launchers.isEmpty)
    }

    /// A parent that has gone leaves nothing rather than a guess: `launchd`
    /// adopts the orphan, and «started by launchd» is true of everything.
    func testAParentThatIsGoneSaysNothing() {
        let session = process(pid: 51961, parentPID: 3075, path: "/Users/owner/.local/bin/claude")

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [session],
            home: "/Users/owner",
            invocations: FixedArguments(byPID: [:])
        )

        XCTAssertTrue(launchers.isEmpty)
    }

    /// On Linux the user's `systemd` adopts the orphan (task 428), and
    /// «started by systemd» says no more than «started by launchd».
    func testAParentGoneUnderTheUsersManagerSaysNothing() {
        let manager = process(pid: 1051, path: "/usr/lib/systemd/systemd")
        let session = process(pid: 51961, parentPID: 1051, path: "/Users/owner/.local/bin/claude")
        let adopters = ProcessAdopters(
            processes: [session], uid: 501, userManagers: true, lookup: { $0 == 1051 ? ("systemd", 501) : nil }
        )

        let launchers = LiveHelperDaemon.launchers(
            of: [tracked(session, origin: .program)],
            among: [manager, session],
            home: "/Users/owner",
            invocations: FixedArguments(byPID: [:]),
            adopters: adopters
        )

        XCTAssertTrue(launchers.isEmpty)
    }

    /// The word on the parent's own row, put on the child's card. The climb that
    /// found the parent answers with an identifier, because that is the machine's
    /// answer; the word the owner reads is known only to the list of sessions,
    /// which is where it is picked up. See
    /// `docs/records/2026-09-12-parent-session-line-design.md`.
    func testAChildSessionIsGivenTheWordOnItsParentsRow() throws {
        let parent = process(pid: 21529, path: "/Users/owner/.local/bin/claude")
        let child = process(pid: 53200, parentPID: 53180, path: "/opt/homebrew/bin/codex")

        let parents = LiveHelperDaemon.parentSessions(of: [
            tracked(parent, name: "arch"),
            tracked(child, parentSessionID: "session-21529"),
        ])

        XCTAssertEqual(parents[child.identity]?.name, "arch")
        XCTAssertNil(parents[parent.identity], "it came out of nothing")
    }

    /// And which row that is, not only what it is called: the panel stands a
    /// child beside its parent, and two sessions of one project wear one word.
    /// See
    /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
    func testAChildSessionIsGivenTheIdentifierOfItsParentToo() throws {
        let parent = process(pid: 21529, path: "/Users/owner/.local/bin/claude")
        let child = process(pid: 53200, parentPID: 53180, path: "/opt/homebrew/bin/codex")

        let parents = LiveHelperDaemon.parentSessions(of: [
            tracked(parent, vendor: .claude, name: "arch"),
            tracked(child, vendor: .codex, parentSessionID: "session-21529"),
        ])

        XCTAssertEqual(parents[child.identity]?.id, "session-21529")
    }

    /// A parent whose hook said it had ended is on no row, and a name of a row
    /// that is not there answers nothing.
    func testAParentNoLongerAmongTheSessionsSaysNothing() {
        let child = process(pid: 53200, parentPID: 53180, path: "/opt/homebrew/bin/codex")

        let parents = LiveHelperDaemon.parentSessions(of: [
            tracked(child, parentSessionID: "session-21529"),
        ])

        XCTAssertTrue(parents.isEmpty)
    }

    /// A session nobody has named goes by its directory, both on its own row and
    /// in the card of the session it started: one session, one word.
    func testAParentNobodyNamedLendsTheWordItsOwnRowUses() throws {
        let parent = process(pid: 21529, path: "/Users/owner/.local/bin/claude")
        let child = process(pid: 53200, parentPID: 53180, path: "/opt/homebrew/bin/codex")

        let parents = LiveHelperDaemon.parentSessions(of: [
            tracked(parent),
            tracked(child, parentSessionID: "session-21529"),
        ])

        XCTAssertEqual(parents[child.identity]?.name, "observer-sessions")
    }

    private func process(
        pid: Int32,
        parentPID: Int32 = 1,
        path: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: UInt64(pid), uid: 501),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 0,
            basename: URL(fileURLWithPath: path).lastPathComponent
        )
    }

    private func tracked(
        _ process: ProcessSnapshot,
        origin: AgentSessionOrigin = .owner,
        vendor: AgentVendor = .claude,
        name: String? = nil,
        parentSessionID: String? = nil
    ) -> TrackedAgentSession {
        TrackedAgentSession(
            id: "session-\(process.identity.pid)",
            vendor: vendor,
            rootIdentity: process.identity,
            state: .working,
            stateSource: .process,
            cwdBasename: "observer-sessions",
            lastSeenAt: Date(timeIntervalSince1970: 1_777_000_000),
            name: name,
            origin: origin,
            parentSessionID: parentSessionID
        )
    }
}

private struct FixedArguments: EphemeralArgumentReading {
    let byPID: [Int32: EphemeralArguments]

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        byPID[identity.pid] ?? EphemeralArguments()
    }
}

import Foundation
import XCTest
@testable import SaqlumeCore

/// What the helper is allowed to say about a hook it did not just install.
///
/// The panel offered «Install» and «Repair» side by side because nothing here
/// answered which word was true. Every case below is one answer it can now give,
/// and each of them is a state the owner's machine can actually be in.
final class HookStateTests: XCTestCase {
    private var root: URL!
    private var codexHooksURL: URL!
    private var codexConfigURL: URL!
    private var claudeSettingsURL: URL!
    private var agyHooksURL: URL!
    private var bridgeURL: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        codexHooksURL = root.appendingPathComponent("home/.codex/hooks.json")
        codexConfigURL = root.appendingPathComponent("home/.codex/config.toml")
        claudeSettingsURL = root.appendingPathComponent("home/.claude/settings.json")
        agyHooksURL = root.appendingPathComponent("home/.gemini/config/hooks.json")
        bridgeURL = root.appendingPathComponent("data/bin/saqlume-hook")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testAConfigWithoutOurHandlerIsAbsent() throws {
        try writeJSON([
            "hooks": ["PreToolUse": [["hooks": [["type": "command", "command": "/usr/bin/other"]]]]],
        ], to: claudeSettingsURL)

        let reading = makeEditor().inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .absent)
        XCTAssertEqual(reading.reasons, [])
        XCTAssertEqual(reading.configPath, claudeSettingsURL.path)
    }

    /// A file that was never written is the same answer as a file without our
    /// handler: nothing of ours stands there.
    func testAConfigThatIsNotThereIsAbsent() throws {
        let reading = makeEditor().inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .absent)
    }

    func testAFreshlyInstalledConfigIsReady() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .ready)
        XCTAssertEqual(reading.reasons, [])
    }

    /// The path inside the command used to be ignored entirely: any absolute
    /// path counted as ours. A hook left behind by an app that moved points at
    /// a bridge that is not published any more.
    func testAHandlerPointingSomewhereElseNeedsRepair() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: root.appendingPathComponent("old/saqlume-hook"))

        let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        // The status line written beside the handler names the same old
        // bridge, and a line at another bridge is a line of ours that is not
        // standing.
        XCTAssertEqual(reading.reasons, [.commandElsewhere, .statusLineMissing])
    }

    /// An older build knew fewer events. The hook it wrote still works, and
    /// still misses the word that moves a session off «waiting for you».
    func testAHandlerMissingAnEventNeedsRepair() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try removeEvent("UserPromptSubmit", from: claudeSettingsURL)

        let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        // The guard of the owner's message stood on the same event.
        XCTAssertEqual(reading.reasons, [.eventsMissing, .taskGuardMissing])
    }

    /// The hooks a build before task 130 wrote: everything but the end of a
    /// turn an API error cut and the owner's interrupt. One «Repair» writes
    /// both.
    func testAHandlerWrittenBeforeTheFailedTurnNeedsRepair() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try removeEvent("StopFailure", from: claudeSettingsURL)
        try removeEvent("Interrupt", from: claudeSettingsURL)

        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, [.eventsMissing])

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, [])
    }

    /// Installing and removing would both fail on this file, so the owner is
    /// told rather than offered a button that always refuses.
    func testAConfigThatDoesNotParseIsUnreadable() throws {
        try writeData(Data("{ not json".utf8), to: claudeSettingsURL)

        let reading = makeEditor().inspect(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .unreadable)
        XCTAssertEqual(reading.reasons, [])
    }

    /// Codex will not run a handler it has never shown its owner.
    ///
    /// Trust is recorded per handler under `[hooks.state]` in `config.toml`, and
    /// Codex says of a handler without one: «1 hook needs review before it can
    /// run». Measured 2026-09-15 through `hooks/list` on `codex app-server`: the
    /// owner's nine handlers come back `trusted`, the same nine in a home that
    /// has never been asked come back `untrusted`. Saqlume writes the handler
    /// and not the trust, so on a new installation every Codex hook stands in
    /// the file, counts as enabled, and never runs — and the panel used to call
    /// that ready.
    func testCodexHooksTheOwnerHasNotBeenShownNeedReview() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(Data("model = \"gpt-5.6-sol\"\n".utf8), to: codexConfigURL)

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        XCTAssertEqual(reading.reasons, [.hooksNotTrusted])
    }

    /// One event trusted and the rest not is the same answer as none trusted:
    /// the hook reports some of what the session does and stays silent about the
    /// rest, which is the state that reads as a working installation.
    func testCodexTrustedOnOneEventOnlyStillNeedsReview() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(Data(trustedHooksTOML(events: ["SessionStart"]).utf8), to: codexConfigURL)

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        XCTAssertEqual(reading.reasons, [.hooksNotTrusted])
    }

    func testCodexTrustedOnEveryEventIsReady() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(
            Data(trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys).utf8),
            to: codexConfigURL
        )

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .ready)
        XCTAssertEqual(reading.reasons, [])
    }

    // MARK: - The device guard

    /// The events stand and the guard does not — an installation written by a
    /// build before the guard, or one the owner trimmed by hand. The hooks
    /// report everything, and nothing answers for a command aimed at a phone
    /// someone else holds. Asynchronous, behind another matcher, or cut by the
    /// vendor before the bridge's second and a half is the same answer: the
    /// guard then runs too late to stop anything, or never, or is killed
    /// before the helper speaks.
    func testStandingHooksWithoutGuardNeedRepair() throws {
        let editor = makeEditor()
        for (name, edit) in Self.brokenGuards {
            try editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try editGuard(in: claudeSettingsURL, vendor: .claude, edit)

            let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(reading.state, .needsRepair, name)
            XCTAssertEqual(reading.reasons, [.guardMissing], name)
        }

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        XCTAssertEqual(
            editor.inspect(vendor: .claude, bridgeURL: bridgeURL).state,
            .ready,
            "the press puts it back"
        )
    }

    /// An installation of a build before the tracker's guard (task 509) or
    /// the file guard (task 579) says so, and the write that brings it to this
    /// one leaves the older guards in their places as they were: Codex keeps
    /// its owner's review of each by the place and the matcher, and only the
    /// new ones ask for a review.
    func testAnOlderInstallationGetsTheNewGuardsBesideTheOther() throws {
        let editor = makeEditor()
        let cases: [(dropped: Int, reasons: Set<HookRepairReason>)] = [
            (1, [.fileGuardMissing]), (2, [.trackerGuardMissing, .fileGuardMissing]),
        ]
        for (dropped, reasons) in cases {
            for (vendor, url) in [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)] {
                let name = "\(vendor), \(dropped)"
                let trusted = ["pre_tool_use:1:0", "stop:1:0", "user_prompt_submit:1:0"]
                    + (dropped == 1 ? ["pre_tool_use:2:0"] : [])
                try writeData(
                    Data(trustedHooksTOML(events: CodexHookAdapter.events, extra: trusted).utf8), to: codexConfigURL)
                try? FileManager.default.removeItem(at: url)
                try editor.install(vendor: vendor, bridgeURL: bridgeURL)
                var object = try XCTUnwrap(
                    try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
                var groups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
                let matchers = groups.map { $0["matcher"] as? String }
                XCTAssertEqual(matchers, [
                    nil, "Bash", DeviceGuard.trackerTools.joined(separator: "|"),
                    vendor == .claude ? "Edit|MultiEdit|Write|NotebookEdit" : "apply_patch",
                ], name)
                groups.removeLast(dropped)
                // Another's group after ours stays between the two.
                groups.append(["matcher": "Read", "hooks": [["type": "command", "command": "/usr/bin/other"]]])
                hooks["PreToolUse"] = groups
                object["hooks"] = hooks
                try writeJSON(object, to: url)
                XCTAssertEqual(Set(editor.inspect(vendor: vendor, bridgeURL: bridgeURL).reasons), reasons, name)

                try editor.install(vendor: vendor, bridgeURL: bridgeURL)

                let mended = try XCTUnwrap(
                    (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["hooks"]
                        as? [String: Any])
                let after = try XCTUnwrap(mended["PreToolUse"] as? [[String: Any]])
                XCTAssertEqual(after.count, 5, name)
                XCTAssertEqual(Array(after[..<groups.count]) as NSArray, groups as NSArray, name)
                XCTAssertEqual(
                    after[groups.count...].map { $0["matcher"] as? String }, Array(matchers.suffix(dropped)), name)
                XCTAssertEqual(
                    editor.inspect(vendor: vendor, bridgeURL: bridgeURL).reasons,
                    vendor == .codex ? [.hooksNotTrusted] : [], name)
            }
        }
    }

    /// A guard standing on another event is not the guard: it is ours to
    /// rewrite, and it answers for nothing.
    func testAGuardOnAnotherEventIsMissing() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        var moved: [String: Any]?
        try editGuard(in: claudeSettingsURL, vendor: .claude) { group in
            moved = group
            return nil
        }
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
        hooks["PostToolUse"] = (hooks["PostToolUse"] as? [Any] ?? []) + [try XCTUnwrap(moved)]
        object["hooks"] = hooks
        try writeJSON(object, to: claudeSettingsURL)

        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, [.guardMissing])
    }

    /// Codex's own: every handler trusted where it stands, and the guard gone,
    /// asynchronous, behind another matcher or under too short a timeout.
    func testCodexStandingHooksWithoutGuardNeedRepair() throws {
        let editor = makeEditor()
        try writeData(
            Data(trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys).utf8),
            to: codexConfigURL
        )
        for (name, edit) in Self.brokenGuards {
            try editor.install(vendor: .codex, bridgeURL: bridgeURL)
            try editGuard(in: codexHooksURL, vendor: .codex, edit)

            let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

            XCTAssertEqual(reading.state, .needsRepair, name)
            XCTAssertEqual(reading.reasons, [.guardMissing], name)
        }

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        XCTAssertEqual(editor.inspect(vendor: .codex, bridgeURL: bridgeURL).state, .ready, "the press puts it back")
    }

    /// The vendor's own timeout is the guard's to stand under only when it
    /// outlasts the bridge's second and a half: none at all leaves the
    /// vendor's default, two seconds clears it, and the press writes five
    /// back over anything shorter.
    func testAGuardTimeoutLongEnoughStands() throws {
        let editor = makeEditor()
        let timeouts: [(String, Any?)] = [("none", nil), ("two", 2), ("two and a half", 2.5)]
        for (name, timeout) in timeouts {
            try editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try editGuard(in: claudeSettingsURL, vendor: .claude) { group in
                Self.editingHandler(of: group) { $0["timeout"] = timeout }
            }

            XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, [], name)
        }

        try editGuard(in: claudeSettingsURL, vendor: .claude) { group in
            Self.editingHandler(of: group) { $0["timeout"] = 1 }
        }
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, [.guardMissing])
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        var timeout: Any?
        try editGuard(in: claudeSettingsURL, vendor: .claude) { group in
            timeout = (group["hooks"] as? [[String: Any]])?.first?["timeout"]
            return group
        }
        XCTAssertEqual(timeout as? Int, 5, "the press rewrites the timeout")
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).state, .ready)
    }

    /// The guard written into a Codex installation the owner had already
    /// trusted is a handler Codex has not shown him, so it will not run. That
    /// is the fault the panel already has a row and a banner for — trust it in
    /// `/hooks` — and not a missing guard, which a press here would only write
    /// again.
    func testCodexGuardNotYetTrustedIsUntrustedNotMissing() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(
            Data(trustedHooksTOML(events: CodexHookAdapter.events).utf8),
            to: codexConfigURL
        )

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        XCTAssertEqual(reading.reasons, [.hooksNotTrusted])
    }

    /// Trust is read where each handler of ours stands, not at the first
    /// group of its event: an owner's own `PreToolUse` hook ahead of ours
    /// moves our event handler to the second group and the guards to the
    /// third and fourth, and his trusted hook in the first place says nothing
    /// about any.
    func testCodexTrustIsReadWhereEachHandlerStands() throws {
        try writeJSON([
            "hooks": ["PreToolUse": [[
                "matcher": "Bash",
                "hooks": [["type": "command", "command": "/usr/local/bin/mine"]],
            ]]],
        ], to: codexHooksURL)
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        let others = CodexHookAdapter.events.filter { $0 != "PreToolUse" }

        try writeData(Data(trustedHooksTOML(events: CodexHookAdapter.events).utf8), to: codexConfigURL)
        XCTAssertEqual(editor.inspect(vendor: .codex, bridgeURL: bridgeURL).reasons, [.hooksNotTrusted])

        try writeData(
            Data(trustedHooksTOML(
                events: others,
                extra: ["pre_tool_use:1:0", "pre_tool_use:2:0", "pre_tool_use:3:0", "pre_tool_use:4:0", "stop:1:0",
                    "user_prompt_submit:1:0"]
            ).utf8),
            to: codexConfigURL
        )
        XCTAssertEqual(editor.inspect(vendor: .codex, bridgeURL: bridgeURL).reasons, [])
    }

    /// The summary's stop guard (`SummaryStopGuard`) gone, asynchronous,
    /// behind a matcher or cut before it answers is a reason of its own: the
    /// device guard still stands, and the panel says which one is missing.
    func testStandingHooksWithoutStopGuardNeedRepair() throws {
        let editor = makeEditor()
        try writeData(
            Data(trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys).utf8),
            to: codexConfigURL
        )
        let broken: [(String, ([String: Any]) -> [String: Any]?)] = [
            ("missing", { _ in nil }),
            ("async", { group in Self.editingHandler(of: group) { $0["async"] = true } }),
            ("a matcher", { group in
                var group = group
                group["matcher"] = "*"
                return group
            }),
            ("a one-second timeout", { group in Self.editingHandler(of: group) { $0["timeout"] = 1 } }),
        ]
        for (vendor, url) in [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)] {
            for (name, edit) in broken {
                try editor.install(vendor: vendor, bridgeURL: bridgeURL)
                try editGuard(in: url, vendor: vendor, event: "Stop", edit)

                let reading = editor.inspect(vendor: vendor, bridgeURL: bridgeURL)

                XCTAssertEqual(reading.state, .needsRepair, "\(vendor), \(name)")
                XCTAssertEqual(reading.reasons, [.stopGuardMissing], "\(vendor), \(name)")
            }

            try editor.install(vendor: vendor, bridgeURL: bridgeURL)
            XCTAssertEqual(editor.inspect(vendor: vendor, bridgeURL: bridgeURL).state, .ready, "\(vendor)")
        }
    }

    /// Claude Code's picker guard (`PickerGuard`) gone, asynchronous, behind
    /// another tool or cut before it answers is a reason of its own; the
    /// group it stands in is the picker's alone, with its day's timeout.
    func testStandingHooksWithoutPickerGuardNeedRepair() throws {
        let editor = makeEditor()
        for (name, edit) in Self.brokenGuards {
            try editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try editGuard(in: claudeSettingsURL, vendor: .claude, event: "PermissionRequest", edit)

            let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(reading.state, .needsRepair, name)
            XCTAssertEqual(reading.reasons, [.questionGuardMissing], name)
        }

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).state, .ready)
        var group: [String: Any]?
        try editGuard(in: claudeSettingsURL, vendor: .claude, event: "PermissionRequest") {
            group = $0
            return $0
        }
        XCTAssertEqual(group?["matcher"] as? String, ClaudeHookAdapter.questionGuardMatcher)
        let handler = (group?["hooks"] as? [[String: Any]])?.first
        XCTAssertEqual(handler?["timeout"] as? Int, 86_400)
        XCTAssertNil(handler?["async"])
    }

    /// The picker guard of a build before the answers to questions of
    /// permission stands behind the picker alone: short of the question
    /// guard, named so, and a repair writes the group anew in its place.
    /// The owner's task 195, `design-2.md`, «Починка хуков».
    func testAPickerGuardBehindThePickerAloneIsRepairedInItsPlace() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try editGuard(in: claudeSettingsURL, vendor: .claude, event: "PermissionRequest") { group in
            var group = group
            group["matcher"] = "AskUserQuestion"
            return group
        }
        func groups() throws -> [[String: Any]] {
            let object = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
            )
            return try XCTUnwrap((object["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])
        }
        let before = try groups()
        let place = try XCTUnwrap(before.firstIndex { $0["matcher"] as? String == "AskUserQuestion" })

        let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)
        XCTAssertEqual(reading.state, .needsRepair)
        XCTAssertEqual(reading.reasons, [.questionGuardMissing])

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        let after = try groups()
        XCTAssertEqual(after.count, before.count, "written anew, not added")
        XCTAssertEqual(after[place]["matcher"] as? String, ClaudeHookAdapter.questionGuardMatcher)
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).state, .ready)
    }

    /// Codex gets no picker guard, and a hook without one is not short of
    /// it.
    func testCodexIsNotShortOfAPickerGuard() throws {
        let editor = makeEditor()
        try writeData(
            Data(trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys).utf8),
            to: codexConfigURL
        )
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(editor.inspect(vendor: .codex, bridgeURL: bridgeURL).reasons, [])
        let hooks = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: codexHooksURL)) as? [String: Any]
        )["hooks"] as? [String: Any]
        let groups = hooks?["PermissionRequest"] as? [[String: Any]] ?? []
        XCTAssertFalse(groups.contains { ($0["matcher"] as? String)?.contains("AskUserQuestion") == true })
    }

    /// agy has no guard, and a hook without one is not short of it.
    func testAgyIsNotShortOfAGuard() throws {
        let editor = makeEditor()
        try editor.install(vendor: .agy, bridgeURL: bridgeURL)

        XCTAssertEqual(editor.inspect(vendor: .agy, bridgeURL: bridgeURL).reasons, [])
    }

    /// The hooks stand and Claude Code's status line does not run our bridge
    /// — the user's own line written back by `/statusline`, ours at another
    /// bridge, ours under a type Claude Code does not run, or none at all —
    /// so the limits do not arrive, and one press wraps the line again.
    func testStandingHooksWithoutOurStatusLineNeedRepair() throws {
        let editor = makeEditor()
        let ours = HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: nil)
        let lines: [(String, Any?)] = [
            ("the user's own", ["type": "command", "command": "~/.claude/statusline.sh"]),
            ("ours at another bridge", [
                "type": "command",
                "command": HookConfigurationEditor.statusLineCommand(
                    bridgeURL: root.appendingPathComponent("old/saqlume-hook"),
                    then: "~/.claude/statusline.sh"
                ),
            ]),
            ("ours without its type", ["command": ours]),
            ("none", nil),
        ]
        for (name, line) in lines {
            try editor.install(vendor: .claude, bridgeURL: bridgeURL)
            var settings = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
            )
            settings["statusLine"] = line
            try writeJSON(settings, to: claudeSettingsURL)

            let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(reading.state, .needsRepair, name)
            XCTAssertEqual(reading.reasons, [.statusLineMissing], name)
        }

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        XCTAssertEqual(editor.inspect(vendor: .claude, bridgeURL: bridgeURL).state, .ready)
    }

    /// A user's line with a mark beside a quote — after one, first, or a
    /// prepended one last — is wrapped into a line that stands. Read by
    /// characters, our own wrapper around it read as someone else's and the
    /// row asked for a repair that could never lift it.
    func testAWrappedLineWithMarksAtItsQuotesStands() throws {
        for users in ["x'\u{301}y", "\u{301}x", "x\u{600}"] {
            try writeJSON(["statusLine": ["type": "command", "command": users]], to: claudeSettingsURL)
            let editor = makeEditor()

            try editor.install(vendor: .claude, bridgeURL: bridgeURL)

            let reading = editor.inspect(vendor: .claude, bridgeURL: bridgeURL)
            XCTAssertEqual(reading.state, .ready, users.unicodeScalars.map { "\($0.value)" }.joined(separator: " "))
            XCTAssertEqual(reading.reasons, [])
        }
    }

    /// Without a hook of ours there is nothing of ours to repair, whatever
    /// the status line says: the answer stays «not installed».
    func testAStatusLineWithoutHooksIsAbsent() throws {
        let lines: [[String: Any]] = [
            ["type": "command", "command": "~/.claude/statusline.sh"],
            ["type": "command", "command": HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: nil)],
        ]
        for line in lines {
            try writeJSON(["statusLine": line], to: claudeSettingsURL)

            let reading = makeEditor().inspect(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(reading.state, .absent)
            XCTAssertEqual(reading.reasons, [])
        }
    }

    /// The status line is Claude Code's: Codex and agy are never short of it.
    func testOnlyClaudeIsShortOfAStatusLine() throws {
        let editor = makeEditor()
        for vendor in [AgentVendor.codex, .agy] {
            try editor.install(vendor: vendor, bridgeURL: bridgeURL)

            XCTAssertFalse(
                editor.inspect(vendor: vendor, bridgeURL: bridgeURL).reasons.contains(.statusLineMissing),
                "\(vendor)"
            )
        }
    }

    /// The panel asks what stands in the configurations when it connects, when
    /// the owner opens the page, and right after a button here. A hook that
    /// stops running while the panel simply sits there — Codex given a handler
    /// it has not been shown, an owner editing his own file — would go unsaid
    /// until one of those happened, and an application left up for a week meets
    /// none of them. So every snapshot carries a word for «the files are not
    /// what they were», and the panel asks again only when they are not.
    ///
    /// Written against the real stamp rather than a substituted one: a stamp
    /// every case hands in is a stamp nobody has watched compute.
    func testTheConfigurationStampMovesWithTheFilesAndOnlyWithThem() throws {
        let editor = makeEditor()
        let empty = editor.configurationStamp()
        XCTAssertFalse(empty.isEmpty, "a machine with no configuration still has an answer")
        XCTAssertEqual(empty, editor.configurationStamp(), "nothing moved, nothing changed")

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        let installed = editor.configurationStamp()
        XCTAssertNotEqual(installed, empty, "a file that appeared is a file that moved")
        XCTAssertEqual(installed, editor.configurationStamp())

        try writeData(Data("model = \"gpt-5.6-sol\"\n".utf8), to: codexConfigURL)
        let edited = editor.configurationStamp()
        XCTAssertNotEqual(edited, installed, "the file the owner edits is one of the four")

        try editor.install(vendor: .agy, bridgeURL: bridgeURL)
        XCTAssertNotEqual(editor.configurationStamp(), edited, "and so are the other three")
    }

    /// The helper is one process for days, and the stamp is read from the same
    /// four URLs every five seconds. `URL.resourceValues` answers from a cache
    /// once it has answered, so a stamp built that way is computed once and
    /// repeated for the life of the process — measured on the owner's machine
    /// 2026-09-15: his `config.toml` was rewritten at 15:15:08 and the stamp
    /// did not move, while a helper started afterwards read a different one.
    /// The case that shipped it missed this by writing each file once.
    func testTheConfigurationStampIsReadAgainRatherThanRemembered() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(Data("model = \"gpt-5.6-sol\"\n".utf8), to: codexConfigURL)
        let first = editor.configurationStamp()

        for step in 1...3 {
            try writeData(
                Data("model = \"gpt-5.6-sol\"\n# \(String(repeating: "x", count: step))\n".utf8),
                to: codexConfigURL
            )
            XCTAssertNotEqual(
                editor.configurationStamp(),
                first,
                "the file moved for the \(step) time and the stamp stayed"
            )
        }
    }

    func testCodexHooksTurnedOffExplicitlyNeedRepair() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        // Shown to Codex, so the one fault here is the switch and not the review.
        let trusted = trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys)
        try writeData(Data(("[features]\nhooks = false\n" + trusted).utf8), to: codexConfigURL)

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .needsRepair)
        XCTAssertEqual(reading.reasons, [.hooksDisabledInConfig])
    }

    /// The state on the owner's own machine, and the reason this case exists:
    /// his `config.toml` has no `[features]` section at all while his Codex
    /// hooks are written and working. The installer never adds the key either —
    /// it only turns an explicit `false` around. Calling a missing key a fault
    /// would declare a working installation broken.
    func testCodexWithoutTheFeatureKeyIsReady() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        // The handlers are shown to Codex here, which is the other half of a
        // working installation and has a case of its own above.
        let trusted = trustedHooksTOML(events: CodexHookAdapter.events, extra: Self.codexGuardKeys)
        try writeData(Data(("model = \"gpt-5.6-sol\"\n" + trusted).utf8), to: codexConfigURL)

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .ready)
        XCTAssertEqual(reading.reasons, [])
    }

    func testACodexConfigThatDoesNotParseIsUnreadable() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        try writeData(Data("[features\nhooks = true\n".utf8), to: codexConfigURL)

        let reading = editor.inspect(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(reading.state, .unreadable)
    }

    // MARK: - The bridge, which the manager owns and the editor never sees

    func testAPublishedBridgeThatMatchesTheBundleIsReady() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.state, .ready)
        XCTAssertEqual(state.reasons, [])
        XCTAssertEqual(state.vendor, .claude)
        XCTAssertEqual(state.configPath, claudeSettingsURL.path)
    }

    /// The case measured on the owner's machine: the configuration is perfect
    /// and the bridge under it is three days old, because publishing happens
    /// only when a button is pressed.
    func testABridgeOlderThanTheBundleNeedsRepair() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.state, .needsRepair)
        XCTAssertEqual(state.reasons, [.bridgeStale])
    }

    func testAMissingBridgeNeedsRepair() throws {
        let manager = try makeManager(published: nil, shipped: "hook-binary")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.state, .needsRepair)
        XCTAssertEqual(state.reasons, [.bridgeMissing])
    }

    /// A hook that is not installed says so and nothing else. Complaining about
    /// the bridge under a hook that does not exist would put a «Repair» button
    /// where «Install» belongs.
    func testAnAbsentHookSaysNothingAboutTheBridge() throws {
        let manager = try makeManager(published: nil, shipped: "hook-binary")

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.state, .absent)
        XCTAssertEqual(state.reasons, [])
    }

    /// Both halves at once, in the order the vocabulary declares them, so the
    /// panel can print them without sorting and two runs read the same.
    func testEveryReasonThatHoldsIsReportedInTheOrderOfTheVocabulary() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try removeEvent("UserPromptSubmit", from: claudeSettingsURL)
        try editGuard(in: claudeSettingsURL, vendor: .claude) { _ in nil }

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.reasons, [.bridgeStale, .eventsMissing, .guardMissing, .taskGuardMissing])
    }

    /// The status line is said after the guards, the way the vocabulary
    /// declares it.
    func testAMissingStatusLineIsReportedAfterTheGuards() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try editGuard(in: claudeSettingsURL, vendor: .claude, event: "PermissionRequest") { _ in nil }
        var settings = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        settings.removeValue(forKey: "statusLine")
        try writeJSON(settings, to: claudeSettingsURL)
        try editGuard(in: claudeSettingsURL, vendor: .claude) { _ in nil }

        let state = manager.manager.state(vendor: .claude)

        XCTAssertEqual(state.reasons, [.guardMissing, .questionGuardMissing, .statusLineMissing])
    }

    // MARK: - The hooks and the bridge during a swap

    /// Task 481: a question asked while the bridge was swapped went past its
    /// guard, for the hooks were out of the settings meanwhile and the file
    /// was gone for a moment. Both stand at every step of a swap now, a
    /// refused one included.
    func testTheHooksAndTheBridgeStandThroughoutASwap() throws {
        let presses: [(name: String, act: (StableHookManager) throws -> Void)] = [
            ("mend", { _ = try $0.mendBridge() }),
            ("press", { try $0.install(vendor: .codex) }),
        ]
        for (name, act) in presses {
            for refused in [false, true] {
                let case_ = "\(name), refused: \(refused)"
                let sourceURL = root.appendingPathComponent("bundle/saqlume-hook")
                try writeExecutable("hook-binary-rebuilt", to: sourceURL)
                try writeExecutable("hook-binary", to: bridgeURL)
                for vendor in AgentVendor.installationOrder {
                    try makeEditor().install(vendor: vendor, bridgeURL: bridgeURL)
                }
                let settings = [codexHooksURL!, claudeSettingsURL!, agyHooksURL!]
                let before = try settings.map { try Data(contentsOf: $0) }
                let seen = SwapSightings { [bridgeURL = bridgeURL!, editor = makeEditor()] in
                    let standing = try? editor.installedVendors(bridgeURL: bridgeURL)
                    return standing == Set(AgentVendor.installationOrder)
                        && access(bridgeURL.path, X_OK) == 0
                }
                let manager = StableHookManager(
                    sourceURL: sourceURL,
                    destinationURL: bridgeURL,
                    editor: WatchedHookEditor(editor: makeEditor(), after: seen.look),
                    prewarm: { _ in
                        seen.look()
                        return refused ? 1 : 0
                    }
                )

                do {
                    try act(manager)
                    XCTAssertFalse(refused, case_)
                } catch {
                    XCTAssertTrue(refused, "\(case_): \(error)")
                }

                XCTAssertGreaterThan(seen.looks, 0, case_)
                XCTAssertEqual(seen.missing, 0, case_)
                XCTAssertEqual(try settings.map { try Data(contentsOf: $0) }, before, case_)
                XCTAssertEqual(
                    try Data(contentsOf: bridgeURL),
                    Data((refused ? "hook-binary" : "hook-binary-rebuilt").utf8),
                    case_
                )
                XCTAssertEqual(
                    try FileManager.default.contentsOfDirectory(atPath: bridgeURL.deletingLastPathComponent().path),
                    ["saqlume-hook"],
                    "\(case_): nothing left beside the bridge"
                )
            }
        }
    }

    /// The file itself is changed by one rename over the old one: a process
    /// that looks for it all the while never finds it gone.
    func testTheBridgeIsNeverGoneWhileItIsSwapped() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        let sourceURL = root.appendingPathComponent("bundle/saqlume-hook")
        let seen = SwapSightings { [bridgeURL = bridgeURL!] in access(bridgeURL.path, X_OK) == 0 }
        let watching = expectation(description: "the watch ended")
        Thread.detachNewThread {
            while !seen.isOver { seen.look() }
            watching.fulfill()
        }

        for round in 0..<200 {
            try writeExecutable("hook-binary-\(round)", to: sourceURL)
            XCTAssertTrue(try manager.manager.mendBridge())
        }

        seen.end()
        wait(for: [watching], timeout: 10)
        XCTAssertGreaterThan(seen.looks, 200)
        XCTAssertEqual(seen.missing, 0)
    }

    // MARK: - The status line around a bridge swap

    /// A bridge republished under Claude's hooks is not the owner's press:
    /// his own line, put back by hand or by `/statusline`, stays his, and the
    /// row goes on asking for the one press that wraps it.
    func testMendingTheBridgeLeavesTheUsersStatusLineAsItStands() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try setStatusLine(Self.usersLine)
        let before = try statusLineBytes()

        XCTAssertTrue(try manager.manager.mendBridge())

        XCTAssertEqual(try Data(contentsOf: bridgeURL), Data("hook-binary-rebuilt".utf8), "the bridge was mended")
        XCTAssertEqual(try statusLineBytes(), before)
        XCTAssertEqual(manager.manager.state(vendor: .claude).reasons, [.statusLineMissing])
    }

    /// An installation of a build before `PostToolUseFailure` misses the
    /// event, and the new build's bridge, published by the helper itself,
    /// puts it in: nobody presses **Repair** for it (the review of task 195,
    /// Minor-6).
    func testMendingTheBridgeAddsAnEventTheOldInstallationMissed() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        var settings = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        var hooks = try XCTUnwrap(settings["hooks"] as? [String: Any])
        XCTAssertNotNil(hooks.removeValue(forKey: "PostToolUseFailure"))
        settings["hooks"] = hooks
        try writeJSON(settings, to: claudeSettingsURL)
        XCTAssertTrue(manager.manager.state(vendor: .claude).reasons.contains(.eventsMissing))

        XCTAssertTrue(try manager.manager.mendBridge())

        let mended = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        XCTAssertNotNil((mended["hooks"] as? [String: Any])?["PostToolUseFailure"])
        XCTAssertFalse(manager.manager.state(vendor: .claude).reasons.contains(.eventsMissing))
    }

    /// The guard before the owner's message (task 612), which stands on an
    /// event of its own: an installation of a build before it says so, and
    /// the helper adds it by itself after the event's own handler, whose group
    /// stays as it was, for Codex keeps its trust by the place and the words.
    func testMendingAddsTheTaskGuardBesideTheEventsHandler() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        let files = [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)]
        func groups(_ url: URL) throws -> [[String: Any]] {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            return try XCTUnwrap((object?["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]])
        }
        var before: [AgentVendor: [String: Any]] = [:]
        for (vendor, url) in files {
            try manager.editor.install(vendor: vendor, bridgeURL: bridgeURL)
            XCTAssertEqual(try groups(url).count, 2, "\(vendor)")
            before[vendor] = try groups(url)[0]
            try editGuard(in: url, vendor: vendor, event: "UserPromptSubmit") { _ in nil }
            XCTAssertEqual(try groups(url).count, 1, "\(vendor)")
            XCTAssertTrue(manager.manager.state(vendor: vendor).reasons.contains(.taskGuardMissing), "\(vendor)")
        }

        XCTAssertTrue(try manager.manager.mendBridge())

        for (vendor, url) in files {
            XCTAssertFalse(manager.manager.state(vendor: vendor).reasons.contains(.taskGuardMissing), "\(vendor)")
            let mended = try groups(url)
            XCTAssertEqual(mended.count, 2, "\(vendor)")
            XCTAssertEqual(mended[0] as NSDictionary, try XCTUnwrap(before[vendor]) as NSDictionary, "\(vendor)")
            let handler = try XCTUnwrap((mended[1]["hooks"] as? [[String: Any]])?.first)
            XCTAssertNil(mended[1]["matcher"], "\(vendor)")
            XCTAssertEqual(handler["timeout"] as? Int, 5, "\(vendor)")
            XCTAssertNil(handler["async"], "it must answer before the session begins, \(vendor)")
        }
        XCTAssertFalse(try manager.manager.mendBridge(), "nothing left to mend")
    }

    /// The same for a guard an older build did not know (tasks 509 and
    /// 579) under a bridge that is this build's already, where nothing else would write the entries: in
    /// every vendor's file, once.
    func testMendingAddsANewGuardUnderACurrentBridge() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        let files = [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)]
        for reason in [HookRepairReason.trackerGuardMissing, .fileGuardMissing] {
            for (vendor, url) in files {
                let matcher = reason == .trackerGuardMissing ? ClaudeHookAdapter.trackerGuardMatcher
                    : vendor == .claude ? ClaudeHookAdapter.fileGuardMatcher : CodexHookAdapter.fileGuardMatcher
                try manager.editor.install(vendor: vendor, bridgeURL: bridgeURL)
                var object = try XCTUnwrap(
                    try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
                var groups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
                groups.removeAll { $0["matcher"] as? String == matcher }
                hooks["PreToolUse"] = groups
                object["hooks"] = hooks
                try writeJSON(object, to: url)
                XCTAssertTrue(manager.manager.state(vendor: vendor).reasons.contains(reason), "\(vendor)")
            }

            XCTAssertTrue(try manager.manager.mendBridge())

            for (vendor, _) in files {
                XCTAssertFalse(manager.manager.state(vendor: vendor).reasons.contains(reason), "\(vendor)")
            }
            XCTAssertFalse(try manager.manager.mendBridge(), "nothing left to mend")
        }
    }

    /// Hooks the owner switched off in `config.toml` stay off: the helper
    /// writes nothing there by itself, neither for the new guard nor with a
    /// bridge it swaps, nor by a press on another vendor's row. The press on
    /// Codex's own switches them on (the review of task 509).
    func testHooksSwitchedOffAreNotSwitchedOnByAMend() throws {
        let off = "[features]\nhooks = false\n"
        for shipped in ["hook-binary", "hook-binary-rebuilt"] {
            let manager = try makeManager(published: "hook-binary", shipped: shipped)
            for vendor in [AgentVendor.claude, .codex] {
                try manager.editor.install(vendor: vendor, bridgeURL: bridgeURL)
            }
            var object = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: Data(contentsOf: codexHooksURL)) as? [String: Any])
            var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
            var groups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
            groups.removeLast()
            hooks["PreToolUse"] = groups
            object["hooks"] = hooks
            try writeJSON(object, to: codexHooksURL)
            try writeData(Data(off.utf8), to: codexConfigURL)
            let entries = try Data(contentsOf: codexHooksURL)

            XCTAssertEqual(try manager.manager.mendBridge(), shipped != "hook-binary", shipped)
            XCTAssertEqual(try Data(contentsOf: bridgeURL), Data(shipped.utf8), shipped)
            XCTAssertFalse(try manager.manager.mendBridge(), "once, \(shipped)")
            try manager.manager.install(vendor: .claude)

            XCTAssertEqual(try String(contentsOf: codexConfigURL, encoding: .utf8), off, shipped)
            XCTAssertEqual(try Data(contentsOf: codexHooksURL), entries, shipped)

            try manager.manager.install(vendor: .codex)
            XCTAssertFalse(
                manager.manager.state(vendor: .codex).reasons.contains(.hooksDisabledInConfig), shipped)
            XCTAssertFalse(manager.manager.state(vendor: .codex).reasons.contains(.trackerGuardMissing), shipped)
        }
    }

    /// A vendor whose hooks the owner took out gets no guard by a mend.
    func testMendingGivesNoTrackerGuardToAVendorWithoutHooks() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertFalse(try manager.manager.mendBridge())

        XCTAssertFalse(FileManager.default.fileExists(atPath: codexHooksURL.path))
    }

    /// Ours stays ours across a mend, with the line it holds; ours naming
    /// another bridge is moved to this one, so it does not run a bridge the
    /// hooks have left.
    func testMendingTheBridgeKeepsOurStatusLineAndMovesItHere() throws {
        let old = root.appendingPathComponent("old/saqlume-hook")
        for standing in [bridgeURL!, old] {
            let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
            try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try setStatusLine(Self.ours(at: standing))

            XCTAssertTrue(try manager.manager.mendBridge(), standing.path)

            let line = try XCTUnwrap(readStatusLine())
            XCTAssertEqual(
                line["command"] as? String,
                HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: Self.usersCommand),
                standing.path
            )
            XCTAssertEqual(line["padding"] as? Int, 0, standing.path)
            XCTAssertEqual(manager.manager.state(vendor: .claude).reasons, [], standing.path)
        }
    }

    /// «Install» on Codex's row republishes a stale bridge, and brings Claude's
    /// hooks to this build with it. Claude's status line is not what the
    /// owner pressed for.
    func testInstallingCodexOverAStaleBridgeLeavesClaudesStatusLine() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt")
        try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
        try setStatusLine(Self.usersLine)
        let before = try statusLineBytes()

        try manager.manager.install(vendor: .codex)

        XCTAssertEqual(try statusLineBytes(), before)
        XCTAssertEqual(manager.manager.state(vendor: .claude).reasons, [.statusLineMissing])
    }

    /// «Repair» on Claude Code's row is the press that wraps the line: over
    /// a bridge that is this build's and over one it republishes.
    func testRepairingClaudeWrapsTheUsersStatusLine() throws {
        for shipped in ["hook-binary", "hook-binary-rebuilt"] {
            let manager = try makeManager(published: "hook-binary", shipped: shipped)
            try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try setStatusLine(Self.usersLine)

            try manager.manager.install(vendor: .claude)

            let line = try XCTUnwrap(readStatusLine())
            XCTAssertEqual(
                line["command"] as? String,
                HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: Self.usersCommand),
                shipped
            )
            XCTAssertEqual(line["padding"] as? Int, 0, shipped)
            XCTAssertEqual(manager.manager.state(vendor: .claude).state, .ready, shipped)
        }
    }

    /// A swap that fails and is rolled back leaves the line as it found it,
    /// whoever asked: the helper's mend, a press on another row, or the
    /// press on Claude's own.
    func testAFailedSwapLeavesClaudesStatusLineAsItWas() throws {
        let lines: [(String, [String: Any])] = [
            ("the user's own", Self.usersLine),
            ("ours at another bridge", Self.ours(at: root.appendingPathComponent("old/saqlume-hook"))),
        ]
        for (name, line) in lines {
            for (press, act) in Self.presses {
                let manager = try makeManager(
                    published: "hook-binary", shipped: "hook-binary-rebuilt",
                    prewarm: { _ in throw StableHookError.prewarmFailed }
                )
                try manager.editor.install(vendor: .claude, bridgeURL: bridgeURL)
                try setStatusLine(line)
                let before = try statusLineBytes()

                XCTAssertThrowsError(try act(manager.manager), "\(name), \(press)") {
                    XCTAssertEqual($0 as? StableHookError, .prewarmFailed, "\(name), \(press)")
                }

                XCTAssertEqual(try statusLineBytes(), before, "\(name), \(press)")
                XCTAssertEqual(try Data(contentsOf: bridgeURL), Data("hook-binary".utf8), "\(name), \(press)")
            }
        }
    }

    /// The press on Claude's row fails after Claude's hooks went back in —
    /// agy's file refuses its write — and the rollback leaves the line as it
    /// was before the press, ours at its old bridge included.
    func testAPressFailingAfterClaudesHooksLeavesItsStatusLineAsItWas() throws {
        let writes = AgyWriteCounter(agyHooksURL: agyHooksURL, failing: 1)
        let editor = HookConfigurationEditor(
            codexHooksURL: codexHooksURL,
            codexConfigURL: codexConfigURL,
            claudeSettingsURL: claudeSettingsURL,
            agyHooksURL: agyHooksURL,
            now: { Date(timeIntervalSince1970: 1_787_318_055) },
            beforeReplace: writes.call
        )
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary-rebuilt", editor: editor)
        try makeEditor().install(vendor: .claude, bridgeURL: bridgeURL)
        // As an older build wrote it: what this one writes there differs.
        try makeEditor().install(vendor: .agy, bridgeURL: root.appendingPathComponent("old/saqlume-hook"))
        let agy = try Data(contentsOf: agyHooksURL)
        try setStatusLine(Self.ours(at: root.appendingPathComponent("old/saqlume-hook")))
        let before = try statusLineBytes()

        XCTAssertThrowsError(try manager.manager.install(vendor: .claude))

        XCTAssertEqual(writes.count, 1, "refused, and nothing taken off to be put back")
        XCTAssertEqual(try Data(contentsOf: agyHooksURL), agy)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: bridgeURL.deletingLastPathComponent().path),
            ["saqlume-hook"]
        )
        XCTAssertEqual(try statusLineBytes(), before)
        XCTAssertEqual(try Data(contentsOf: bridgeURL), Data("hook-binary".utf8))
    }

    private static let usersCommand = "~/.claude/statusline.sh"

    /// The owner's own line, with keys Claude Code reads beside it.
    private static var usersLine: [String: Any] { [
        "type": "command", "command": usersCommand, "padding": 0, "refreshInterval": 5,
    ] }

    /// Ours at `bridge`, holding the owner's line.
    private static func ours(at bridge: URL) -> [String: Any] {
        [
            "type": "command",
            "command": HookConfigurationEditor.statusLineCommand(bridgeURL: bridge, then: usersCommand),
            "padding": 0,
        ]
    }

    /// Everything that republishes the bridge: the helper's mend, a press on
    /// another agent's row, and the press on Claude's own.
    private static var presses: [(String, (StableHookManager) throws -> Void)] { [
        ("mend", { _ = try $0.mendBridge() }),
        ("Codex's press", { try $0.install(vendor: .codex) }),
        ("Claude's press", { try $0.install(vendor: .claude) }),
    ] }

    private func readStatusLine() throws -> [String: Any]? {
        let settings = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        return settings["statusLine"] as? [String: Any]
    }

    /// The status line as it stands, keys sorted: equal bytes are the same
    /// line.
    private func statusLineBytes() throws -> Data {
        try JSONSerialization.data(withJSONObject: try XCTUnwrap(readStatusLine()), options: [.sortedKeys])
    }

    private func setStatusLine(_ line: [String: Any]) throws {
        var settings = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: claudeSettingsURL)) as? [String: Any]
        )
        settings["statusLine"] = line
        try writeJSON(settings, to: claudeSettingsURL)
    }

    // MARK: - Support

    /// What Codex writes into `config.toml` when its owner trusts a handler:
    /// one table per handler, keyed by the file it stands in, the event in
    /// snake case, and the two indices of the matcher group and the handler
    /// inside it. Each event's handler stands at `0:0` in a file Saqlume wrote
    /// alone; `extra` names handlers that stand elsewhere, as
    /// `event:group:handler`.
    private func trustedHooksTOML(events: [String], extra: [String] = []) -> String {
        let hash = String(repeating: "0", count: 64)
        let keys = events.map { event in
            let snake = event.reduce(into: "") { result, character in
                if character.isUppercase, !result.isEmpty { result.append("_") }
                result.append(contentsOf: character.lowercased())
            }
            return "\(snake):0:0"
        } + extra
        return keys.map { key in
            """
            [hooks.state."\(codexHooksURL.path):\(key)"]
            trusted_hash = "sha256:\(hash)"
            """
        }.joined(separator: "\n") + "\n"
    }

    /// Where the guards stand in a Codex file Saqlume wrote alone: the groups
    /// of `PreToolUse` from the second to the fourth and the second of
    /// `Stop`, after the event handler.
    private static let codexGuardKeys = [
        "pre_tool_use:1:0", "pre_tool_use:2:0", "pre_tool_use:3:0", "stop:1:0", "user_prompt_submit:1:0",
    ]

    /// Rewrites the group holding our guard on `event`, or takes it out for
    /// `nil`. Of those on `PreToolUse` it is the device guard's.
    private func editGuard(
        in url: URL,
        vendor: AgentVendor,
        event: String = "PreToolUse",
        _ edit: ([String: Any]) -> [String: Any]?
    ) throws {
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
        var groups = try XCTUnwrap(hooks[event] as? [[String: Any]])
        let index = try XCTUnwrap(groups.firstIndex { group in
            ![
                ClaudeHookAdapter.trackerGuardMatcher, ClaudeHookAdapter.fileGuardMatcher,
                CodexHookAdapter.fileGuardMatcher,
            ].contains(group["matcher"] as? String)
                && (group["hooks"] as? [[String: Any]] ?? []).contains {
                    ($0["command"] as? String)?.hasSuffix(" --guard --vendor \(vendor.rawValue)") == true
                }
        }, "no guard to edit")
        if let edited = edit(groups[index]) {
            groups[index] = edited
        } else {
            groups.remove(at: index)
        }
        hooks[event] = groups
        object["hooks"] = hooks
        try writeJSON(object, to: url)
    }

    /// Every way a guard of ours stands and stops nothing, by name.
    private static var brokenGuards: [(String, ([String: Any]) -> [String: Any]?)] { [
        ("missing", { _ in nil }),
        ("async", { group in editingHandler(of: group) { $0["async"] = true } }),
        ("another matcher", { group in
            var group = group
            group["matcher"] = "*"
            return group
        }),
        ("no matcher", { group in
            var group = group
            group.removeValue(forKey: "matcher")
            return group
        }),
        ("a one-second timeout", { group in editingHandler(of: group) { $0["timeout"] = 1 } }),
        ("a timeout that is not a number", { group in editingHandler(of: group) { $0["timeout"] = "5" } }),
    ] }

    private static func editingHandler(
        of group: [String: Any],
        _ edit: (inout [String: Any]) -> Void
    ) -> [String: Any] {
        var group = group
        var handlers = group["hooks"] as? [[String: Any]] ?? []
        edit(&handlers[0])
        group["hooks"] = handlers
        return group
    }

    private func makeEditor() -> HookConfigurationEditor {
        HookConfigurationEditor(
            codexHooksURL: codexHooksURL,
            codexConfigURL: codexConfigURL,
            claudeSettingsURL: claudeSettingsURL,
            agyHooksURL: agyHooksURL,
            now: { Date(timeIntervalSince1970: 1_787_318_055) }
        )
    }

    // MARK: - The MCP server, published beside the bridge

    /// Agents' MCP configurations name the published copy, never the bundle's:
    /// the app may be moved or replaced, and a configuration pointing into it
    /// would break with it.
    func testTheMCPServerIsPublishedBesideTheBridge() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try writeExecutable("mcp-binary", to: root.appendingPathComponent("bundle/saqlume-mcp"))

        XCTAssertTrue(try manager.manager.publishMCP())

        let published = root.appendingPathComponent("data/bin/saqlume-mcp")
        XCTAssertEqual(manager.manager.mcpURL, published)
        XCTAssertEqual(try Data(contentsOf: published), Data("mcp-binary".utf8))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: published.path))
        XCTAssertFalse(try manager.manager.publishMCP(), "the same build publishes nothing twice")
    }

    func testANewerMCPServerReplacesThePublishedOne() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        let shipped = root.appendingPathComponent("bundle/saqlume-mcp")
        try writeExecutable("mcp-one", to: shipped)
        _ = try manager.manager.publishMCP()
        try writeExecutable("mcp-two", to: shipped)

        XCTAssertTrue(try manager.manager.publishMCP())

        let published = root.appendingPathComponent("data/bin/saqlume-mcp")
        XCTAssertEqual(try Data(contentsOf: published), Data("mcp-two".utf8))
    }

    /// A build of the helper alone, as the cases start it, ships no MCP server,
    /// and that is nothing to complain about.
    func testABuildWithoutAnMCPServerPublishesNone() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")

        XCTAssertFalse(try manager.manager.publishMCP())

        let published = root.appendingPathComponent("data/bin/saqlume-mcp")
        XCTAssertFalse(FileManager.default.fileExists(atPath: published.path))
    }

    // MARK: - The load desk's wrapper, published beside the bridge

    /// Scripts run `saqlume-run` from the published copy (task 148): its path
    /// stays when the app is rebuilt or moved.
    func testTheWrapperIsPublishedBesideTheBridge() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try writeExecutable("run-binary", to: root.appendingPathComponent("bundle/saqlume-run"))

        XCTAssertTrue(try manager.manager.publishRun())

        let published = root.appendingPathComponent("data/bin/saqlume-run")
        XCTAssertEqual(manager.manager.runURL, published)
        XCTAssertEqual(try Data(contentsOf: published), Data("run-binary".utf8))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: published.path))
        XCTAssertFalse(try manager.manager.publishRun(), "the same build publishes nothing twice")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent("data/bin/saqlume-mcp").path),
            "the wrapper published the server")
    }

    func testANewerWrapperReplacesThePublishedOne() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        let shipped = root.appendingPathComponent("bundle/saqlume-run")
        try writeExecutable("run-one", to: shipped)
        _ = try manager.manager.publishRun()
        try writeExecutable("run-two", to: shipped)

        XCTAssertTrue(try manager.manager.publishRun())

        let published = root.appendingPathComponent("data/bin/saqlume-run")
        XCTAssertEqual(try Data(contentsOf: published), Data("run-two".utf8))
    }

    func testABuildWithoutTheWrapperPublishesNone() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try writeExecutable("mcp-binary", to: root.appendingPathComponent("bundle/saqlume-mcp"))

        XCTAssertFalse(try manager.manager.publishRun())

        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("data/bin/saqlume-run").path))
    }

    // MARK: - saqlume-run-routine, the server under another name

    /// `saqlume-run-routine` (task 84), and `saqlume-run-periodic`, its name
    /// before task 393, are the server under another name: each a link to
    /// it beside it, made once, and put back over whatever stands in its
    /// place.
    func testTheRunCommandIsALinkToTheServerBesideIt() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try writeExecutable("mcp-binary", to: root.appendingPathComponent("bundle/saqlume-mcp"))

        XCTAssertTrue(try manager.manager.publishMCP())

        let command = root.appendingPathComponent("data/bin/saqlume-run-routine")
        let former = root.appendingPathComponent("data/bin/saqlume-run-periodic")
        XCTAssertEqual(manager.manager.runCommandURL, command)
        XCTAssertEqual(manager.manager.formerRunCommandURL, former)
        for link in [command, former] {
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "saqlume-mcp")
            XCTAssertEqual(try Data(contentsOf: link), Data("mcp-binary".utf8))
        }
        XCTAssertFalse(try manager.manager.publishMCP(), "the links stand")

        for link in [command, former] {
            try FileManager.default.removeItem(at: link)
            try writeExecutable("someone's", to: link)
            XCTAssertTrue(try manager.manager.publishMCP(), link.lastPathComponent)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "saqlume-mcp")
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: command.deletingLastPathComponent().path)
        XCTAssertFalse(left.contains { $0.contains(".stage-") }, "no staged link is left: \(left)")
    }

    func testNoServerNoRunCommand() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")

        _ = try manager.manager.publishMCP()

        for name in ["saqlume-run-routine", "saqlume-run-periodic"] {
            let command = root.appendingPathComponent("data/bin/" + name)
            XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: command.path))
        }
    }

    /// «Install» on a vendor's row is one press for the hook and the server;
    /// «Remove» takes both. The state says each half for itself.
    func testOnePressInstallsTheServerBesideTheHook() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")
        try writeExecutable("mcp-binary", to: root.appendingPathComponent("bundle/saqlume-mcp"))
        XCTAssertEqual(manager.manager.state(vendor: .codex).mcp, .missing)

        try manager.manager.install(vendor: .codex)

        let published = root.appendingPathComponent("data/bin/saqlume-mcp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: published.path), "published before it is named")
        XCTAssertTrue(
            try String(contentsOf: codexConfigURL, encoding: .utf8)
                .contains("[mcp_servers.saqlume]\ncommand = \"\(published.path)\"\n")
        )
        XCTAssertEqual(manager.manager.state(vendor: .codex).mcp, .installed)
        XCTAssertEqual(manager.manager.state(vendor: .agy).mcp, .unsupported)

        try manager.manager.remove(vendor: .codex)

        XCTAssertEqual(manager.manager.state(vendor: .codex).mcp, .missing)
        XCTAssertEqual(manager.manager.state(vendor: .codex).state, .absent)
    }

    /// A build that ships no server names none: Codex would fail to start a
    /// file that is not there at every session.
    func testNoServerIsNamedWhenNoneIsPublished() throws {
        let manager = try makeManager(published: "hook-binary", shipped: "hook-binary")

        try manager.manager.install(vendor: .codex)

        XCTAssertEqual(manager.manager.state(vendor: .codex).mcp, .missing)
    }

    private func makeManager(
        published: String?,
        shipped: String,
        prewarm: @escaping StableHookManager.Prewarm = { _ in 0 },
        editor: HookConfigurationEditor? = nil
    ) throws -> (manager: StableHookManager, editor: HookConfigurationEditor) {
        let sourceURL = root.appendingPathComponent("bundle/saqlume-hook")
        try writeExecutable(shipped, to: sourceURL)
        if let published {
            try writeExecutable(published, to: bridgeURL)
        }
        let editor = editor ?? makeEditor()
        return (
            StableHookManager(
                sourceURL: sourceURL,
                destinationURL: bridgeURL,
                editor: editor,
                prewarm: prewarm
            ),
            editor
        )
    }

    private func removeEvent(_ event: String, from url: URL) throws {
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
        var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
        hooks.removeValue(forKey: event)
        object["hooks"] = hooks
        try writeData(try JSONSerialization.data(withJSONObject: object), to: url)
    }

    private func writeJSON(_ object: [String: Any], to url: URL) throws {
        try writeData(try JSONSerialization.data(withJSONObject: object), to: url)
    }

    private func writeExecutable(_ contents: String, to url: URL) throws {
        try writeData(Data(contents.utf8), to: url, permissions: 0o755)
    }

    private func writeData(_ data: Data, to url: URL, permissions: Int = 0o600) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url)
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions],
            ofItemAtPath: url.path
        )
    }
}

/// Counts the editor's writes to agy's file and refuses the one numbered
/// `failing`.
private final class AgyWriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private let path: String
    private let failing: Int
    private var writes = 0

    init(agyHooksURL: URL, failing: Int) {
        path = agyHooksURL.path
        self.failing = failing
    }

    var count: Int { lock.withLock { writes } }

    func call(_ url: URL) throws {
        guard url.path == path else { return }
        let number = lock.withLock {
            writes += 1
            return writes
        }
        if number == failing { throw HookConfigurationEditorError.atomicReplacementFailed }
    }
}

/// What a look at the hooks and their bridge found, from any thread.
private final class SwapSightings: @unchecked Sendable {
    private let lock = NSLock()
    private let stands: () -> Bool
    private var counts = (looks: 0, missing: 0)
    private var over = false

    init(_ stands: @escaping () -> Bool) { self.stands = stands }

    var looks: Int { lock.withLock { counts.looks } }
    var missing: Int { lock.withLock { counts.missing } }
    var isOver: Bool { lock.withLock { over } }

    func end() { lock.withLock { over = true } }

    func look() {
        let stood = stands()
        lock.withLock {
            counts.looks += 1
            if !stood { counts.missing += 1 }
        }
    }
}

/// The real editor, with a look taken after each of its writes.
private struct WatchedHookEditor: HookConfigurationEditing {
    let editor: HookConfigurationEditor
    let after: () -> Void

    func installedVendors(bridgeURL: URL) throws -> Set<AgentVendor> {
        try editor.installedVendors(bridgeURL: bridgeURL)
    }

    func inspect(vendor: AgentVendor, bridgeURL: URL) -> HookConfigurationReading {
        editor.inspect(vendor: vendor, bridgeURL: bridgeURL)
    }

    func install(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnInstall) throws {
        defer { after() }
        try editor.install(vendor: vendor, bridgeURL: bridgeURL, statusLine: statusLine)
    }

    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine: StatusLineOnRemove) throws {
        defer { after() }
        try editor.remove(vendor: vendor, bridgeURL: bridgeURL, statusLine: statusLine)
    }
}

import Foundation
import XCTest
@testable import SaqlumeCore

final class HookConfigurationEditorTests: XCTestCase {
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
        bridgeURL = URL(
            fileURLWithPath: "/Applications/Saqlume Owner's App.app/Contents/MacOS/saqlume-hook"
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    /// agy's file is a map of hook names, and agy merges every name it finds. So
    /// Saqlume writes exactly one of them and reads exactly one of them, and the
    /// plugin's hook standing beside ours is neither rewritten nor counted.
    func testAgyInstallWritesItsOwnNameAndLeavesTheOtherNamesAlone() throws {
        let foreign: [String: Any] = [
            "PostToolUse": [["matcher": "run_command", "hooks": [["command": "./lint.sh"]]]],
            "enabled": true,
        ]
        try writeJSON(["lint-checker": foreign], to: agyHooksURL, permissions: 0o644)
        let editor = makeEditor()

        try editor.install(vendor: .agy, bridgeURL: bridgeURL)

        let installed = try object(at: agyHooksURL)
        XCTAssertEqual(installed["lint-checker"] as? NSDictionary, foreign as NSDictionary)
        let ours = try XCTUnwrap(installed["saqlume"] as? [String: Any])
        XCTAssertEqual(Set(ours.keys), Set(AgyHookAdapter.events))
        // The tool events wrap their handlers behind a matcher and the other two
        // list them directly. A handler in the wrong shape is not read by agy.
        let grouped = try XCTUnwrap(ours["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(grouped.first?["matcher"] as? String, "*")
        let groupedHandler = try XCTUnwrap((grouped.first?["hooks"] as? [[String: Any]])?.first)
        XCTAssertEqual(
            groupedHandler["command"] as? String,
            ownedCommand(path: bridgeURL.path, vendor: .agy, event: "PreToolUse")
        )
        XCTAssertEqual(groupedHandler["timeout"] as? Int, 1)
        let flat = try XCTUnwrap(ours["Stop"] as? [[String: Any]])
        XCTAssertEqual(
            flat.first?["command"] as? String,
            ownedCommand(path: bridgeURL.path, vendor: .agy, event: "Stop")
        )
        XCTAssertEqual(
            editor.inspect(vendor: .agy, bridgeURL: bridgeURL).state,
            .ready,
            "what was just written is what this build stands on"
        )

        try editor.install(vendor: .agy, bridgeURL: bridgeURL)
        XCTAssertEqual(
            try object(at: agyHooksURL)["saqlume"] as? NSDictionary,
            ours as NSDictionary,
            "installing twice writes the same thing"
        )
    }

    func testAgyRemoveTakesOurNameAndNothingElse() throws {
        let foreign: [String: Any] = ["Stop": [["command": "./watch.sh"]]]
        try writeJSON(["lint-checker": foreign], to: agyHooksURL, permissions: 0o644)
        let editor = makeEditor()
        try editor.install(vendor: .agy, bridgeURL: bridgeURL)

        try editor.remove(vendor: .agy, bridgeURL: bridgeURL)

        let remaining = try object(at: agyHooksURL)
        XCTAssertNil(remaining["saqlume"])
        XCTAssertEqual(remaining["lint-checker"] as? NSDictionary, foreign as NSDictionary)
        XCTAssertEqual(editor.inspect(vendor: .agy, bridgeURL: bridgeURL).state, .absent)
    }

    /// agy switches a whole named hook off with one key, and a hook switched off
    /// does nothing. The panel says «not installed» rather than «installed», and
    /// the press it offers writes the entry back on — which is the truth about
    /// what the owner gets from it.
    func testAgyHookSwitchedOffReadsAsNotInstalled() throws {
        let editor = makeEditor()
        try editor.install(vendor: .agy, bridgeURL: bridgeURL)
        var root = try object(at: agyHooksURL)
        var ours = try XCTUnwrap(root["saqlume"] as? [String: Any])
        ours["enabled"] = false
        root["saqlume"] = ours
        try writeJSON(root, to: agyHooksURL, permissions: 0o644)

        XCTAssertEqual(editor.inspect(vendor: .agy, bridgeURL: bridgeURL).state, .absent)

        try editor.install(vendor: .agy, bridgeURL: bridgeURL)
        XCTAssertEqual(editor.inspect(vendor: .agy, bridgeURL: bridgeURL).state, .ready)
        XCTAssertNil((try object(at: agyHooksURL)["saqlume"] as? [String: Any])?["enabled"])
    }

    func testCodexInstallPreservesUnrelatedStructureAndIsIdempotent() throws {
        let unrelatedGroup: [String: Any] = [
            "matcher": "Bash",
            "vendor_extension": ["enabled": true],
            "hooks": [["type": "command", "command": "/usr/bin/other-hook"]],
        ]
        try writeJSON([
            "description": "Personal hooks",
            "vendor_extension": ["retained": [1, 2, 3]],
            "hooks": [
                "PreToolUse": [unrelatedGroup],
                "FutureEvent": [["hooks": [["type": "future", "value": 9]]]],
            ],
        ], to: codexHooksURL, permissions: 0o640)
        let editor = makeEditor()

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        let installedData = try Data(contentsOf: codexHooksURL)
        let installed = try object(at: codexHooksURL)
        XCTAssertEqual(installed["description"] as? String, "Personal hooks")
        XCTAssertEqual(
            installed["vendor_extension"] as? NSDictionary,
            ["retained": [1, 2, 3]] as NSDictionary
        )
        let hooks = try XCTUnwrap(installed["hooks"] as? [String: Any])
        XCTAssertEqual(
            (hooks["FutureEvent"] as? NSArray),
            [["hooks": [["type": "future", "value": 9]]]] as NSArray
        )
        XCTAssertNotNil(hooks["UserPromptSubmit"])
        let preToolGroups = try XCTUnwrap(hooks["PreToolUse"] as? [[String: Any]])
        XCTAssertEqual(preToolGroups.first as NSDictionary?, unrelatedGroup as NSDictionary)
        XCTAssertEqual(ownedCommands(in: installed, vendor: .codex).count, codexEvents.count)
        XCTAssertEqual(
            Set(ownedCommands(in: installed, vendor: .codex)),
            [ownedCommand(path: bridgeURL.path, vendor: .codex)]
        )
        XCTAssertEqual(Set(ownedEvents(in: installed, vendor: .codex)), Set(codexEvents))
        XCTAssertEqual(try permissions(of: codexHooksURL), 0o640)
        XCTAssertEqual(try backupURLs(for: codexHooksURL).count, 1)
        XCTAssertEqual(try permissions(of: backupURLs(for: codexHooksURL)[0]), 0o600)

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: codexHooksURL), installedData)
        XCTAssertEqual(try backupURLs(for: codexHooksURL).count, 1)
    }

    func testClaudeInstallUsesSettingsSchemaAndPreservesEveryUnrelatedEntry() throws {
        let unrelatedHandler: [String: Any] = [
            "type": "command",
            "command": "/usr/local/bin/my-hook",
            "vendor_extension": ["opaque": "retained"],
        ]
        try writeJSON([
            "permissions": ["allow": ["Read"]],
            "disableAllHooks": false,
            "vendor_extension": ["nested": ["value": 7]],
            "hooks": [
                "Stop": [[
                    "matcher": "",
                    "hooks": [unrelatedHandler],
                    "group_extension": true,
                ]],
            ],
        ], to: claudeSettingsURL, permissions: 0o600)
        let editor = makeEditor()

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let installedData = try Data(contentsOf: claudeSettingsURL)
        let installed = try object(at: claudeSettingsURL)
        XCTAssertEqual(
            installed["permissions"] as? NSDictionary,
            ["allow": ["Read"]] as NSDictionary
        )
        XCTAssertEqual(installed["disableAllHooks"] as? Bool, false)
        XCTAssertEqual(
            installed["vendor_extension"] as? NSDictionary,
            ["nested": ["value": 7]] as NSDictionary
        )
        let stopGroups = try groups(event: "Stop", object: installed)
        XCTAssertEqual(try handlers(group: stopGroups[0])[0] as NSDictionary,
                       unrelatedHandler as NSDictionary)
        XCTAssertEqual(stopGroups[0]["group_extension"] as? Bool, true)
        let events = ownedEvents(in: installed, vendor: .claude)
        XCTAssertEqual(Set(events), Set(claudeEvents))
        let installedHooks = try XCTUnwrap(installed["hooks"] as? [String: Any])
        for event in claudeEvents {
            let oneEvent: [String: Any] = ["hooks": [event: installedHooks[event]!]]
            XCTAssertEqual(ownedCommands(in: oneEvent, vendor: .claude).count, 1, event)
        }

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), installedData)
        XCTAssertEqual(try backupURLs(for: claudeSettingsURL).count, 1)
    }

    func testReinstallRemovesStaleAndDuplicateOwnedHandlersButRetainsLookalikes() throws {
        let stale = ownedCommand(path: "/old/saqlume-hook", vendor: .codex)
        let duplicate = ownedCommand(path: "/older/saqlume-hook", vendor: .codex)
        let lookalikes = [
            stale + " --extra",
            "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v10 '/old/saqlume-hook' --vendor codex",
            "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 '/old/saqlume-hook' --vendor claude",
            "prefix " + stale,
        ]
        let handlers = ([stale, duplicate] + lookalikes).map {
            ["type": "command", "command": $0]
        }
        try writeJSON([
            "hooks": ["Stop": [["hooks": handlers]]],
        ], to: codexHooksURL)
        let editor = makeEditor()

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        let repaired = try object(at: codexHooksURL)
        XCTAssertEqual(ownedCommands(in: repaired, vendor: .codex).count, codexEvents.count)
        let allCommands = commands(in: repaired)
        for lookalike in lookalikes {
            XCTAssertTrue(allCommands.contains(lookalike))
        }
        XCTAssertFalse(allCommands.contains(stale))
        XCTAssertFalse(allCommands.contains(duplicate))
    }

    /// Codex keys its owner's review of a handler by its place
    /// (`pre_tool_use:2:0`). A reinstall writes our groups anew where they
    /// stand, so a group of someone else's after ours keeps its place and
    /// its review, ours keep theirs, and a bridge that moved is written into
    /// the same places (backlog «Codex: порядок записей после переустановки»).
    func testCodexReinstallKeepsEveryGroupInItsPlace() throws {
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        var installed = try object(at: codexHooksURL)
        var hooks = try XCTUnwrap(installed["hooks"] as? [String: Any])
        let foreign: [String: Any] = ["hooks": [["type": "command", "command": "/opt/other/hook"]]]
        for event in ["PreToolUse", "Stop", "SessionStart"] {
            hooks[event] = try groups(event: event, object: installed) + [foreign]
        }
        installed["hooks"] = hooks
        try writeJSON(installed, to: codexHooksURL)
        let before = try object(at: codexHooksURL)

        let moved = bridgeURL.deletingLastPathComponent().appendingPathComponent("moved/saqlume-hook")
        for bridge: URL in [bridgeURL, moved] {
            try editor.install(vendor: .codex, bridgeURL: bridge)
            let after = try object(at: codexHooksURL)
            for event in ["PreToolUse", "Stop", "SessionStart"] {
                let was = try groups(event: event, object: before)
                let now = try groups(event: event, object: after)
                XCTAssertEqual(now.count, was.count, event)
                XCTAssertEqual(try handlers(group: now.last!).first?["command"] as? String, "/opt/other/hook", event)
                for (old, new) in zip(was, now).dropLast() {
                    let oldCommand = try XCTUnwrap(try handlers(group: old).first?["command"] as? String)
                    let newCommand = try XCTUnwrap(try handlers(group: new).first?["command"] as? String)
                    XCTAssertEqual(
                        oldCommand.hasSuffix("--guard --vendor codex"), newCommand.hasSuffix("--guard --vendor codex"),
                        "\(event): \(newCommand)"
                    )
                    let tail = bridge.deletingLastPathComponent().lastPathComponent + "/saqlume-hook'"
                    XCTAssertTrue(newCommand.contains(tail), newCommand)
                }
            }
        }
    }

    func testReinstallKeepsAnOwnedLookalikeShorterThanTheWrapperItImitates() throws {
        let truncated = "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 --vendor codex"
        try writeJSON([
            "hooks": ["Stop": [["hooks": [["type": "command", "command": truncated]]]]],
        ], to: codexHooksURL)
        let editor = makeEditor()

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        let repaired = try object(at: codexHooksURL)
        XCTAssertTrue(commands(in: repaired).contains(truncated))
    }

    func testRemoveDeletesOnlyExactOwnedHandlersAndIsIdempotent() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        var installed = try object(at: claudeSettingsURL)
        var hooks = try XCTUnwrap(installed["hooks"] as? [String: Any])
        var stopGroups = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        stopGroups.append(["hooks": [[
            "type": "command",
            "command": ownedCommand(path: bridgeURL.path, vendor: .claude) + " --extra",
        ]]])
        hooks["Stop"] = stopGroups
        installed["hooks"] = hooks
        try writeJSON(installed, to: claudeSettingsURL)

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        let removedData = try Data(contentsOf: claudeSettingsURL)
        let removed = try object(at: claudeSettingsURL)
        XCTAssertTrue(ownedCommands(in: removed, vendor: .claude).isEmpty)
        XCTAssertTrue(commands(in: removed).contains(
            ownedCommand(path: bridgeURL.path, vendor: .claude) + " --extra"
        ))

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), removedData)
    }

    func testMalformedOrNonObjectConfigurationsAreRefusedWithoutMutationOrBackup() throws {
        let inputs = [
            Data("{broken".utf8),
            Data("[]".utf8),
            try JSONSerialization.data(withJSONObject: [
                "hooks": ["FutureEvent": "not-an-array"],
            ]),
        ]
        for input in inputs {
            try FileManager.default.createDirectory(
                at: claudeSettingsURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try input.write(to: claudeSettingsURL)

            XCTAssertThrowsError(try makeEditor().install(
                vendor: .claude,
                bridgeURL: bridgeURL
            )) { error in
                XCTAssertEqual(error as? HookConfigurationEditorError, .malformedConfiguration)
            }
            XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), input)
            XCTAssertTrue(try backupURLs(for: claudeSettingsURL).isEmpty)
            try FileManager.default.removeItem(at: claudeSettingsURL)
        }
    }

    func testAbsentFilesAndDirectoriesAreCreatedPrivatelyAndRemoveIsANoOp() throws {
        let editor = makeEditor()

        try editor.remove(vendor: .codex, bridgeURL: bridgeURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: codexHooksURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: codexHooksURL.deletingLastPathComponent().path))

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(try permissions(of: codexHooksURL), 0o600)
        XCTAssertEqual(try permissions(of: codexHooksURL.deletingLastPathComponent()), 0o700)
        XCTAssertTrue(try backupURLs(for: codexHooksURL).isEmpty)
    }

    func testAtomicReplacementFailureLeavesOriginalBytesAndCleansTemporaryFile() throws {
        let original = try JSONSerialization.data(
            withJSONObject: ["theme": "dark"],
            options: [.sortedKeys]
        )
        try writeData(original, to: claudeSettingsURL)
        let editor = makeEditor(beforeReplace: { url in
            if url == self.claudeSettingsURL { throw HookEditorFixtureError.replacementFailed }
        })

        XCTAssertThrowsError(try editor.install(vendor: .claude, bridgeURL: bridgeURL)) { error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .atomicReplacementFailed)
        }

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), original)
        XCTAssertFalse(try directoryNames(at: claudeSettingsURL.deletingLastPathComponent())
            .contains { $0.contains(".saqlume-tmp-") })
    }

    func testConcurrentChangeBeforeReplacementIsNotClobbered() throws {
        try writeJSON(["theme": "dark"], to: claudeSettingsURL)
        let concurrent = try JSONSerialization.data(
            withJSONObject: ["theme": "light", "external": true],
            options: [.sortedKeys]
        )
        let editor = makeEditor(beforeReplace: { url in
            if url == self.claudeSettingsURL { try concurrent.write(to: url) }
        })

        XCTAssertThrowsError(try editor.install(vendor: .claude, bridgeURL: bridgeURL)) { error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .concurrentModification)
        }
        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), concurrent)
    }

    func testRejectsRelativeNonFileAndControlCharacterBridgeURLs() throws {
        let urls = [
            URL(string: "relative/saqlume-hook")!,
            URL(string: "https://example.invalid/saqlume-hook")!,
            URL(fileURLWithPath: "/tmp/saqlume\nhook"),
        ]

        for url in urls {
            XCTAssertThrowsError(try makeEditor().install(vendor: .codex, bridgeURL: url)) {
                error in
                XCTAssertEqual(error as? HookConfigurationEditorError, .invalidBridgeURL)
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: codexHooksURL.path))
    }

    func testRefusesConfigurationSymlinkWithoutChangingTarget() throws {
        let target = root.appendingPathComponent("target.json")
        let original = Data("{\"theme\":\"dark\"}".utf8)
        try original.write(to: target)
        try FileManager.default.createDirectory(
            at: claudeSettingsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: claudeSettingsURL, withDestinationURL: target)

        XCTAssertThrowsError(try makeEditor().install(vendor: .claude, bridgeURL: bridgeURL)) {
            error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .unsafeConfigurationFile)
        }
        XCTAssertEqual(try Data(contentsOf: target), original)
    }

    func testRefusesSymlinkedConfigurationDirectory() throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let redirected = root.appendingPathComponent("redirected", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: redirected, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: claudeSettingsURL.deletingLastPathComponent(),
            withDestinationURL: redirected
        )

        XCTAssertThrowsError(try makeEditor().install(vendor: .claude, bridgeURL: bridgeURL)) {
            error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .unsafeConfigurationFile)
        }
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: redirected.appendingPathComponent("settings.json").path
        ))
    }

    func testRemoveLeavesAConfigThatNeverHadHooksByteIdentical() throws {
        try writeJSON([
            "theme": "dark",
            "vendor_extension": ["retained": [1, 2, 3]],
        ], to: claudeSettingsURL)
        let before = try Data(contentsOf: claudeSettingsURL)
        let editor = makeEditor()

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), before)
        let siblings = try FileManager.default.contentsOfDirectory(
            atPath: claudeSettingsURL.deletingLastPathComponent().path
        )
        XCTAssertEqual(siblings.filter { $0.contains("settings.json") }, ["settings.json"])
    }

    func testRemovingTheLastCodexHookRestoresTheDisabledFeatureFlag() throws {
        let disabled = "model = \"gpt-test\"\n\n[features]\nhooks = false # user override\n"
        try writeData(Data(disabled.utf8), to: codexConfigURL)
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        try editor.remove(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(try String(contentsOf: codexConfigURL, encoding: .utf8), disabled)
    }

    func testRemovingCodexHooksKeepsTheFlagOnWhenOtherHooksRemain() throws {
        let disabled = "[features]\nhooks = false\n"
        try writeData(Data(disabled.utf8), to: codexConfigURL)
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        var configuration = try object(at: codexHooksURL)
        var hooks = try XCTUnwrap(configuration["hooks"] as? [String: Any])
        hooks["PreToolUse"] = [["hooks": [["type": "command", "command": "/usr/bin/other"]]]]
        configuration["hooks"] = hooks
        try writeJSON(configuration, to: codexHooksURL)

        try editor.remove(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(
            try String(contentsOf: codexConfigURL, encoding: .utf8),
            "[features]\nhooks = true\n"
        )
    }

    func testABrokenConfigOfOneVendorDoesNotHideTheOther() throws {
        try writeData(Data("{ not json".utf8), to: claudeSettingsURL)
        let editor = makeEditor()
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        let installed = try editor.installedVendors(bridgeURL: bridgeURL)

        XCTAssertEqual(installed, [.codex])
    }

    func testCodexFeatureOverrideIsAddedOnlyWhenExplicitlyDisabled() throws {
        let disabled = "model = \"gpt-test\"\n\n[features]\nhooks = false # user override\nmulti_agent = true\n"
        try writeData(Data(disabled.utf8), to: codexConfigURL)
        let editor = makeEditor()

        try editor.install(vendor: .codex, bridgeURL: bridgeURL)

        let enabled = try String(contentsOf: codexConfigURL, encoding: .utf8)
        XCTAssertEqual(
            enabled,
            "model = \"gpt-test\"\n\n[features]\nhooks = true # user override\nmulti_agent = true\n"
        )
        let afterFirstInstall = try Data(contentsOf: codexConfigURL)
        try editor.install(vendor: .codex, bridgeURL: bridgeURL)
        XCTAssertEqual(try Data(contentsOf: codexConfigURL), afterFirstInstall)

        let defaultRoot = root.appendingPathComponent("default", isDirectory: true)
        let defaultHooks = defaultRoot.appendingPathComponent("hooks.json")
        let absentConfig = defaultRoot.appendingPathComponent("config.toml")
        let defaultEditor = HookConfigurationEditor(
            codexHooksURL: defaultHooks,
            codexConfigURL: absentConfig,
            claudeSettingsURL: defaultRoot.appendingPathComponent("settings.json"),
            agyHooksURL: defaultRoot.appendingPathComponent("agy-hooks.json"),
            now: { Date(timeIntervalSince1970: 1_787_318_055) }
        )
        try defaultEditor.install(vendor: .codex, bridgeURL: bridgeURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: absentConfig.path))
    }

    func testCodexInstallPreflightsUnsafeConfigBeforeChangingHooks() throws {
        let originalHooks = try JSONSerialization.data(
            withJSONObject: ["description": "existing", "hooks": [:]],
            options: [.sortedKeys]
        )
        try writeData(originalHooks, to: codexHooksURL)
        let configTarget = root.appendingPathComponent("external-config.toml")
        let originalConfig = Data("[features]\nhooks = false\n".utf8)
        try originalConfig.write(to: configTarget)
        try FileManager.default.createSymbolicLink(
            at: codexConfigURL,
            withDestinationURL: configTarget
        )

        XCTAssertThrowsError(try makeEditor().install(
            vendor: .codex,
            bridgeURL: bridgeURL
        )) { error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .unsafeConfigurationFile)
        }

        XCTAssertEqual(try Data(contentsOf: codexHooksURL), originalHooks)
        XCTAssertEqual(try Data(contentsOf: configTarget), originalConfig)
        XCTAssertTrue(try backupURLs(for: codexHooksURL).isEmpty)
        XCTAssertTrue(try backupURLs(for: codexConfigURL).isEmpty)
    }

    func testCodexInstallRollsBackConfigWhenHooksReplacementFails() throws {
        let originalHooks = try JSONSerialization.data(
            withJSONObject: ["description": "existing", "hooks": [:]],
            options: [.sortedKeys]
        )
        let originalConfig = Data("[features]\nhooks = false\n".utf8)
        try writeData(originalHooks, to: codexHooksURL)
        try writeData(originalConfig, to: codexConfigURL, permissions: 0o640)
        let editor = makeEditor(beforeReplace: { url in
            if url == self.codexHooksURL { throw HookEditorFixtureError.replacementFailed }
        })

        XCTAssertThrowsError(try editor.install(vendor: .codex, bridgeURL: bridgeURL)) {
            error in
            XCTAssertEqual(error as? HookConfigurationEditorError, .atomicReplacementFailed)
        }

        XCTAssertEqual(try Data(contentsOf: codexHooksURL), originalHooks)
        XCTAssertEqual(try Data(contentsOf: codexConfigURL), originalConfig)
        XCTAssertTrue(ownedCommands(in: try object(at: codexHooksURL), vendor: .codex).isEmpty)
        XCTAssertEqual(try permissions(of: codexConfigURL), 0o640)
        XCTAssertEqual(try backupURLs(for: codexHooksURL).count, 1)
        XCTAssertEqual(try backupURLs(for: codexConfigURL).count, 1)
    }

    func testCodexInstallStagesEveryForwardArtifactBeforeChangingEitherTarget() throws {
        for hooksInitiallyExists in [true, false] {
            let fixture = codexFixture(named: "forward-stage-\(hooksInitiallyExists)")
            let originalConfig = Data("[features]\nhooks = false\n".utf8)
            let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
            try writeData(originalConfig, to: fixture.config, permissions: 0o640)
            if hooksInitiallyExists {
                try writeData(originalHooks, to: fixture.hooks, permissions: 0o600)
            }
            let originalConfigFileNumber = try fileNumber(of: fixture.config)
            var forwardStageCount = 0
            let editor = HookConfigurationEditor(
                codexHooksURL: fixture.hooks,
                codexConfigURL: fixture.config,
                claudeSettingsURL: fixture.hooks.deletingLastPathComponent()
                    .appendingPathComponent("settings.json"),
                agyHooksURL: fixture.hooks.deletingLastPathComponent()
                    .appendingPathComponent("agy-hooks.json"),
                now: { Date(timeIntervalSince1970: 1_787_318_055) },
                beforeStageArtifact: { _, kind in
                    guard kind == .forward else { return }
                    forwardStageCount += 1
                    if forwardStageCount == 2 {
                        throw HookEditorFixtureError.storageExhausted
                    }
                }
            )

            XCTAssertThrowsError(try editor.install(
                vendor: .codex,
                bridgeURL: bridgeURL
            )) { error in
                XCTAssertEqual(error as? HookConfigurationEditorError, .atomicReplacementFailed)
            }

            XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig)
            XCTAssertEqual(try fileNumber(of: fixture.config), originalConfigFileNumber)
            XCTAssertEqual(try permissions(of: fixture.config), 0o640)
            if hooksInitiallyExists {
                XCTAssertEqual(try Data(contentsOf: fixture.hooks), originalHooks)
                XCTAssertTrue(ownedCommands(
                    in: try object(at: fixture.hooks),
                    vendor: .codex
                ).isEmpty)
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.hooks.path))
            }
            XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty)
            XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty)
            XCTAssertFalse(try directoryNames(at: fixture.hooks.deletingLastPathComponent())
                .contains { $0.contains(".saqlume-tmp-") })
        }
    }

    func testCodexInstallRevalidatesBothTargetsAfterAllArtifactsAreStaged() throws {
        for changeConfig in [true, false] {
            let fixture = codexFixture(named: "post-stage-snapshot-\(changeConfig)")
            let originalConfig = Data("[features]\nhooks = false\n".utf8)
            let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
            let externalConfig = Data("[features]\nhooks = false\n# external\n".utf8)
            let externalHooks = Data("{\"description\":\"external\",\"hooks\":{}}".utf8)
            try writeData(originalConfig, to: fixture.config)
            try writeData(originalHooks, to: fixture.hooks)
            var backupStageCount = 0
            let editor = HookConfigurationEditor(
                codexHooksURL: fixture.hooks,
                codexConfigURL: fixture.config,
                claudeSettingsURL: fixture.hooks.deletingLastPathComponent()
                    .appendingPathComponent("settings.json"),
                agyHooksURL: fixture.hooks.deletingLastPathComponent()
                    .appendingPathComponent("agy-hooks.json"),
                now: { Date(timeIntervalSince1970: 1_787_318_055) },
                beforeStageArtifact: { _, kind in
                    guard kind == .backup else { return }
                    backupStageCount += 1
                    guard backupStageCount == 2 else { return }
                    if changeConfig {
                        try externalConfig.write(to: fixture.config)
                    } else {
                        try externalHooks.write(to: fixture.hooks)
                    }
                }
            )

            XCTAssertThrowsError(try editor.install(
                vendor: .codex,
                bridgeURL: bridgeURL
            )) { error in
                XCTAssertEqual(error as? HookConfigurationEditorError, .concurrentModification)
            }
            XCTAssertEqual(
                try Data(contentsOf: fixture.config),
                changeConfig ? externalConfig : originalConfig
            )
            XCTAssertEqual(
                try Data(contentsOf: fixture.hooks),
                changeConfig ? originalHooks : externalHooks
            )
            XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty)
            XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty)
        }
    }

    func testCodexInstallReportsForwardAndRollbackRenameFailuresTogether() throws {
        let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
        let originalConfig = Data("[features]\nhooks = false\n".utf8)
        try writeData(originalHooks, to: codexHooksURL)
        try writeData(originalConfig, to: codexConfigURL)
        let editor = makeEditor(beforeRename: { url, phase in
            if url == self.codexHooksURL, phase == .forward {
                throw HookEditorFixtureError.renameFailed
            }
            if url == self.codexConfigURL, phase == .rollback {
                throw HookEditorFixtureError.renameFailed
            }
        })

        XCTAssertThrowsError(try editor.install(vendor: .codex, bridgeURL: bridgeURL)) {
            error in
            let description = error.localizedDescription.lowercased()
            XCTAssertTrue(description.contains("forward"), description)
            XCTAssertTrue(description.contains("rollback"), description)
        }
        XCTAssertEqual(try Data(contentsOf: codexHooksURL), originalHooks)
        XCTAssertTrue(ownedCommands(in: try object(at: codexHooksURL), vendor: .codex).isEmpty)
    }

    func testCodexRollbackNeverUnlinksExternalReplacementOfOriginallyAbsentTarget() throws {
        let originalConfig = Data("[features]\nhooks = false\n".utf8)
        try writeData(originalConfig, to: codexConfigURL)
        var externalFileNumber: UInt64?
        let editor = makeEditor(beforeDirectorySync: { url in
            guard url == self.codexHooksURL else { return }
            let installedBytes = try Data(contentsOf: url)
            // Renamed over, as editors save: a file removed first would give
            // its number to the next one on ext4.
            let external = url.deletingLastPathComponent().appendingPathComponent("external")
            try self.writeData(installedBytes, to: external, permissions: 0o600)
            guard Libc.rename(external.path, url.path) == 0 else { throw HookEditorFixtureError.renameFailed }
            externalFileNumber = try self.fileNumber(of: url)
            throw HookEditorFixtureError.storageExhausted
        })

        XCTAssertThrowsError(try editor.install(vendor: .codex, bridgeURL: bridgeURL)) {
            error in
            let description = error.localizedDescription.lowercased()
            XCTAssertTrue(description.contains("rollback"), description)
            XCTAssertTrue(description.contains("changed during editing"), description)
        }

        XCTAssertEqual(try Data(contentsOf: codexConfigURL), originalConfig)
        XCTAssertEqual(try fileNumber(of: codexHooksURL), try XCTUnwrap(externalFileNumber))
        XCTAssertFalse(ownedCommands(
            in: try object(at: codexHooksURL),
            vendor: .codex
        ).isEmpty)
    }

    func testCodexFeatureEnablementChangesOnlyTheConfiguredActiveProfile() throws {
        let source = """
        profile = "safe"
        features.hooks = false # root fallback

        [profiles.safe.features]
        hooks = false # effective

        [profiles.other.features]
        hooks = false # inactive
        """
        try writeData(Data(source.utf8), to: codexConfigURL)

        try makeEditor().install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(
            try String(contentsOf: codexConfigURL, encoding: .utf8),
            source.replacingOccurrences(
                of: "hooks = false # effective",
                with: "hooks = true # effective"
            )
        )
    }

    func testCodexFeatureEnablementSupportsDocumentedLayoutsWithoutCreatingAlias() throws {
        let cases: [(source: String, expected: String)] = [
            (
                "features.hooks = false # dotted\n",
                "features.hooks = true # dotted\n"
            ),
            (
                "[features]\ncodex_hooks = false # deprecated existing alias\n",
                "[features]\ncodex_hooks = true # deprecated existing alias\n"
            ),
            (
                "profile = \"safe\"\n[profiles.safe]\nfeatures.hooks = false\n",
                "profile = \"safe\"\n[profiles.safe]\nfeatures.hooks = true\n"
            ),
        ]

        for (index, item) in cases.enumerated() {
            let fixture = codexFixture(named: "layout-\(index)")
            try writeData(Data(item.source.utf8), to: fixture.config)

            try fixture.editor.install(vendor: .codex, bridgeURL: bridgeURL)

            let result = try String(contentsOf: fixture.config, encoding: .utf8)
            XCTAssertEqual(result, item.expected)
            if !item.source.contains("codex_hooks") {
                XCTAssertFalse(result.contains("codex_hooks"))
            }
        }
    }

    func testCodexFeatureEnablementPreservesInactiveProfilesAndUnrelatedTOMLBytes() throws {
        let source = """
        title = "features.hooks = false # data"
        notes = '''
        [features]
        hooks = false
        '''
        profile = "safe"

        [features]
        hooks = false # effective fallback

        [profiles.other.features]
        hooks = false # inactive
        """
        try writeData(Data(source.utf8), to: codexConfigURL)

        try makeEditor().install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(
            try String(contentsOf: codexConfigURL, encoding: .utf8),
            source.replacingOccurrences(
                of: "hooks = false # effective fallback",
                with: "hooks = true # effective fallback"
            )
        )
    }

    func testCodexInstallKeepsEscapedQuoteRunInsideMultilineBasicString() throws {
        let quote3 = String(repeating: "\"", count: 3)
        let source = [
            "payload = \(quote3)",
            "[features]",
            "hooks = false # before escaped quote run",
            "prefix " + "\\" + quote3,
            "[features]",
            "hooks = false # after escaped quote run",
            quote3,
            "balance = \(quote3)ordinary\(quote3)",
        ].joined(separator: "\n") + "\n"

        try assertCodexInstallOnlyTouchesHooks(
            source: source,
            named: "escaped-quote-plus-two-content-quotes"
        )
    }

    func testCodexMultilineStringQuoteRunsFollowTOML10Grammar() throws {
        let quote = { String(repeating: "\"", count: $0) }
        let apostrophe = { String(repeating: "'", count: $0) }
        let slash = { String(repeating: "\\", count: $0) }
        let fakeBefore = [
            "[features]",
            "hooks = false # apparent key before quote run",
        ]
        let fakeAfter = [
            "# comment with [features] and hooks = false",
            "[features]",
            "hooks = false # apparent key after quote run",
        ]

        func multiline(
            opening: String,
            body: [String],
            closing: String,
            lineEnding: String = "\n"
        ) -> String {
            (["payload = \(opening)"] + fakeBefore + body + fakeAfter + [
                closing,
                "balance = \(quote(3))ordinary\(quote(3)) # real comment",
            ]).joined(separator: lineEnding) + lineEnding
        }

        func closesInBody(
            opening: String,
            closingLine: String,
            lineEnding: String = "\n"
        ) -> String {
            (["payload = \(opening)"] + fakeBefore + [
                closingLine,
                "balance = \(quote(3))ordinary\(quote(3)) # real comment",
            ]).joined(separator: lineEnding) + lineEnding
        }

        let fixtures: [(name: String, source: String)] = [
            (
                "basic-one-content-quote",
                multiline(opening: quote(3), body: ["one \(quote(1))"], closing: quote(3))
            ),
            (
                "basic-two-content-quotes",
                multiline(opening: quote(3), body: ["two \(quote(2))"], closing: quote(3))
            ),
            (
                "basic-escaped-quote-plus-one-content-quote",
                multiline(
                    opening: quote(3),
                    body: ["escaped \(slash(1))\(quote(2))"],
                    closing: quote(3)
                )
            ),
            (
                "basic-escaped-quote-plus-two-content-quotes",
                multiline(
                    opening: quote(3),
                    body: ["escaped \(slash(1))\(quote(3))"],
                    closing: quote(3)
                )
            ),
            (
                "basic-odd-three-backslashes-do-not-close",
                multiline(
                    opening: quote(3),
                    body: ["escaped \(slash(3))\(quote(3))"],
                    closing: quote(3)
                )
            ),
            (
                "basic-even-two-backslashes-close",
                closesInBody(
                    opening: quote(3),
                    closingLine: "path \(slash(2))\(quote(3))"
                )
            ),
            (
                "basic-three-quote-close",
                closesInBody(opening: quote(3), closingLine: quote(3))
            ),
            (
                "basic-four-quote-close",
                closesInBody(opening: quote(3), closingLine: quote(4))
            ),
            (
                "basic-five-quote-close",
                closesInBody(opening: quote(3), closingLine: quote(5))
            ),
            (
                "basic-escaped-quote-then-three-quote-close",
                closesInBody(
                    opening: quote(3),
                    closingLine: slash(1) + quote(4)
                )
            ),
            (
                "basic-escaped-quote-then-four-quote-close",
                closesInBody(
                    opening: quote(3),
                    closingLine: slash(1) + quote(5)
                )
            ),
            (
                "basic-escaped-quote-then-five-quote-close",
                closesInBody(
                    opening: quote(3),
                    closingLine: slash(1) + quote(6)
                )
            ),
            (
                "basic-four-quote-open",
                multiline(opening: quote(4), body: ["unicode Мәтін"], closing: quote(3))
            ),
            (
                "basic-five-quote-open",
                multiline(opening: quote(5), body: ["body"], closing: quote(3))
            ),
            (
                "basic-empty-same-line",
                "payload = \(quote(6)) # real comment\n"
            ),
            (
                "basic-one-content-quote-same-line",
                "payload = \(quote(7)) # [features] hooks = false is a comment\n"
            ),
            (
                "basic-two-content-quotes-same-line-crlf",
                "payload = \(quote(8)) # [features] hooks = false is a comment\r\n"
            ),
            (
                "basic-crlf-escaped-run",
                multiline(
                    opening: quote(3),
                    body: ["escaped \(slash(1))\(quote(3))"],
                    closing: quote(3),
                    lineEnding: "\r\n"
                )
            ),
            (
                "literal-one-content-quote",
                multiline(
                    opening: apostrophe(3),
                    body: ["one \(apostrophe(1))"],
                    closing: apostrophe(3)
                )
            ),
            (
                "literal-two-content-quotes",
                multiline(
                    opening: apostrophe(3),
                    body: ["two \(apostrophe(2))"],
                    closing: apostrophe(3)
                )
            ),
            (
                "literal-three-quote-close",
                closesInBody(opening: apostrophe(3), closingLine: apostrophe(3))
            ),
            (
                "literal-four-quote-close",
                closesInBody(opening: apostrophe(3), closingLine: apostrophe(4))
            ),
            (
                "literal-five-quote-close",
                closesInBody(opening: apostrophe(3), closingLine: apostrophe(5))
            ),
            (
                "literal-backslash-does-not-escape-close",
                closesInBody(
                    opening: apostrophe(3),
                    closingLine: slash(1) + apostrophe(3)
                )
            ),
            (
                "literal-empty-same-line",
                "payload = \(apostrophe(6)) # real comment\n"
            ),
            (
                "literal-two-content-quotes-same-line-crlf",
                "payload = \(apostrophe(8)) # real comment\r\n"
            ),
        ]

        for fixture in fixtures {
            do {
                try assertCodexInstallOnlyTouchesHooks(
                    source: fixture.source,
                    named: fixture.name
                )
            } catch {
                XCTFail("\(fixture.name): \(error)")
            }
        }
    }

    func testCodexRejectsAmbiguousMultilineStringLexingBeforeMutation() throws {
        let quote = { String(repeating: "\"", count: $0) }
        let apostrophe = { String(repeating: "'", count: $0) }
        let slash = { String(repeating: "\\", count: $0) }
        let fakeFeature = "[features]\nhooks = false\n"
        let sources = [
            "payload = \(quote(3))\n\(fakeFeature)unterminated\n",
            "payload = \(apostrophe(3))\n\(fakeFeature)unterminated\n",
            "payload = \(quote(3))\n\(fakeFeature)\(quote(6))\n",
            "payload = \(apostrophe(3))\n\(fakeFeature)\(apostrophe(6))\n",
            "payload = \(quote(9))\n\(fakeFeature)",
            "payload = \(quote(3))\n\(fakeFeature)\(slash(1))\(quote(7))\n",
            "payload = \(quote(3))\n\(fakeFeature)\(quote(3)) [features]\n",
            "payload = \(quote(3))\r\n[features]\r\nhooks = false\r\n\(quote(6))\r\n",
        ]

        for (index, source) in sources.enumerated() {
            let fixture = codexFixture(named: "invalid-multiline-\(index)")
            let originalConfig = Data(source.utf8)
            let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
            try writeData(originalConfig, to: fixture.config, permissions: 0o640)
            try writeData(originalHooks, to: fixture.hooks, permissions: 0o600)

            do {
                try fixture.editor.install(vendor: .codex, bridgeURL: bridgeURL)
                XCTFail("fixture \(index) did not reject ambiguous TOML")
            } catch {
                XCTAssertEqual(
                    error as? HookConfigurationEditorError,
                    .malformedConfiguration,
                    "fixture \(index)"
                )
            }
            XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig)
            XCTAssertEqual(try Data(contentsOf: fixture.hooks), originalHooks)
            XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty)
            XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty)
        }
    }

    func testCodexAcceptsMultilineStringsInsideTOML10ContainersWithoutChangingConfig() throws {
        let fixtures: [(name: String, source: String)] = [
            (
                "official-string-array",
                "string_array = [ \"all\", 'strings', \"\"\"are the same\"\"\", '''type''' ]\n"
            ),
            (
                "multiline-array-suffix",
                [
                    "values = [",
                    "  \"\"\"first",
                    "[features]",
                    "hooks = false",
                    "\"\"\", \"next\",",
                    "]",
                ].joined(separator: "\n") + "\n"
            ),
            (
                "nested-array-inline-table",
                [
                    "records = [",
                    "  { name = \"\"\"alpha\"\"\", tags = ['''type''', \"next\"] }, # container comment",
                    "  [\"plain\", \"\"\"nested",
                    "features.hooks = false",
                    "\"\"\", { label = '''literal''' }],",
                    "]",
                ].joined(separator: "\n") + "\n"
            ),
            (
                "multiline-value-inside-inline-table",
                [
                    "record = { note = \"\"\"first",
                    "[features]",
                    "hooks = false",
                    "\"\"\", next = [\"plain\", '''type'''] }",
                ].joined(separator: "\n") + "\n"
            ),
            (
                "crlf-comments-and-trailing-comma",
                [
                    "values = [ # opening comment",
                    "  \"\"\"first",
                    "[features] hooks = false is string data",
                    "\"\"\", # value comment",
                    "  '''type''',",
                    "]",
                ].joined(separator: "\r\n") + "\r\n"
            ),
        ]

        for fixture in fixtures {
            do {
                try assertCodexInstallOnlyTouchesHooks(
                    source: fixture.source,
                    named: "container-\(fixture.name)"
                )
            } catch {
                XCTFail("\(fixture.name): \(error)")
            }
        }
    }

    func testCodexRejectsInvalidContainerGrammarBeforeAnyMutation() throws {
        let sources = [
            "payload = \"\"\"safe\"\"\" unexpected\n",
            "payload = [\"safe\"] features.hooks = false\n",
            "payload = [\"safe\", { nested = [1, 2] }\n",
            "payload = [\"\"\"first\"\"\" '''second''' ]\n",
            "payload = { first = \"\"\"one\"\"\" second = '''two''' }\n",
            "payload = [\"\"\"safe\"\"\"] hooks = false\n[features]\nhooks = false\n",
            "payload =\nfalse\n",
        ]

        for (index, source) in sources.enumerated() {
            try assertCodexInstallRejectsWithoutMutation(
                source: source,
                named: "invalid-container-\(index)"
            )
        }
    }

    func testCodexFeatureEnablementKeepsRelativeKeysInsideEveryUnrelatedTableScope() throws {
        let source = """
        title = "[features] hooks = false is data"

        ["unrelated"] # features.hooks = false in a comment
        label = "features.hooks = false"
        features.hooks = false

        [[unrelated_array]]
        features.hooks = false

        ["unrelated.name"]
        features.hooks = false

        [features]
        hooks = false # effective root
        """
        try writeData(Data(source.utf8), to: codexConfigURL)

        try makeEditor().install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(
            try String(contentsOf: codexConfigURL, encoding: .utf8),
            source.replacingOccurrences(
                of: "hooks = false # effective root",
                with: "hooks = true # effective root"
            )
        )
    }

    func testCodexInstallRejectsUnparseableUnrelatedTOMLWithoutMutation() throws {
        let sources = [
            "[\"bad\\q\"]\nvalue = 1\n[features]\nhooks = false\n",
            "\"bad\\q\" = 1\n[features]\nhooks = false\n",
            "[unclosed\nvalue = 1\n[features]\nhooks = false\n",
        ]

        for (index, source) in sources.enumerated() {
            let fixture = codexFixture(named: "unparseable-unrelated-\(index)")
            let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
            let originalConfig = Data(source.utf8)
            try writeData(originalHooks, to: fixture.hooks)
            try writeData(originalConfig, to: fixture.config)

            XCTAssertThrowsError(try fixture.editor.install(
                vendor: .codex,
                bridgeURL: bridgeURL
            )) { error in
                XCTAssertEqual(error as? HookConfigurationEditorError, .malformedConfiguration)
            }
            XCTAssertEqual(try Data(contentsOf: fixture.hooks), originalHooks)
            XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig)
            XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty)
            XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty)
        }
    }

    func testCodexInstallRejectsAmbiguousOrUnsupportedRelevantTOMLBeforeMutation() throws {
        let sources = [
            "[features]\nhooks = false\nhooks = true\n",
            "[features]\nhooks = false\ncodex_hooks = true\n",
            "[\"features\"]\nhooks = false\n",
            "[features]\n\"hooks\" = false\n",
            "features = { hooks = false }\n",
            "profile = \"safe\"\nprofile = \"other\"\n",
            "profile = \"safe\"\n[profiles.safe.features]\nhooks = [false]\n",
        ]

        for (index, source) in sources.enumerated() {
            let fixture = codexFixture(named: "invalid-\(index)")
            let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
            let originalConfig = Data(source.utf8)
            try writeData(originalHooks, to: fixture.hooks)
            try writeData(originalConfig, to: fixture.config)

            XCTAssertThrowsError(try fixture.editor.install(
                vendor: .codex,
                bridgeURL: bridgeURL
            )) { error in
                XCTAssertEqual(
                    error as? HookConfigurationEditorError,
                    .malformedConfiguration,
                    "fixture \(index)"
                )
            }
            XCTAssertEqual(try Data(contentsOf: fixture.hooks), originalHooks)
            XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig)
            XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty)
            XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty)
        }
    }

    /// Where the tests publish the server: a path with a space in it, as the
    /// owner's own has.
    private var serverURL: URL {
        URL(fileURLWithPath: "/Users/owner/Library/Application Support/Saqlume/bin/saqlume-mcp")
    }

    private var serverTable: String {
        """
        [mcp_servers.saqlume]
        command = "\(serverURL.path)"
        tool_timeout_sec = 180

        """
    }

    func testCodexGetsTheServerTable() throws {
        let original = """
        model = "gpt-5"   # the owner's
        [profiles.work]
        model = "o3"

        """
        try writeData(Data(original.utf8), to: codexConfigURL, permissions: 0o640)
        let editor = makeEditor()
        XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .missing)

        try editor.installServer(vendor: .codex, serverURL: serverURL)

        let written = try String(contentsOf: codexConfigURL, encoding: .utf8)
        XCTAssertEqual(written, original + "\n" + serverTable, "the rest of the file byte for byte")
        XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .installed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: codexHooksURL.path), "hooks are not this")
    }

    func testCodexGetsTheServerTableInAConfigItDidNotHave() throws {
        let editor = makeEditor()

        try editor.installServer(vendor: .codex, serverURL: serverURL)

        XCTAssertEqual(try String(contentsOf: codexConfigURL, encoding: .utf8), serverTable)
        XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .installed)
    }

    func testCodexServerIsRemovedAlone() throws {
        let original = """
        model = "gpt-5"

        [mcp_servers.other]
        command = "/usr/local/bin/other"

        """
        try writeData(Data(original.utf8), to: codexConfigURL, permissions: 0o640)
        let editor = makeEditor()
        try editor.installServer(vendor: .codex, serverURL: serverURL)
        let following = "\n[tui]\nnotifications = true\n"
        try writeData(
            Data((try String(contentsOf: codexConfigURL, encoding: .utf8) + following).utf8),
            to: codexConfigURL,
            permissions: 0o640
        )

        try editor.removeServer(vendor: .codex, serverURL: serverURL)

        XCTAssertEqual(try String(contentsOf: codexConfigURL, encoding: .utf8), original + following)
        XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .missing)
    }

    /// A comment the owner wrote after our table belongs to what follows it:
    /// the next table, or nothing at the end of the file. Until 2026-10-30
    /// the removal cut up to the next header and took such a comment along.
    func testCodexServerRemovalKeepsTheCommentsAfterIt() throws {
        let original = """
        model = "gpt-5"

        """
        let followers = [
            "\n# the owner's tui settings\n[tui]\nnotifications = true\n",
            "\n# first\n\n# second\n[tui]\nnotifications = true\n",
            "\n# kept for later\n",
        ]
        for following in followers {
            try writeData(Data(original.utf8), to: codexConfigURL, permissions: 0o640)
            let editor = makeEditor()
            try editor.installServer(vendor: .codex, serverURL: serverURL)
            try writeData(
                Data((try String(contentsOf: codexConfigURL, encoding: .utf8) + following).utf8),
                to: codexConfigURL,
                permissions: 0o640
            )

            try editor.removeServer(vendor: .codex, serverURL: serverURL)

            XCTAssertEqual(
                try String(contentsOf: codexConfigURL, encoding: .utf8),
                original + following,
                following
            )
            XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .missing, following)
        }
    }

    func testAForeignSaqlumeTableIsAConflict() throws {
        let foreignTable = """
        model = "gpt-5"

        [mcp_servers.saqlume]
        command = "/opt/someone/else"

        """
        let dotted = """
        mcp_servers.saqlume.command = "\(serverURL.path)"

        """
        for (name, source) in [("table", foreignTable), ("dotted", dotted)] {
            try writeData(Data(source.utf8), to: codexConfigURL, permissions: 0o640)
            let editor = makeEditor()
            XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .conflict, name)

            try editor.installServer(vendor: .codex, serverURL: serverURL)
            try editor.removeServer(vendor: .codex, serverURL: serverURL)

            XCTAssertEqual(try String(contentsOf: codexConfigURL, encoding: .utf8), source, name)
            XCTAssertEqual(editor.serverState(vendor: .codex, serverURL: serverURL), .conflict, name)
        }
    }

    func testAReinstallIsIdempotent() throws {
        try writeData(Data("model = \"gpt-5\"\n".utf8), to: codexConfigURL, permissions: 0o640)
        let editor = makeEditor()
        try editor.installServer(vendor: .codex, serverURL: serverURL)
        let once = try Data(contentsOf: codexConfigURL)
        let fileNumberOnce = try fileNumber(of: codexConfigURL)

        try editor.installServer(vendor: .codex, serverURL: serverURL)

        XCTAssertEqual(try Data(contentsOf: codexConfigURL), once)
        XCTAssertEqual(try fileNumber(of: codexConfigURL), fileNumberOnce, "not even rewritten")
    }

    func testClaudeStateIsReadFromItsConfig() throws {
        let claudeConfigURL = root.appendingPathComponent("home/.claude.json")
        let editor = makeEditor()
        XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), .missing, "no file")

        let cases: [([String: Any], MCPServerState)] = [
            (["numStartups": 3], .missing),
            (["mcpServers": ["other": ["type": "stdio", "command": "/bin/other"]]], .missing),
            (["mcpServers": ["saqlume": ["type": "stdio", "command": serverURL.path]]], .installed),
            (["mcpServers": ["saqlume": ["type": "stdio", "command": "/opt/elsewhere"]]], .conflict),
        ]
        for (config, expected) in cases {
            try writeJSON(config, to: claudeConfigURL, permissions: 0o600)
            let before = try Data(contentsOf: claudeConfigURL)
            let writtenBefore = try FileManager.default
                .attributesOfItem(atPath: claudeConfigURL.path)[.modificationDate] as? Date

            XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), expected)
            try editor.installServer(vendor: .claude, serverURL: serverURL)
            try editor.removeServer(vendor: .claude, serverURL: serverURL)

            XCTAssertEqual(try Data(contentsOf: claudeConfigURL), before, "Saqlume only reads it")
            XCTAssertEqual(
                try FileManager.default.attributesOfItem(atPath: claudeConfigURL.path)[.modificationDate]
                    as? Date,
                writtenBefore
            )
        }
    }

    /// Claude Code keeps its servers in the older `~/.claude/.config.json`
    /// while that has words in it, whatever `~/.claude.json` says.
    func testClaudeStateIsReadFromTheOlderConfigWhileItHasWords() throws {
        let current = root.appendingPathComponent("home/.claude.json")
        let legacy = claudeSettingsURL.deletingLastPathComponent().appendingPathComponent(".config.json")
        let ours: [String: Any] = ["mcpServers": ["saqlume": ["command": serverURL.path]]]
        let editor = makeEditor()

        try writeJSON(ours, to: legacy, permissions: 0o600)
        XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), .installed, "no other file")
        try writeJSON(["numStartups": 3], to: current, permissions: 0o600)
        XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), .installed, "beside another")

        try writeJSON(["numStartups": 3], to: legacy, permissions: 0o600)
        try writeJSON(ours, to: current, permissions: 0o600)
        XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), .missing, "not Claude's file now")

        try Data().write(to: legacy)
        XCTAssertEqual(editor.serverState(vendor: .claude, serverURL: serverURL), .installed, "an empty one is none")
    }

    func testAgyHasNoServerOfOurs() throws {
        let editor = makeEditor()
        XCTAssertEqual(editor.serverState(vendor: .agy, serverURL: serverURL), .unsupported)
        try editor.installServer(vendor: .agy, serverURL: serverURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: agyHooksURL.deletingLastPathComponent().path))
    }

    // MARK: - The device guard

    /// The guard is the one handler of ours that answers: synchronous, so the
    /// command waits for it, behind `Bash`, so no other tool does, and given
    /// five seconds the bridge never needs — it bounds itself at one and a
    /// half. The vendor stays last on its line, as on every line Saqlume
    /// writes.
    func testClaudeGuardEntryIsSyncBashMatcher() throws {
        try assertGuardEntryIsSyncBashMatcher(vendor: .claude, url: claudeSettingsURL)
    }

    /// Codex 0.166 reads the same entry: a matcher group, a command handler
    /// with `timeout`, and no `async`.
    func testCodexGuardEntryIsSyncBashMatcher() throws {
        try assertGuardEntryIsSyncBashMatcher(vendor: .codex, url: codexHooksURL)
    }

    /// One press writes the whole set: every event as before, the device
    /// guard beside the `PreToolUse` event handler rather than in its place,
    /// and the stop guard and the task guard beside those of their events. A second press writes the
    /// same bytes.
    func testInstallWritesGuardBesideEvents() throws {
        let editor = makeEditor()
        for (vendor, url, events) in [
            (AgentVendor.claude, claudeSettingsURL!, claudeEvents),
            (.codex, codexHooksURL!, codexEvents),
        ] {
            try editor.install(vendor: vendor, bridgeURL: bridgeURL)

            let installed = try object(at: url)
            XCTAssertEqual(Set(ownedEvents(in: installed, vendor: vendor)), Set(events), "\(vendor)")
            XCTAssertEqual(ownedCommands(in: installed, vendor: vendor).count, events.count, "\(vendor)")
            let preTool = try groups(event: "PreToolUse", object: installed)
            XCTAssertEqual(preTool.count, 4, "the event handler and the three guards, \(vendor)")
            XCTAssertNil(preTool[0]["matcher"], "\(vendor)")
            XCTAssertEqual(
                try handlers(group: preTool[0])[0]["command"] as? String,
                ownedCommand(path: bridgeURL.path, vendor: vendor)
            )
            XCTAssertEqual(preTool[1]["matcher"] as? String, "Bash", "\(vendor)")
            XCTAssertEqual(
                preTool[2]["matcher"] as? String,
                "mcp__saqlume__describe_tracker|mcp__saqlume__take_task|mcp__saqlume__set_task|mcp__saqlume__post_task",
                "\(vendor)")
            XCTAssertEqual(preTool[2]["hooks"] as? NSArray, preTool[1]["hooks"] as? NSArray, "\(vendor)")
            XCTAssertEqual(
                preTool[3]["matcher"] as? String,
                vendor == .claude ? "Edit|MultiEdit|Write|NotebookEdit" : "apply_patch", "\(vendor)")
            XCTAssertEqual(preTool[3]["hooks"] as? NSArray, preTool[1]["hooks"] as? NSArray, "\(vendor)")
            let stop = try groups(event: "Stop", object: installed)
            XCTAssertEqual(stop.count, 2, "the event handler and the stop guard, \(vendor)")
            XCTAssertEqual(
                guardGroups(in: installed, vendor: vendor).map(\.event).sorted(),
                // Claude Code's picker is answered from the window; Codex's
                // was never measured.
                vendor == .claude
                    ? ["PermissionRequest", "PreToolUse", "PreToolUse", "PreToolUse", "Stop", "UserPromptSubmit"]
                    : ["PreToolUse", "PreToolUse", "PreToolUse", "Stop", "UserPromptSubmit"],
                "\(vendor)"
            )
            if vendor == .claude {
                let picker = try groups(event: "PermissionRequest", object: installed)
                    .filter { $0["matcher"] as? String == ClaudeHookAdapter.questionGuardMatcher }
                XCTAssertEqual(picker.count, 1)
                XCTAssertEqual(
                    try handlers(group: picker[0])[0]["timeout"] as? Int,
                    Int(ClaudeHookAdapter.questionGuardTimeout),
                    "the picker waits on its owner as long as Claude Code lets it"
                )
            }
            XCTAssertEqual(
                editor.inspect(vendor: vendor, bridgeURL: bridgeURL).reasons.filter { $0 != .hooksNotTrusted },
                [],
                "what was just written is what this build stands on, \(vendor)"
            )

            let once = try Data(contentsOf: url)
            try editor.install(vendor: vendor, bridgeURL: bridgeURL)
            XCTAssertEqual(try Data(contentsOf: url), once, "installing twice writes the same thing, \(vendor)")
        }
        // agy runs every hook inside its own loop and has no guard.
        try editor.install(vendor: .agy, bridgeURL: bridgeURL)
        XCTAssertFalse(String(decoding: try Data(contentsOf: agyHooksURL), as: UTF8.self).contains("--guard"))
    }

    /// Removing takes the guard with the events: nothing of Saqlume's is left
    /// to answer for a command once the owner has taken the hooks out.
    func testRemoveTakesGuardToo() throws {
        let editor = makeEditor()
        for (vendor, url) in [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)] {
            try editor.install(vendor: vendor, bridgeURL: bridgeURL)

            try editor.remove(vendor: vendor, bridgeURL: bridgeURL)

            let removed = try object(at: url)
            XCTAssertTrue(guardGroups(in: removed, vendor: vendor).isEmpty, "\(vendor)")
            XCTAssertFalse(
                commands(in: removed).contains { $0.contains("SAQLUME_HOOK_OWNER") },
                "\(vendor)"
            )
            XCTAssertEqual(editor.inspect(vendor: vendor, bridgeURL: bridgeURL).state, .absent, "\(vendor)")
        }
    }

    /// The owner's own `PreToolUse` hook behind `Bash` looks like ours from
    /// a distance — same event, same matcher — and is his: installing,
    /// repairing a hook left pointing at an old bridge, and removing all
    /// leave his group exactly as he wrote it, in its place.
    func testOwnersOwnBashHookSurvivesInstallRepairAndRemove() throws {
        try assertOwnersOwnBashHookSurvives(vendor: .claude, url: claudeSettingsURL)
    }

    /// The same in Codex's `hooks.json`, where a group moved is a group whose
    /// review Codex keys by its place.
    func testCodexOwnersOwnBashHookSurvivesInstallRepairAndRemove() throws {
        try assertOwnersOwnBashHookSurvives(vendor: .codex, url: codexHooksURL)
    }

    private func assertOwnersOwnBashHookSurvives(
        vendor: AgentVendor,
        url: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let owners: [String: Any] = [
            "matcher": "Bash",
            "hooks": [["type": "command", "command": "/usr/local/bin/my-bash-check", "timeout": 30]],
        ]
        let lookalike: [String: Any] = [
            "matcher": "Bash",
            "hooks": [[
                "type": "command",
                "command": "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v10 '/old/saqlume-hook' --guard"
                    + " --vendor \(vendor.rawValue)",
            ]],
        ]
        let ownersBytes = try canonical(owners)
        let lookalikeBytes = try canonical(lookalike)
        try writeJSON(["hooks": ["PreToolUse": [owners, lookalike]]], to: url)
        let editor = makeEditor()

        try editor.install(vendor: vendor, bridgeURL: root.appendingPathComponent("old/saqlume-hook"))
        var preTool = try groups(event: "PreToolUse", object: try object(at: url))
        XCTAssertEqual(preTool.count, 6, file: file, line: line)
        XCTAssertEqual(try canonical(preTool[0]), ownersBytes, file: file, line: line)
        XCTAssertEqual(try canonical(preTool[1]), lookalikeBytes, file: file, line: line)

        try editor.install(vendor: vendor, bridgeURL: bridgeURL)
        let repaired = try object(at: url)
        preTool = try groups(event: "PreToolUse", object: repaired)
        XCTAssertEqual(preTool.count, 6, "the old guards and event handler replaced, not added to", file: file, line: line)
        XCTAssertEqual(try canonical(preTool[0]), ownersBytes, file: file, line: line)
        XCTAssertEqual(try canonical(preTool[1]), lookalikeBytes, file: file, line: line)
        XCTAssertEqual(
            guardGroups(in: repaired, vendor: vendor).filter { $0.event == "PreToolUse" }.compactMap {
                (($0.group["hooks"] as? [[String: Any]])?.first?["command"] as? String)
            }.filter { $0.contains("saqlume-v1 ") },
            Array(repeating: guardCommand(path: bridgeURL.path, vendor: vendor), count: 3),
            "the three guards of ours, on the new bridge",
            file: file,
            line: line
        )

        try editor.remove(vendor: vendor, bridgeURL: bridgeURL)
        let removed = try groups(event: "PreToolUse", object: try object(at: url))
        XCTAssertEqual(try removed.map(canonical), [ownersBytes, lookalikeBytes], file: file, line: line)
    }

    /// A group as bytes with sorted keys, so two groups compare byte for byte.
    private func canonical(_ group: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: group, options: [.sortedKeys])
    }

    /// The summary's stop guard (`SummaryStopGuard`): a group of its own on
    /// `Stop`, after the event handler, with no matcher — `Stop` has no tool
    /// to match — the guard's line, a `timeout`, and no `async`, so the turn
    /// waits for its word.
    func testStopGuardEntryIsSyncWithoutMatcher() throws {
        for (vendor, url) in [(AgentVendor.claude, claudeSettingsURL!), (.codex, codexHooksURL!)] {
            try makeEditor().install(vendor: vendor, bridgeURL: bridgeURL)

            let found = guardGroups(in: try object(at: url), vendor: vendor).filter { $0.event == "Stop" }
            XCTAssertEqual(found.count, 1, "\(vendor)")
            let entry = try XCTUnwrap(found.first)
            XCTAssertEqual(Set(entry.group.keys), ["hooks"], "\(vendor)")
            XCTAssertEqual(
                try handlers(group: entry.group) as NSArray,
                [[
                    "type": "command",
                    "command": guardCommand(path: bridgeURL.path, vendor: vendor),
                    "timeout": 5,
                ]] as NSArray,
                "\(vendor)"
            )
            XCTAssertEqual(try groups(event: "Stop", object: try object(at: url)).count, 2, "\(vendor)")
        }
    }

    /// A guard whose `timeout` is cut below what it needs is a guard
    /// missing: a guard that answers at once under two seconds, the picker
    /// guard under its day or with none — cut to two seconds, it took the
    /// card from the window as soon as it was shown. Codex's review of
    /// 2026-12-03, finding 7.
    func testAGuardCutShortIsMissing() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        let installed = try Data(contentsOf: claudeSettingsURL)
        let cases: [(String, String?, Any?, [HookRepairReason])] = [
            ("PermissionRequest", ClaudeHookAdapter.questionGuardMatcher, 2, [.questionGuardMissing]),
            ("PermissionRequest", ClaudeHookAdapter.questionGuardMatcher, nil, [.questionGuardMissing]),
            ("PermissionRequest", ClaudeHookAdapter.questionGuardMatcher, 86_399, [.questionGuardMissing]),
            ("PermissionRequest", ClaudeHookAdapter.questionGuardMatcher, 90_000, []),
            ("PreToolUse", "Bash", 1, [.guardMissing]),
            ("PreToolUse", "Bash", nil, []),
            ("PreToolUse", ClaudeHookAdapter.trackerGuardMatcher, 1, [.trackerGuardMissing]),
            ("PreToolUse", ClaudeHookAdapter.fileGuardMatcher, 1, [.fileGuardMissing]),
            ("Stop", nil, "5", [.stopGuardMissing]),
            ("Stop", nil, 2, []),
            ("UserPromptSubmit", nil, 1, [.taskGuardMissing]),
            ("UserPromptSubmit", nil, 5, []),
        ]
        for (event, matcher, timeout, reasons) in cases {
            var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
            var hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
            var groups = try XCTUnwrap(hooks[event] as? [[String: Any]])
            let at = try XCTUnwrap(groups.firstIndex { group in
                group["matcher"] as? String == matcher
                    && ((group["hooks"] as? [[String: Any]])?.first?["command"] as? String)?.contains("--guard") == true
            }, event)
            var handlers = try handlers(group: groups[at])
            handlers[0]["timeout"] = timeout
            groups[at]["hooks"] = handlers
            hooks[event] = groups
            object["hooks"] = hooks
            try JSONSerialization.data(withJSONObject: object).write(to: claudeSettingsURL)
            XCTAssertEqual(
                editor.inspect(vendor: .claude, bridgeURL: bridgeURL).reasons, reasons,
                "\(event) \(String(describing: timeout))"
            )
        }
    }

    private func assertGuardEntryIsSyncBashMatcher(
        vendor: AgentVendor,
        url: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try makeEditor().install(vendor: vendor, bridgeURL: bridgeURL)

        let found = guardGroups(in: try object(at: url), vendor: vendor).filter {
            $0.event == "PreToolUse" && $0.group["matcher"] as? String == "Bash"
        }
        XCTAssertEqual(found.count, 1, file: file, line: line)
        let entry = try XCTUnwrap(found.first, file: file, line: line)
        XCTAssertEqual(entry.event, "PreToolUse", file: file, line: line)
        XCTAssertEqual(Set(entry.group.keys), ["matcher", "hooks"], file: file, line: line)
        XCTAssertEqual(entry.group["matcher"] as? String, "Bash", file: file, line: line)
        let handlers = try handlers(group: entry.group)
        XCTAssertEqual(handlers.count, 1, file: file, line: line)
        XCTAssertEqual(
            handlers[0] as NSDictionary,
            [
                "type": "command",
                "command": guardCommand(path: bridgeURL.path, vendor: vendor),
                "timeout": 5,
            ] as NSDictionary,
            "no `async`: the command waits for the answer",
            file: file,
            line: line
        )
        XCTAssertTrue(
            (handlers[0]["command"] as? String)?.hasSuffix(" --guard --vendor \(vendor.rawValue)") == true,
            "the vendor stays last",
            file: file,
            line: line
        )
    }

    // MARK: - The status line

    /// With no line of the user's, ours stands alone: the bridge in its
    /// status-line mode with nothing to hand over to. The bridge is the one
    /// the hooks of the same press run, so a line never names a bridge that
    /// does not know the mode while the hooks name one that does.
    func testClaudeInstallWithoutAStatusLineWritesOursAlone() throws {
        try writeJSON(["theme": "dark"], to: claudeSettingsURL)

        try makeEditor().install(vendor: .claude, bridgeURL: bridgeURL)

        let installed = try object(at: claudeSettingsURL)
        XCTAssertEqual(
            installed["statusLine"] as? NSDictionary,
            ["type": "command", "command": statusLineCommand(path: bridgeURL.path)] as NSDictionary
        )
        XCTAssertEqual(installed["theme"] as? String, "dark")
        XCTAssertEqual(
            Set(ownedCommands(in: installed, vendor: .claude)),
            [ownedCommand(path: bridgeURL.path, vendor: .claude)],
            "the hooks run the same bridge"
        )
    }

    /// The user's own line goes inside ours word for word, and every key
    /// beside its command stays as it was; the type is the one Claude Code
    /// runs. Installing again writes the same bytes and takes no second copy.
    func testClaudeInstallWrapsTheUsersStatusLineAndKeepsItsKeys() throws {
        let users = "~/.claude/statusline.sh"
        try writeJSON([
            "statusLine": [
                "command": users,
                "padding": 2,
                "refreshInterval": 5,
                "hideVimModeIndicator": true,
                "vendor_extension": ["retained": [1, 2]],
            ],
        ], to: claudeSettingsURL)
        let editor = makeEditor()

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        let installedData = try Data(contentsOf: claudeSettingsURL)
        XCTAssertEqual(
            try object(at: claudeSettingsURL)["statusLine"] as? NSDictionary,
            [
                "type": "command",
                "command": statusLineCommand(path: bridgeURL.path, then: users),
                "padding": 2,
                "refreshInterval": 5,
                "hideVimModeIndicator": true,
                "vendor_extension": ["retained": [1, 2]],
            ] as NSDictionary
        )
        XCTAssertEqual(try backupURLs(for: claudeSettingsURL).count, 1)

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), installedData)
        XCTAssertEqual(try backupURLs(for: claudeSettingsURL).count, 1)
    }

    /// A line of ours left at an old bridge is ours to rewrite: the bridge
    /// moves, the user's line inside it stays, and ours never ends up inside
    /// ours.
    func testClaudeInstallMovesItsStatusLineToTheNewBridge() throws {
        let oldBridge = root.appendingPathComponent("old/saqlume-hook")
        for users in ["~/.claude/statusline.sh", nil] as [String?] {
            try writeJSON(
                users.map { ["statusLine": ["type": "command", "command": $0]] } ?? [:],
                to: claudeSettingsURL
            )
            let editor = makeEditor()
            try editor.install(vendor: .claude, bridgeURL: oldBridge)
            XCTAssertEqual(
                try statusLine(at: claudeSettingsURL)?["command"] as? String,
                statusLineCommand(path: oldBridge.path, then: users),
                "\(users ?? "none")"
            )

            try editor.install(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(
                try statusLine(at: claudeSettingsURL)?["command"] as? String,
                statusLineCommand(path: bridgeURL.path, then: users),
                "\(users ?? "none")"
            )
        }
    }

    /// A status line Claude Code could not run — not an object, or one
    /// without a command it can read — is no line of the user's to keep:
    /// ours stands alone in its place.
    func testClaudeInstallWritesOursAloneOverAStatusLineItCannotRead() throws {
        let unreadable: [(String, Any)] = [
            ("a string", "~/.claude/statusline.sh"),
            ("null", NSNull()),
            ("an array", ["~/.claude/statusline.sh"]),
            ("a number for the command", ["type": "command", "command": 7, "padding": 2]),
            ("no command", ["padding": 2]),
        ]
        for (name, value) in unreadable {
            try writeJSON(["statusLine": value], to: claudeSettingsURL)

            try makeEditor().install(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(
                try statusLine(at: claudeSettingsURL) as NSDictionary?,
                ["type": "command", "command": statusLineCommand(path: bridgeURL.path)] as NSDictionary,
                name
            )
        }
    }

    /// The user's line may hold anything a shell reads — quotes, a variable,
    /// a second line, even the very ending our own lines are known by. It
    /// goes into the wrapper and comes back out word for word.
    func testAStatusLineOfAnyShapeComesBackWordForWord() throws {
        let command = HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: Self.awkwardLine)
        XCTAssertEqual(command, statusLineCommand(path: bridgeURL.path, then: Self.awkwardLine))
        let owned = try XCTUnwrap(HookConfigurationEditor.ownedStatusLine(command))
        XCTAssertEqual(owned.bridgePath, bridgeURL.path)
        XCTAssertEqual(owned.then, Self.awkwardLine)
        let alone = try XCTUnwrap(HookConfigurationEditor.ownedStatusLine(
            HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: nil)
        ))
        XCTAssertEqual(alone.bridgePath, bridgeURL.path)
        XCTAssertNil(alone.then)
        try writeJSON(["statusLine": ["type": "command", "command": Self.awkwardLine]], to: claudeSettingsURL)
        let editor = makeEditor()

        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try statusLine(at: claudeSettingsURL)?["command"] as? String, command)

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try statusLine(at: claudeSettingsURL)?["command"] as? String, Self.awkwardLine)
    }

    /// What the shell makes of the wrapper: the bridge gets the user's line
    /// as one word of its arguments, byte for byte, whatever the line holds,
    /// and the bridge itself is found under a path with a quote in it.
    func testTheShellHandsTheUsersLineToTheBridgeAsOneWord() throws {
        let bridge = try argumentPrinter(at: root.appendingPathComponent("Owner's bin/saqlume-hook"))
        for then in [Self.awkwardLine, nil] + Self.unicodeEdgeLines.map(Optional.some) {
            let run = try shellRun(HookConfigurationEditor.statusLineCommand(bridgeURL: bridge, then: then))

            XCTAssertEqual(run.status, 0, then.map(Self.scalarDump) ?? "none")
            XCTAssertEqual(
                run.words,
                (["--status-line"] + (then.map { ["--then", $0] } ?? []) + ["--vendor", "claude"])
                    .map { Array($0.utf8) },
                then.map(Self.scalarDump) ?? "none"
            )
        }
    }

    /// Lines whose first or last character, or a quote inside them, a
    /// combining or prepended mark fuses with what stands beside it: wrapped,
    /// read back, repaired twice and removed, each comes back byte for byte,
    /// and ours never goes inside ours.
    func testAStatusLineWithMarksAtItsQuotesComesBackByteForByte() throws {
        for users in Self.unicodeEdgeLines {
            let name = Self.scalarDump(users)
            let wrapped = HookConfigurationEditor.statusLineCommand(bridgeURL: bridgeURL, then: users)
            let owned = try XCTUnwrap(HookConfigurationEditor.ownedStatusLine(wrapped), name)
            XCTAssertTrue(owned.bridgePath.utf8.elementsEqual(bridgeURL.path.utf8), name)
            XCTAssertEqual(owned.then.map { Array($0.utf8) }, Array(users.utf8), name)
            try writeJSON(["statusLine": ["type": "command", "command": users]], to: claudeSettingsURL)
            let editor = makeEditor()

            try editor.install(vendor: .claude, bridgeURL: bridgeURL)
            try editor.install(vendor: .claude, bridgeURL: bridgeURL)

            let command = try XCTUnwrap(try statusLine(at: claudeSettingsURL)?["command"] as? String, name)
            XCTAssertEqual(Array(command.utf8), Array(wrapped.utf8), name)

            try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

            let restored = try XCTUnwrap(try statusLine(at: claudeSettingsURL)?["command"] as? String, name)
            XCTAssertEqual(Array(restored.utf8), Array(users.utf8), name)
        }
    }

    /// A hook line names its bridge through the same quoting: a bridge path
    /// with a quote before a combining mark runs under the shell and is read
    /// back as ours, so installing twice writes the same bytes. Before the
    /// quoting went by scalars the shell met an unclosed quote there.
    func testAHookLineQuotesABridgeWithAMarkAfterAQuote() throws {
        let bridge = try argumentPrinter(at: root.appendingPathComponent("Owner'\u{301}s bin/saqlume-hook"))
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridge)
        let once = try Data(contentsOf: claudeSettingsURL)

        try editor.install(vendor: .claude, bridgeURL: bridge)

        XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), once)
        let handler = try XCTUnwrap(
            try handlers(group: try groups(event: "Stop", object: try object(at: claudeSettingsURL))[0]).first
        )
        let run = try shellRun(try XCTUnwrap(handler["command"] as? String))
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.words, ["--vendor", "claude"].map { Array($0.utf8) })
    }

    /// Only the exact shape is ours: the owner prefix, one quoted bridge, the
    /// mode, an optional line in one quoted word, and the vendor last.
    func testOnlyTheExactShapeIsOurStatusLine() {
        let quoted = "'" + bridgeURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let prefix = "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 "
        let foreign = [
            "~/.claude/statusline.sh",
            ownedCommand(path: bridgeURL.path, vendor: .claude),
            guardCommand(path: bridgeURL.path, vendor: .claude),
            prefix + quoted + " --status-line --vendor codex",
            prefix + quoted + " --status-line --vendor claude --extra",
            prefix + quoted + " --status-line --then 'a' 'b' --vendor claude",
            prefix + quoted + " --status-line --then a --vendor claude",
            prefix + quoted + " --status-line --then 'a --vendor claude",
            prefix + quoted + " --status-line --then --vendor claude",
            prefix + quoted + " --then 'a' --status-line --vendor claude",
            prefix + "'relative/saqlume-hook' --status-line --vendor claude",
            prefix + bridgeURL.path + " --status-line --vendor claude",
            "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v10 " + quoted + " --status-line --vendor claude",
        ]
        for command in foreign {
            XCTAssertNil(HookConfigurationEditor.ownedStatusLine(command), command)
        }
        XCTAssertNotNil(HookConfigurationEditor.ownedStatusLine(prefix + quoted + " --status-line --vendor claude"))
        XCTAssertEqual(
            HookConfigurationEditor.ownedStatusLine(prefix + quoted + " --status-line --then '' --vendor claude")?
                .then,
            ""
        )
    }

    /// Removing gives the user's line back where it stood, every key with
    /// it.
    func testClaudeRemoveGivesTheUsersStatusLineBack() throws {
        let users: [String: Any] = [
            "type": "command",
            "command": "~/.claude/statusline.sh",
            "padding": 2,
            "refreshInterval": 5,
        ]
        try writeJSON(["statusLine": users], to: claudeSettingsURL)
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try statusLine(at: claudeSettingsURL) as NSDictionary?, users as NSDictionary)
    }

    /// A line that was ours alone goes with the hooks, at whatever bridge it
    /// stood; everything else in the file stays.
    func testClaudeRemoveTakesAStatusLineOfOursAloneAway() throws {
        for bridge in [bridgeURL!, root.appendingPathComponent("old/saqlume-hook")] {
            try writeJSON(["theme": "dark"], to: claudeSettingsURL)
            let editor = makeEditor()
            try editor.install(vendor: .claude, bridgeURL: bridge)

            try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

            let removed = try object(at: claudeSettingsURL)
            XCTAssertNil(removed["statusLine"], bridge.path)
            XCTAssertEqual(removed["theme"] as? String, "dark", bridge.path)
        }
    }

    /// The user put his own line back himself (`/statusline` writes it
    /// anew): removing the hooks leaves it as he wrote it.
    func testClaudeRemoveLeavesAStatusLineThatIsNotOurs() throws {
        let editor = makeEditor()
        try editor.install(vendor: .claude, bridgeURL: bridgeURL)
        var settings = try object(at: claudeSettingsURL)
        let users: [String: Any] = ["type": "command", "command": "~/.claude/statusline.sh", "padding": 1]
        settings["statusLine"] = users
        try writeJSON(settings, to: claudeSettingsURL)

        try editor.remove(vendor: .claude, bridgeURL: bridgeURL)

        XCTAssertEqual(try statusLine(at: claudeSettingsURL) as NSDictionary?, users as NSDictionary)
    }

    /// A file with neither a hook of ours nor a line of ours is left byte for
    /// byte, the user's line in it and all — one Claude Code could not run
    /// too — and no copy is taken of it.
    func testRemoveLeavesAConfigWithOnlyTheUsersStatusLineByteIdentical() throws {
        let lines: [Any] = [
            ["type": "command", "command": Self.awkwardLine, "padding": 2],
            "~/.claude/statusline.sh",
            ["padding": 2],
        ]
        for line in lines {
            try writeJSON(["statusLine": line, "theme": "dark"], to: claudeSettingsURL)
            let before = try Data(contentsOf: claudeSettingsURL)

            try makeEditor().remove(vendor: .claude, bridgeURL: bridgeURL)

            XCTAssertEqual(try Data(contentsOf: claudeSettingsURL), before, "\(line)")
            XCTAssertTrue(try backupURLs(for: claudeSettingsURL).isEmpty, "\(line)")
        }
    }

    /// The status line is Claude Code's: nothing else gets one written.
    func testOnlyClaudeGetsAStatusLine() throws {
        let editor = makeEditor()
        for (vendor, url) in [(AgentVendor.codex, codexHooksURL!), (.agy, agyHooksURL!)] {
            try editor.install(vendor: vendor, bridgeURL: bridgeURL)

            XCTAssertNil(try object(at: url)["statusLine"], "\(vendor)")
        }
    }

    /// A user's line with everything a wrapper could trip on: single quotes,
    /// one of them escaped the way the wrapper escapes its own, a variable,
    /// a second line, and our own ending.
    private static let awkwardLine = "printf '%s\\n' \"$HOME\" 'it'\\''s'\necho done --vendor claude"

    /// Lines a reading by characters gets wrong at a quote: a quote that a
    /// combining mark follows, so the mark hides it from Foundation's search;
    /// a combining mark first, which fuses with the opening quote; and a
    /// prepended mark last, which fuses with the closing one.
    private static let unicodeEdgeLines = ["x'\u{301}y", "\u{301}x", "x\u{600}"]

    /// A line by its scalars, for a failure message that shows what the
    /// terminal would draw as one character.
    private static func scalarDump(_ line: String) -> String {
        line.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }

    /// A bridge that prints each of its arguments followed by a zero byte.
    private func argumentPrinter(at url: URL) throws -> URL {
        try writeData(
            Data("#!/bin/sh\nfor word in \"$@\"; do /usr/bin/printf '%s\\0' \"$word\"; done\n".utf8),
            to: url,
            permissions: 0o755
        )
        return url
    }

    /// `command` run as Claude Code runs a line, through `/bin/sh -c`: how it
    /// exited and the arguments an `argumentPrinter` bridge was handed, as
    /// bytes, so nothing compares them up to Unicode equivalence.
    private func shellRun(_ command: String) throws -> (status: Int32, words: [[UInt8]]) {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", command]
        let output = Pipe()
        shell.standardOutput = output
        try shell.run()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        let words = printed.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { Array($0) }
        return (shell.terminationStatus, words)
    }

    /// The wrapper as the design spells it, built here by hand.
    private func statusLineCommand(path: String, then: String? = nil) -> String {
        func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let then = then.map { " --then " + quote($0) } ?? ""
        return "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 \(quote(path)) --status-line\(then) --vendor claude"
    }

    private func statusLine(at url: URL) throws -> [String: Any]? {
        try object(at: url)["statusLine"] as? [String: Any]
    }

    /// What Saqlume writes into Claude's configuration: Codex's twelve, the
    /// end of a turn an API error cut and the end of a call that failed,
    /// which Codex has no events for.
    private var claudeEvents: [String] {
        [
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
            "PermissionRequest", "SubagentStart", "SubagentStop", "Stop", "PreCompact", "PostCompact",
            "StopFailure", "Interrupt", "SessionEnd",
        ]
    }

    /// Codex's: its `Interrupt` is the only word it says about a turn cut
    /// short.
    private var codexEvents: [String] {
        [
            "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
            "SubagentStart", "SubagentStop", "Stop", "PreCompact", "PostCompact", "Interrupt",
            "SessionEnd",
        ]
    }

    private func makeEditor(
        beforeReplace: @escaping (URL) throws -> Void = { _ in },
        beforeStageArtifact: @escaping (
            URL,
            HookConfigurationArtifactKind
        ) throws -> Void = { _, _ in },
        beforeRename: @escaping (URL, HookConfigurationRenamePhase) throws -> Void = { _, _ in },
        beforeDirectorySync: @escaping (URL) throws -> Void = { _ in }
    ) -> HookConfigurationEditor {
        HookConfigurationEditor(
            codexHooksURL: codexHooksURL,
            codexConfigURL: codexConfigURL,
            claudeSettingsURL: claudeSettingsURL,
            agyHooksURL: agyHooksURL,
            now: { Date(timeIntervalSince1970: 1_787_318_055) },
            beforeReplace: beforeReplace,
            beforeStageArtifact: beforeStageArtifact,
            beforeRename: beforeRename,
            beforeDirectorySync: beforeDirectorySync
        )
    }

    private func codexFixture(
        named name: String
    ) -> (editor: HookConfigurationEditor, hooks: URL, config: URL) {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        let hooks = directory.appendingPathComponent("hooks.json")
        let config = directory.appendingPathComponent("config.toml")
        return (
            HookConfigurationEditor(
                codexHooksURL: hooks,
                codexConfigURL: config,
                claudeSettingsURL: directory.appendingPathComponent("settings.json"),
                agyHooksURL: directory.appendingPathComponent("agy-hooks.json"),
                now: { Date(timeIntervalSince1970: 1_787_318_055) }
            ),
            hooks,
            config
        )
    }

    private func ownedCommand(
        path: String,
        vendor: AgentVendor,
        event: String? = nil
    ) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let event = event.map { " --event \($0)" } ?? ""
        return "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 \(quoted)\(event)"
            + " --vendor \(vendor.rawValue)"
    }

    private func assertCodexInstallOnlyTouchesHooks(
        source: String,
        named name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = codexFixture(named: "valid-multiline-\(name)")
        let originalConfig = Data(source.utf8)
        try writeData(originalConfig, to: fixture.config, permissions: 0o640)
        let originalFileNumber = try fileNumber(of: fixture.config)

        try fixture.editor.install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(
            try Data(contentsOf: fixture.config),
            originalConfig,
            name,
            file: file,
            line: line
        )
        XCTAssertEqual(
            try fileNumber(of: fixture.config),
            originalFileNumber,
            name,
            file: file,
            line: line
        )
        XCTAssertEqual(try permissions(of: fixture.config), 0o640, name, file: file, line: line)
        XCTAssertTrue(
            try backupURLs(for: fixture.config).isEmpty,
            name,
            file: file,
            line: line
        )
        let installedHooks = try Data(contentsOf: fixture.hooks)
        XCTAssertEqual(
            ownedCommands(in: try object(at: fixture.hooks), vendor: .codex).count,
            codexEvents.count,
            name,
            file: file,
            line: line
        )
        XCTAssertTrue(
            try backupURLs(for: fixture.hooks).isEmpty,
            name,
            file: file,
            line: line
        )

        try fixture.editor.install(vendor: .codex, bridgeURL: bridgeURL)

        XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig, name, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: fixture.hooks), installedHooks, name, file: file, line: line)
        XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty, name, file: file, line: line)
        XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty, name, file: file, line: line)
    }

    private func assertCodexInstallRejectsWithoutMutation(
        source: String,
        named name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = codexFixture(named: name)
        let originalConfig = Data(source.utf8)
        let originalHooks = Data("{\"description\":\"existing\",\"hooks\":{}}".utf8)
        try writeData(originalConfig, to: fixture.config, permissions: 0o640)
        try writeData(originalHooks, to: fixture.hooks, permissions: 0o600)

        XCTAssertThrowsError(
            try fixture.editor.install(vendor: .codex, bridgeURL: bridgeURL),
            name,
            file: file,
            line: line
        ) { error in
            XCTAssertEqual(
                error as? HookConfigurationEditorError,
                .malformedConfiguration,
                name,
                file: file,
                line: line
            )
        }
        XCTAssertEqual(try Data(contentsOf: fixture.config), originalConfig, name, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: fixture.hooks), originalHooks, name, file: file, line: line)
        XCTAssertTrue(try backupURLs(for: fixture.config).isEmpty, name, file: file, line: line)
        XCTAssertTrue(try backupURLs(for: fixture.hooks).isEmpty, name, file: file, line: line)
    }

    private func object(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        )
    }

    private func groups(event: String, object: [String: Any]) throws -> [[String: Any]] {
        let hooks = try XCTUnwrap(object["hooks"] as? [String: Any])
        return try XCTUnwrap(hooks[event] as? [[String: Any]])
    }

    private func handlers(group: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(group["hooks"] as? [[String: Any]])
    }

    private func commands(in object: [String: Any]) -> [String] {
        guard let hooks = object["hooks"] as? [String: Any] else { return [] }
        return hooks.values.flatMap { value -> [String] in
            guard let groups = value as? [[String: Any]] else { return [] }
            return groups.flatMap { group -> [String] in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return [] }
                return handlers.compactMap { $0["command"] as? String }
            }
        }
    }

    /// The event handlers of ours: the guard beside them is counted apart.
    private func ownedCommands(in object: [String: Any], vendor: AgentVendor) -> [String] {
        commands(in: object).filter {
            $0.hasPrefix("/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 ")
                && $0.hasSuffix(" --vendor \(vendor.rawValue)")
                && !$0.hasSuffix(" --vendor \(vendor.rawValue) --extra")
                && !$0.hasSuffix(" --guard --vendor \(vendor.rawValue)")
        }
    }

    private func guardCommand(path: String, vendor: AgentVendor) -> String {
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 \(quoted) --guard --vendor \(vendor.rawValue)"
    }

    /// Every group, on any event, that holds a guard handler of ours.
    private func guardGroups(in object: [String: Any], vendor: AgentVendor) -> [(event: String, group: [String: Any])] {
        guard let hooks = object["hooks"] as? [String: Any] else { return [] }
        return hooks.flatMap { event, value -> [(event: String, group: [String: Any])] in
            guard let groups = value as? [[String: Any]] else { return [] }
            return groups.compactMap { group in
                let handlers = group["hooks"] as? [[String: Any]] ?? []
                let holdsGuard = handlers.contains {
                    ($0["command"] as? String)?.hasSuffix(" --guard --vendor \(vendor.rawValue)") == true
                }
                return holdsGuard ? (event, group) : nil
            }
        }
    }

    private func ownedEvents(in object: [String: Any], vendor: AgentVendor) -> [String] {
        guard let hooks = object["hooks"] as? [String: Any] else { return [] }
        return hooks.compactMap { event, value in
            guard let groups = value as? [[String: Any]] else { return nil }
            let hasOwned = groups.contains { group in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return false }
                return handlers.contains { handler in
                    guard let command = handler["command"] as? String else { return false }
                    return command.hasPrefix("/usr/bin/env SAQLUME_HOOK_OWNER=saqlume-v1 ")
                        && command.hasSuffix(" --vendor \(vendor.rawValue)")
                }
            }
            return hasOwned ? event : nil
        }
    }

    private func writeJSON(
        _ object: [String: Any],
        to url: URL,
        permissions: Int = 0o600
    ) throws {
        try writeData(
            JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            to: url,
            permissions: permissions
        )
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

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue & 0o777
    }

    private func fileNumber(of url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    }

    private func backupURLs(for source: URL) throws -> [URL] {
        let prefix = source.lastPathComponent + ".saqlume-backup-"
        return try FileManager.default.contentsOfDirectory(
            at: source.deletingLastPathComponent(),
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    private func directoryNames(at url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path)
    }
}

private enum HookEditorFixtureError: Error {
    case replacementFailed
    case renameFailed
    case storageExhausted
}

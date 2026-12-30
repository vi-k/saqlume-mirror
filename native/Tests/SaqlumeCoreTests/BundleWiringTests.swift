import Foundation
import XCTest

final class BundleWiringTests: XCTestCase {
    func testLaunchAgentUsesBundleProgramAndRestartsOnlyAfterFailure() throws {
        let data = try Data(contentsOf: repositoryRoot
            .appendingPathComponent("macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        XCTAssertEqual(plist["Label"] as? String, "com.saqlume.Saqlume.helper")
        XCTAssertEqual(plist["BundleProgram"] as? String, "Contents/MacOS/SaqlumeHelper")
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        // The window waits on the helper's answers; as a default daemon its threads
        // sit at priority 20 and starve behind user work on a loaded machine.
        XCTAssertEqual(plist["ProcessType"] as? String, "Interactive")
        XCTAssertEqual(
            (plist["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool,
            false
        )
    }

    /// Linux has none of these modules, and a build here does not notice: an
    /// import outside `#if` stopped the helper's build there alone (task 385).
    func testTheModulesOfMacOSAreImportedUnderACondition() throws {
        let sources = repositoryRoot.appendingPathComponent("native/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100)
        var bare: [String] = []
        for file in files {
            var depth = 0
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                if line.hasPrefix("#if") { depth += 1 }
                if line.hasPrefix("#endif") { depth -= 1 }
                if depth == 0, ["import CryptoKit", "import os", "import Darwin"].contains(line) {
                    bare.append("\(file.lastPathComponent): \(line)")
                }
            }
        }
        XCTAssertEqual(bare, [])
    }

    func testNativeBuildScriptCopiesEverySignedBundleArtifactToStablePath() throws {
        let script = try String(
            contentsOf: repositoryRoot.appendingPathComponent("scripts/build_native.sh"),
            encoding: .utf8
        )

        XCTAssertTrue(script.hasPrefix("#!/bin/bash\nset -euo pipefail\n"))
        XCTAssertTrue(script.contains("--configuration \"${CONFIGURATION_LOWER}\""))
        XCTAssertTrue(script.contains("${CONTENTS_DIR}/MacOS/SaqlumeHelper"))
        XCTAssertTrue(script.contains("${CONTENTS_DIR}/Resources/bin/saqlume-hook"))
        // The MCP server ships beside the bridge and is signed as it is: the
        // helper publishes both from here.
        XCTAssertTrue(script.contains("${BIN_DIR}/saqlume-mcp\" \"${CONTENTS_DIR}/Resources/bin/saqlume-mcp"))
        XCTAssertTrue(script.contains("/usr/bin/codesign \"${CODESIGN_FLAGS[@]}\" \"${CONTENTS_DIR}/Resources/bin/saqlume-mcp\""))
        // The load desk's wrapper ships and is signed the same way: the
        // helper publishes it where scripts find it (task 148).
        XCTAssertTrue(script.contains("${BIN_DIR}/saqlume-run\" \"${CONTENTS_DIR}/Resources/bin/saqlume-run"))
        XCTAssertTrue(script.contains("/usr/bin/codesign \"${CODESIGN_FLAGS[@]}\" \"${CONTENTS_DIR}/Resources/bin/saqlume-run\""))
        XCTAssertTrue(script.contains("\"${CONTENTS_DIR}/Resources/bin/saqlume-mcp\" \"${CONTENTS_DIR}/Resources/bin/saqlume-run\""), "chmod")
        XCTAssertTrue(script.contains("${CONTENTS_DIR}/Library/LaunchAgents/com.saqlume.Saqlume.helper.plist"))
        // The grant script has to reach the bundle: the archive a receiver gets
        // is the app and three READMEs, with no `scripts/` anywhere in it, and
        // without the grant the closed-lid hold stays fragile with nothing the
        // owner can do about it.
        XCTAssertTrue(script.contains("${CONTENTS_DIR}/Resources/install-lid-grant.sh"))
        // «Tools → Claude and Codex Versions…» and the Health tab run the
        // script of the versions from the bundle.
        XCTAssertTrue(script.contains("${CONTENTS_DIR}/Resources/agent-versions.sh"))
        // The help on saqlume an agent answers by (task 624), where the
        // helper reads it.
        XCTAssertTrue(script.contains("README.ru.md\" \"${CONTENTS_DIR}/Resources/help/\""))
        XCTAssertTrue(script.contains("chmod 755"))
        // The helper and the hook carry what the app carries. A release app is
        // universal, and a helper that is not turns an Intel Mac into a window
        // with nothing behind it.
        XCTAssertTrue(script.contains("${ARCHS:-arm64}"), "release follows the app's architectures")
        XCTAssertTrue(script.contains("${CURRENT_ARCH:-}"), "debug stays on the one being built")
        // Signing here is not Xcode's signature taken away: Xcode still seals
        // the bundle last, and loose executables inside it have always carried
        // their own. What this asserts is the part that matters — the script
        // does not decide *which* identity, it uses the build's.
        XCTAssertTrue(script.contains("${EXPANDED_CODE_SIGN_IDENTITY:-${CODE_SIGN_IDENTITY:--}}"))
        XCTAssertEqual(
            script.components(separatedBy: "--sign").count,
            script.components(separatedBy: "--sign \"${CODESIGN_IDENTITY}\"").count,
            "every signature is the build's identity, never one the script names"
        )
    }

    func testXcodePhaseDeclaresCompleteInputsAndOutputsBeforeEmbedAndSign() throws {
        let project = try String(
            contentsOf: repositoryRoot.appendingPathComponent("macos/Runner.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )

        let phase = try XCTUnwrap(project.range(of: "Build Native Helper"))
        let embed = try XCTUnwrap(project.range(of: "Run Script"))
        XCTAssertLessThan(phase.lowerBound, embed.lowerBound)

        XCTAssertTrue(project.contains("$(SRCROOT)/Flutter/NativeInputs.xcfilelist"))
        XCTAssertTrue(project.contains("$(SRCROOT)/Flutter/NativeOutputs.xcfilelist"))
        let outputs = try String(
            contentsOf: repositoryRoot.appendingPathComponent("macos/Flutter/NativeOutputs.xcfilelist"),
            encoding: .utf8
        )
        for output in [
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/MacOS/SaqlumeHelper",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/bin/saqlume-hook",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/bin/saqlume-mcp",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/bin/saqlume-run",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Library/LaunchAgents/com.saqlume.Saqlume.helper.plist",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/install-lid-grant.sh",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/agent-versions.sh",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/help/README.md",
            "$(TARGET_BUILD_DIR)/$(CONTENTS_FOLDER_PATH)/Resources/help/README.ru.md",
        ] {
            XCTAssertTrue(outputs.contains(output), "missing output: \(output)")
        }
    }

    /// The check is the script's, so that the show, which asks it before it
    /// merges a branch, and this suite cannot judge the list differently.
    func testTheNativeInputListNamesEveryFileTheHelperIsBuiltFrom() throws {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/bash")
        check.arguments = [repositoryRoot.appendingPathComponent("scripts/native_inputs.sh").path]
        let said = Pipe()
        check.standardOutput = said
        check.standardError = said
        try check.run()
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check.waitUntilExit()

        XCTAssertEqual(check.terminationStatus, 0, words)
    }

    /// A bundle without the MCP server would install configurations that name
    /// a file the helper never published.
    func testTheBundleCheckRequiresTheMCPServer() throws {
        let script = try String(
            contentsOf: repositoryRoot.appendingPathComponent("scripts/verify_bundle.sh"),
            encoding: .utf8
        )

        XCTAssertTrue(script.contains("MCP=\"${BUNDLE}/Contents/Resources/bin/saqlume-mcp\""))
        XCTAssertTrue(script.contains("\"${HOOK}\" \"${MCP}\""))
    }

    /// A bundle without the wrapper would leave scripts at a published copy
    /// of an older build, or at none.
    func testTheBundleCheckRequiresTheLoadDesksWrapper() throws {
        let script = try String(
            contentsOf: repositoryRoot.appendingPathComponent("scripts/verify_bundle.sh"),
            encoding: .utf8
        )

        XCTAssertTrue(script.contains("RUN=\"${BUNDLE}/Contents/Resources/bin/saqlume-run\""))
        XCTAssertTrue(script.contains("\"${MCP}\" \"${RUN}\""))
    }

    /// The product the build script installs is the package's.
    func testThePackageBuildsTheWrapper() throws {
        let package = try String(
            contentsOf: repositoryRoot.appendingPathComponent("native/Package.swift"), encoding: .utf8)

        XCTAssertTrue(package.contains(".executable(name: \"saqlume-run\", targets: [\"SaqlumeRun\"])"))
        XCTAssertTrue(package.contains(".executableTarget(name: \"SaqlumeRun\", dependencies: [\"SaqlumeCore\"])"))
    }

    /// The key names where releases are published, and nothing is published yet.
    /// It used to name `saqlume/saqlume`, a repository that does not exist, so
    /// every check reached GitHub only to be told 404 — a sentence the owner
    /// reads as a defect rather than as the truth about a private project. The
    /// absence is now the fact the code reads, in release as in debug: the build
    /// reports that it has no feed. Release used to refuse the check outright,
    /// and what the receiver got for it was the helper's English sentence about
    /// a missing plist key — see `LiveHelperDaemon`.
    func testTheBundleNamesNoReleaseFeedWhileThereAreNoReleases() throws {
        let data = try Data(contentsOf: repositoryRoot.appendingPathComponent("macos/Runner/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        XCTAssertNil(plist["SaqlumeReleaseFeedURL"])
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

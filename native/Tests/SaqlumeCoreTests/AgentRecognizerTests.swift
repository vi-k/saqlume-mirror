import Foundation
import XCTest
@testable import SaqlumeCore

final class AgentRecognizerTests: XCTestCase {
    func testSignatureIsValidatedOnceUntilTheFileIdentityMoves() throws {
        let counter = SignatureCallCounter()
        let stamps = LockedStamp(
            CachingExecutableSignatureProvider.FileStamp(
                device: 1,
                inode: 2,
                size: 3,
                modified: 4
            )
        )
        let provider = CachingExecutableSignatureProvider(
            base: counter,
            capacity: 8,
            stamp: { _ in stamps.value },
            validateOffCaller: { work in work() }
        )

        // The first sight of a path answers "not yet" and leaves the hashing to
        // someone who is not the sampling loop.
        XCTAssertThrowsError(try provider.signature(forExecutableAt: "/usr/bin/agent")) {
            XCTAssertEqual($0 as? ExecutableSignatureError, .notValidatedYet)
        }
        _ = try provider.signature(forExecutableAt: "/usr/bin/agent")
        _ = try provider.signature(forExecutableAt: "/usr/bin/agent")
        let afterRepeat = counter.count
        stamps.value = CachingExecutableSignatureProvider.FileStamp(
            device: 1,
            inode: 9,
            size: 3,
            modified: 4
        )
        XCTAssertThrowsError(try provider.signature(forExecutableAt: "/usr/bin/agent"))
        _ = try provider.signature(forExecutableAt: "/usr/bin/agent")

        XCTAssertEqual(afterRepeat, 1)
        XCTAssertEqual(counter.count, 2, "a file that moved is validated again, once")
    }

    /// The sampling loop also answers the socket. Hashing three hundred
    /// megabytes on it made the helper look dead for two minutes on the owner's
    /// machine, and this is the test that keeps that off the caller.
    func testTheCallerNeverWaitsForTheFirstValidation() throws {
        let counter = SignatureCallCounter()
        let scheduled = ScheduledValidations()
        let provider = CachingExecutableSignatureProvider(
            base: counter,
            capacity: 8,
            stamp: { _ in
                CachingExecutableSignatureProvider.FileStamp(
                    device: 1, inode: 2, size: 3, modified: 4
                )
            },
            validateOffCaller: { scheduled.hold($0) }
        )

        XCTAssertThrowsError(try provider.signature(forExecutableAt: "/usr/bin/agent"))
        XCTAssertEqual(counter.count, 0, "nothing was hashed on the caller's thread")
        // A second sight while the first is still running does not queue another.
        XCTAssertThrowsError(try provider.signature(forExecutableAt: "/usr/bin/agent"))
        XCTAssertEqual(scheduled.count(), 1)

        scheduled.runAll()

        XCTAssertEqual(counter.count, 1)
        // The answer is now cached, whatever it turned out to be: asking again
        // neither throws nor hashes anything.
        XCTAssertNil(try provider.signature(forExecutableAt: "/usr/bin/agent"))
        XCTAssertEqual(counter.count, 1)
    }

    /// The cache lived in memory, so every start of the helper hashed the
    /// agents' executables again. On 2026-11-06, under a machine at full load,
    /// that took more than seven minutes, and for all of them every session of
    /// the owner's sat in the panel as asleep: «после очередного рестарта
    /// приложения все сессии показываются спящими». A verdict the file still
    /// stands behind is now kept on disk and answers at once after a restart.
    func testARestartAnswersFromTheVerdictsTheLastRunKept() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("signatures.json")
        let claude = ExecutableSignature(
            identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW"
        )
        let stamps = LockedStamp(
            CachingExecutableSignatureProvider.FileStamp(device: 1, inode: 2, size: 3, modified: 4)
        )
        func provider(_ base: any ExecutableSignatureProviding) -> CachingExecutableSignatureProvider {
            CachingExecutableSignatureProvider(
                base: base,
                capacity: 8,
                stamp: { _ in stamps.value },
                validateOffCaller: { work in work() },
                remembered: FileSignatureVerdicts(url: url)
            )
        }
        let first = provider(SignatureAnswers(["/agent": claude]))
        XCTAssertThrowsError(try first.signature(forExecutableAt: "/agent"))
        XCTAssertThrowsError(try first.signature(forExecutableAt: "/stranger"))

        let hashes = SignatureAnswers(["/agent": claude])
        let restarted = provider(hashes)

        XCTAssertEqual(try restarted.signature(forExecutableAt: "/agent"), claude)
        XCTAssertEqual(hashes.count, 0, "the kept verdict is not hashed again")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        XCTAssertEqual(permissions as? Int, 0o600)
        // A file that kept no signature is asked again: a refusal is not kept,
        // and a hash that failed once may not fail twice.
        XCTAssertThrowsError(try restarted.signature(forExecutableAt: "/stranger"))
        // A file that moved since is not what the verdict was about.
        stamps.value = CachingExecutableSignatureProvider.FileStamp(device: 1, inode: 9, size: 3, modified: 4)
        let moved = provider(hashes)
        XCTAssertThrowsError(try moved.signature(forExecutableAt: "/agent"))
    }

    /// What the helper kept is read, never trusted to be well formed.
    func testAKeptVerdictThatCannotBeReadIsNoVerdict() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("signatures.json")
        try Data("{not json".utf8).write(to: url)

        let provider = CachingExecutableSignatureProvider(
            base: SignatureAnswers([:]),
            capacity: 8,
            stamp: { _ in
                CachingExecutableSignatureProvider.FileStamp(device: 1, inode: 2, size: 3, modified: 4)
            },
            validateOffCaller: { _ in },
            remembered: FileSignatureVerdicts(url: url)
        )

        XCTAssertThrowsError(try provider.signature(forExecutableAt: "/agent")) {
            XCTAssertEqual($0 as? ExecutableSignatureError, .notValidatedYet)
        }
    }

    func testRecognizesEverySupportedOfficialCaskAndStandalonePathClass() {
        let cases: [(path: String, signature: ExecutableSignature, vendor: AgentVendor)] = [
            (
                "/opt/homebrew/Caskroom/codex/0.146.0/bin/codex",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/usr/local/Caskroom/codex/0.146.0/bin/codex",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/opt/homebrew/Caskroom/codex/0.144.1/codex-aarch64-apple-darwin",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/usr/local/Caskroom/codex/0.144.1/codex-x86_64-apple-darwin",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/opt/homebrew/Caskroom/claude-code/2.1.212/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/usr/local/Caskroom/claude-code/2.1.212/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/opt/homebrew/Caskroom/claude-code@latest/2.1.220/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/usr/local/Caskroom/claude-code@latest/2.1.220/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/Users/example/.codex/packages/standalone/releases/0.146.0/bin/codex",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/Users/example/.codex/packages/app-server-daemon/releases/0.157.1-aarch64-apple-darwin/bin/codex",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/Applications/Codex.app/Contents/MacOS/codex",
                ExecutableSignature(
                    identifier: "com.openai.codex",
                    teamIdentifier: "2DC432GLL2"
                ),
                .codex
            ),
            (
                "/Users/example/.local/share/claude/ClaudeCode.app/Contents/MacOS/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/Users/example/.local/share/codex/bin/codex",
                ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
                .codex
            ),
            (
                "/Users/example/.local/share/claude/versions/2.1.237",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/Users/example/.local/share/claude/versions/bundles/2.1.349@be07cd5420f5.3aeb3169/claude.app/Contents/MacOS/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/vendor/claude",
                ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                ),
                .claude
            ),
            (
                "/Users/example/.local/bin/agy",
                ExecutableSignature(identifier: "cli", teamIdentifier: "EQHXZ8M8AV"),
                .agy
            ),
        ]
        let paths = Dictionary(uniqueKeysWithValues: cases.map { ($0.path, $0.path) })
        let signatures = Dictionary(uniqueKeysWithValues: cases.map { ($0.path, $0.signature) })
        let recognizer = makeRecognizer(resolvedPaths: paths, signatures: signatures)

        for item in cases {
            XCTAssertEqual(
                recognizer.recognize(snapshot(path: item.path, basename: "ignored")),
                item.vendor,
                item.path
            )
        }
    }

    func testRejectsCaskAndStandaloneLookalikeComponentsWithOfficialSignatures() {
        let codexSignature = ExecutableSignature(
            identifier: "codex",
            teamIdentifier: "2DC432GLL2"
        )
        let claudeSignature = ExecutableSignature(
            identifier: "com.anthropic.claude-code",
            teamIdentifier: "Q6L2SF6YDW"
        )
        let agySignature = ExecutableSignature(
            identifier: "cli",
            teamIdentifier: "EQHXZ8M8AV"
        )
        let cases: [(path: String, signature: ExecutableSignature)] = [
            ("/tmp/opt/homebrew/Caskroom/codex/0.146.0/bin/codex", codexSignature),
            ("/opt/homebrew/Caskroom/codex-lookalike/0.146.0/bin/codex", codexSignature),
            ("/opt/homebrew/NotCaskroom/codex/0.146.0/bin/codex", codexSignature),
            ("/opt/homebrew/Caskroom/other/0.146.0/bin/codex", codexSignature),
            ("/Users/example/.codex-lookalike/packages/standalone/releases/0.146.0/bin/codex", codexSignature),
            ("/Users/example/.codex/packages/standalone-copy/releases/0.146.0/bin/codex", codexSignature),
            ("/Users/example/.codex/packages/app-server-daemon-copy/releases/0.157.1/bin/codex", codexSignature),
            ("/Applications/Codex.app-copy/Contents/MacOS/codex", codexSignature),
            ("/Applications/Codex.app/Contents/Resources/codex", codexSignature),
            ("/Users/example/.local/share/codex-copy/bin/codex", codexSignature),
            ("/opt/homebrew/lib/node_modules/@openai/codex-copy/vendor/codex", codexSignature),
            ("/tmp/opt/homebrew/Caskroom/claude-code/2.1.212/claude", claudeSignature),
            ("/opt/homebrew/Caskroom/claude-code-copy/2.1.212/claude", claudeSignature),
            ("/Users/example/.local/share/claude-copy/versions/2.1.237", claudeSignature),
            ("/Users/example/.local/share/claude/versions/2.1.237/claude", claudeSignature),
            ("/Users/example/.local/share/claude-copy/versions/bundles/2.1.349@be07/claude.app/Contents/MacOS/claude", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles-copy/2.1.349@be07/claude.app/Contents/MacOS/claude", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles/latest/claude.app/Contents/MacOS/claude", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles/2.1.349@be07/claude.app-copy/Contents/MacOS/claude", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles/2.1.349@be07/claude.app/Contents/Resources/claude", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles/2.1.349@be07/claude.app/Contents/MacOS/claude-copy", claudeSignature),
            ("/Users/example/.local/share/claude/versions/bundles/2.1.349@be07/nested/claude.app/Contents/MacOS/claude", claudeSignature),
            ("/tmp/versions/bundles/2.1.349@be07/claude.app/Contents/MacOS/claude", claudeSignature),
            ("/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code-copy/vendor/claude", claudeSignature),
            ("/Users/example/.local/share/claude/ClaudeCode.app-copy/Contents/MacOS/claude", claudeSignature),
            ("/Users/example/.local/share/claude/ClaudeCode.app/Contents/Resources/claude", claudeSignature),
            ("/Users/example/.local/bin/agy-copy", agySignature),
            ("/Users/example/.local/share/bin/agy", agySignature),
            ("/Users/example/.local/bin/vendor/agy", agySignature),
            ("/Users/example/local/bin/agy", agySignature),
        ]
        let paths = Dictionary(uniqueKeysWithValues: cases.map { ($0.path, $0.path) })
        let signatures = Dictionary(uniqueKeysWithValues: cases.map { ($0.path, $0.signature) })
        let recognizer = makeRecognizer(resolvedPaths: paths, signatures: signatures)

        for item in cases {
            XCTAssertNil(
                recognizer.recognize(snapshot(path: item.path, basename: "codex")),
                item.path
            )
        }
    }

    func testRecognizesResolvedCodexPathWithOfficialSignature() {
        let target = "/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
        let recognizer = makeRecognizer(
            resolvedPaths: ["/tmp/codex-link": target],
            signatures: [
                target: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2")
            ]
        )

        let vendor = recognizer.recognize(snapshot(path: "/tmp/codex-link", basename: "anything"))

        XCTAssertEqual(vendor, .codex)
    }

    func testRecognizesResolvedClaudePathWithOfficialSignature() {
        let target = "/Users/example/.local/share/claude/versions/2.1.237"
        let recognizer = makeRecognizer(
            resolvedPaths: [target: target],
            signatures: [
                target: ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                )
            ]
        )

        XCTAssertEqual(recognizer.recognize(snapshot(path: target, basename: "2.1.237")), .claude)
    }

    func testRejectsMatchingBasenameWithoutResolvedExecutable() {
        let recognizer = makeRecognizer(resolvedPaths: [:], signatures: [:])

        XCTAssertNil(recognizer.recognize(snapshot(path: nil, basename: "codex")))
        XCTAssertNil(recognizer.recognize(snapshot(path: "/tmp/spoof", basename: "claude")))
    }

    func testRejectsKnownPathWithWrongOrUnavailableSignature() {
        let target = "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
        let wrongSignature = makeRecognizer(
            resolvedPaths: [target: target],
            signatures: [
                target: ExecutableSignature(identifier: "codex", teamIdentifier: "ATTACKER")
            ]
        )
        let unavailableSignature = makeRecognizer(
            resolvedPaths: [target: target],
            signatures: [:]
        )

        XCTAssertNil(wrongSignature.recognize(snapshot(path: target, basename: "codex")))
        XCTAssertNil(unavailableSignature.recognize(snapshot(path: target, basename: "codex")))
    }

    func testRejectsOfficialSignatureOutsideKnownVendorPath() {
        let target = "/tmp/codex"
        let recognizer = makeRecognizer(
            resolvedPaths: [target: target],
            signatures: [
                target: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2")
            ]
        )

        XCTAssertNil(recognizer.recognize(snapshot(path: target, basename: "codex")))
    }

    func testEphemeralClassificationCanRejectContradictoryEvidence() {
        let target = "/Users/example/.local/share/claude/versions/2.1.237"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [target: target]),
            signatureProvider: DictionarySignatureProvider(signatures: [
                target: ExecutableSignature(
                    identifier: "com.anthropic.claude-code",
                    teamIdentifier: "Q6L2SF6YDW"
                )
            ]),
            argumentClassifier: FixedEphemeralClassifier(vendor: .codex)
        )

        XCTAssertNil(recognizer.recognize(snapshot(path: target, basename: "claude")))
    }

    func testSignatureInspectionFailureIsNotRecognition() {
        let target = "/Users/example/.local/share/claude/versions/2.1.237"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [target: target]),
            signatureProvider: ThrowingSignatureProvider(),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil)
        )

        XCTAssertNil(recognizer.recognize(snapshot(path: target, basename: "claude")))
    }

    func testSignatureInspectionFailureHasExplicitIndeterminateDiagnostic() throws {
        let target = "/Users/example/.local/share/claude/versions/2.1.237"
        let process = snapshot(path: target, basename: "claude")
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [target: target]),
            signatureProvider: ThrowingSignatureProvider(),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil)
        )

        let result = recognizer.recognitionResult(process)

        guard case let .indeterminate(diagnostic) = result else {
            return XCTFail("Expected an indeterminate recognition result, got \(result)")
        }
        XCTAssertEqual(diagnostic.identity, process.identity)
        XCTAssertEqual(diagnostic.operation, .signatureInspection)
        XCTAssertTrue(diagnostic.message.localizedCaseInsensitiveContains("signature"))
        XCTAssertNil(recognizer.recognize(process))
    }

    #if os(macOS)
    func testSecurityProviderDistinguishesInvalidCodeFromOperationalFailure() throws {
        let provider = SecurityExecutableSignatureProvider()
        let invalidCode = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-invalid-code-\(UUID().uuidString)")
        try Data("not a code object".utf8).write(to: invalidCode)
        defer { try? FileManager.default.removeItem(at: invalidCode) }

        XCTAssertNil(try provider.signature(forExecutableAt: invalidCode.path))

        let missingCode = invalidCode.appendingPathExtension("missing")
        XCTAssertThrowsError(try provider.signature(forExecutableAt: missingCode.path)) { error in
            guard case let .operationFailed(operation, status) =
                error as? ExecutableSignatureError else {
                return XCTFail("Expected a typed code-signing failure, got \(error)")
            }
            XCTAssertEqual(operation, "SecStaticCodeCreateWithPath")
            XCTAssertNotEqual(status, errSecSuccess)
            XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains("code-signing"))
        }
    }

    /// Claude installs itself as an application bundle that carries no sealed
    /// resource directory, and the whole point of the check is the identity of
    /// the executable, not of files nothing runs.
    func testAnAppBundleWithoutASealedResourceDirectoryStillReportsItsIdentity() throws {
        let bundle = try signedFixtureBundle(identifier: "com.saqlume.fixture")
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/_CodeSignature"))
        let executable = bundle.appendingPathComponent("Contents/MacOS/Fixture")

        let signature = try SecurityExecutableSignatureProvider()
            .signature(forExecutableAt: executable.path)

        // Before the resource seal stopped being part of the question, this was
        // nil and a real Claude session went unseen because of it.
        XCTAssertEqual(signature?.identifier, "com.saqlume.fixture")
    }

    /// The seal is not what makes an executable the vendor's. The team is, and
    /// an ad-hoc signature has none.
    func testAnAdHocSignatureIsNeverTakenForAnAgent() throws {
        let bundle = try signedFixtureBundle(identifier: "com.anthropic.claude-code")
        let executable = bundle.appendingPathComponent("Contents/MacOS/Fixture")
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [
                "/Users/example/.local/share/claude/ClaudeCode.app/Contents/MacOS/claude":
                    executable.path,
            ]),
            signatureProvider: SecurityExecutableSignatureProvider(),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil)
        )

        XCTAssertNil(recognizer.recognize(snapshot(
            path: "/Users/example/.local/share/claude/ClaudeCode.app/Contents/MacOS/claude",
            basename: "claude"
        )))
    }
    #endif

    /// An ad-hoc signed bundle shaped like an application, built where the test
    /// can take it apart.
    private func signedFixtureBundle(identifier: String) throws -> URL {
        let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
        guard FileManager.default.isExecutableFile(atPath: codesign.path) else {
            throw XCTSkip("codesign is not available on this machine")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-bundle-\(UUID().uuidString.prefix(8))")
        let bundle = root.appendingPathComponent("Fixture.app")
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.copyItem(
            at: URL(fileURLWithPath: "/bin/echo"),
            to: macOS.appendingPathComponent("Fixture"))
        try Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
            "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>CFBundleExecutable</key><string>Fixture</string>
            <key>CFBundleIdentifier</key><string>\(identifier)</string>
            </dict></plist>
            """.utf8).write(to: bundle.appendingPathComponent("Contents/Info.plist"))

        let signing = Process()
        signing.executableURL = codesign
        signing.arguments = ["--force", "--sign", "-", "--identifier", identifier, bundle.path]
        signing.standardOutput = FileHandle.nullDevice
        signing.standardError = FileHandle.nullDevice
        try signing.run()
        signing.waitUntilExit()
        guard signing.terminationStatus == 0 else {
            throw XCTSkip("codesign refused to sign the fixture bundle")
        }
        return bundle
    }

    private func makeRecognizer(
        resolvedPaths: [String: String],
        signatures: [String: ExecutableSignature]
    ) -> AgentRecognizer {
        AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: resolvedPaths),
            signatureProvider: DictionarySignatureProvider(signatures: signatures),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil)
        )
    }

    private func snapshot(path: String?, basename: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: 42, startTime: 100, uid: 501),
            parentPID: 1,
            resolvedExecutablePath: path,
            cwd: "/Users/example/project",
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 1_024,
            basename: basename
        )
    }
}

private struct DictionaryPathResolver: ExecutablePathResolving {
    let paths: [String: String]

    func resolveExecutablePath(_ path: String) -> String? {
        paths[path]
    }
}

extension AgentRecognizerTests {
    /// agy's signature names its team and little else: the identifier inside it
    /// is the bare word `cli`. The team is Google's own and only a Developer ID
    /// carries one, so the pair still answers — but the identifier alone would
    /// admit anything signed under that name, and the path therefore carries more
    /// of the weight here than it does for the other two.
    func testAgyIsRecognisedByGooglesTeamAndRefusedWithoutIt() {
        let path = "/Users/example/.local/bin/agy"
        func recognizer(_ signature: ExecutableSignature) -> AgentRecognizer {
            makeRecognizer(resolvedPaths: [path: path], signatures: [path: signature])
        }

        XCTAssertEqual(
            recognizer(ExecutableSignature(identifier: "cli", teamIdentifier: "EQHXZ8M8AV"))
                .recognize(snapshot(path: path, basename: "agy")),
            .agy
        )
        XCTAssertNil(
            recognizer(ExecutableSignature(identifier: "cli", teamIdentifier: "ATTACKER"))
                .recognize(snapshot(path: path, basename: "agy"))
        )
        XCTAssertNil(
            recognizer(ExecutableSignature(identifier: "gemini", teamIdentifier: "EQHXZ8M8AV"))
                .recognize(snapshot(path: path, basename: "agy"))
        )
    }

    /// The executable is the agent's; this run of it is not the agent's work.
    func testAServiceInvocationIsNotRecognisedAsAnAgent() {
        let path = "/opt/homebrew/Caskroom/codex/0.146.0/bin/codex"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [path: path]),
            signatureProvider: DictionarySignatureProvider(signatures: [
                path: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
            ]),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil, invocation: .service)
        )

        XCTAssertNil(recognizer.recognize(snapshot(path: path, basename: "codex")))
    }

    /// A tab that shows the supervisor's sessions is no session either, and it
    /// is told apart from a service with the name it was started by: the
    /// tracker makes a row of it while it stands in its list.
    func testAViewerIsRecognisedAsItselfAndNotAsASession() {
        let path = "/Users/example/.local/share/claude/versions/2.1.300"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [path: path]),
            signatureProvider: DictionarySignatureProvider(signatures: [
                path: ExecutableSignature(
                    identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW"
                ),
            ]),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil, invocation: .viewer("agents"))
        )
        let viewer = snapshot(path: path, basename: "claude")

        XCTAssertEqual(recognizer.recognitionResult(viewer), .viewer(.claude, subcommand: "agents"))
        XCTAssertNil(recognizer.recognize(viewer))
    }

    /// Codex's shared server is the vendor's own executable and no session, and
    /// it is told apart from every other service: what it starts is the work of
    /// the windows it serves, not of the process it happens to hang under. It
    /// runs out of a package of its own — measured 2026-09-27, codex 0.157.1.
    func testTheSharedServerIsRecognisedAsItselfAndNotAsASession() {
        let path = "/Users/example/.codex/packages/app-server-daemon/releases/0.157.1-aarch64-apple-darwin/bin/codex"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [path: path]),
            signatureProvider: DictionarySignatureProvider(signatures: [
                path: ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2"),
            ]),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil, invocation: .sharedServer)
        )
        let server = snapshot(path: path, basename: "codex")

        XCTAssertEqual(recognizer.recognitionResult(server), .sharedServer(.codex))
        XCTAssertNil(recognizer.recognize(server))
    }

    /// The vendor's file run under a name that is not the agent's is a tool —
    /// and it is said so rather than folded into «not recognised», because one
    /// such run is a session after all: Claude Code's supervisor starts a
    /// background session as the path of the version file. The arguments
    /// cannot tell the two apart; the session's own file can, and the tracker
    /// is the one that reads it.
    func testARunUnderAnotherNameIsReportedAsSuchAndIsNoSessionByItself() {
        let path = "/Users/example/.local/share/claude/versions/2.1.296"
        let recognizer = AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: [path: path]),
            signatureProvider: DictionarySignatureProvider(signatures: [
                path: ExecutableSignature(
                    identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW"
                ),
            ]),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil, invocation: .tool)
        )
        let run = snapshot(path: path, basename: "2.1.296")

        XCTAssertEqual(recognizer.recognitionResult(run), .underAnotherName(.claude))
        XCTAssertNil(recognizer.recognize(run))
    }
}

/// Claude Code deletes the version a session runs from when it updates, and
/// the provider then has no path for the session at all. TT-2375 stood in the
/// owner's panel as unloaded for that on 2026-10-19.
extension AgentRecognizerTests {
    private static let anthropic = ExecutableSignature(
        identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW"
    )

    private func recognizerOfAMissingFile(
        _ running: RunningExecutable?,
        resolvedPaths: [String: String] = [:],
        invocation: AgentInvocation = .session
    ) -> AgentRecognizer {
        AgentRecognizer(
            pathResolver: DictionaryPathResolver(paths: resolvedPaths),
            signatureProvider: ThrowingSignatureProvider(),
            argumentClassifier: FixedEphemeralClassifier(vendor: nil, invocation: invocation),
            runningExecutables: FixedRunningExecutable(executable: running)
        )
    }

    func testASessionWhoseVersionWasDeletedIsRecognisedByWhatTheKernelKept() {
        let recognizer = recognizerOfAMissingFile(RunningExecutable(
            path: "/Users/example/.local/share/claude/versions/2.1.300",
            signature: Self.anthropic
        ))

        XCTAssertEqual(
            recognizer.recognitionResult(snapshot(path: nil, basename: "claude")),
            .recognized(.claude)
        )
    }

    /// The arguments are read as for a file that is still there: the
    /// background session the supervisor starts under the version's name is
    /// still for its own file to claim.
    func testARunUnderAnotherNameIsStillOneWhenItsFileIsGone() {
        let recognizer = recognizerOfAMissingFile(
            RunningExecutable(
                path: "/Users/example/.local/share/claude/versions/2.1.300",
                signature: Self.anthropic
            ),
            invocation: .tool
        )

        XCTAssertEqual(
            recognizer.recognitionResult(snapshot(path: nil, basename: "2.1.300")),
            .underAnotherName(.claude)
        )
    }

    func testTheKernelsSignatureMustStillBeTheVendors() {
        for signature in [
            ExecutableSignature(identifier: "com.anthropic.claude-code", teamIdentifier: "ATTACKER"),
            ExecutableSignature(identifier: "com.anthropic.claude-code", teamIdentifier: nil),
            ExecutableSignature(identifier: "lookalike", teamIdentifier: "Q6L2SF6YDW"),
        ] {
            let recognizer = recognizerOfAMissingFile(RunningExecutable(
                path: "/Users/example/.local/share/claude/versions/2.1.300",
                signature: signature
            ))

            XCTAssertEqual(
                recognizer.recognitionResult(snapshot(path: nil, basename: "claude")),
                .notRecognized,
                "\(signature)"
            )
        }
    }

    /// The path picks the vendor, and only a path of the vendor's own picks one.
    func testAVendorsSignatureFromSomeoneElsesPathIsNotRecognised() {
        let recognizer = recognizerOfAMissingFile(RunningExecutable(
            path: "/Users/example/Downloads/claude",
            signature: Self.anthropic
        ))

        XCTAssertEqual(
            recognizer.recognitionResult(snapshot(path: nil, basename: "claude")),
            .notRecognized
        )
    }

    /// Started through the link, which now leads to the newer version: the link
    /// picks the vendor, the kernel's signature decides.
    func testASessionStartedThroughTheLinkIsRecognisedThroughWhereItLeads() {
        let link = "/Users/example/.local/bin/claude"
        let recognizer = recognizerOfAMissingFile(
            RunningExecutable(path: link, signature: Self.anthropic),
            resolvedPaths: [link: "/Users/example/.local/share/claude/versions/2.1.303"]
        )

        XCTAssertEqual(
            recognizer.recognitionResult(snapshot(path: nil, basename: "claude")),
            .recognized(.claude)
        )
    }

    func testAProcessTheKernelSaysNothingOfIsNotRecognised() {
        XCTAssertEqual(
            recognizerOfAMissingFile(nil).recognitionResult(snapshot(path: nil, basename: "claude")),
            .notRecognized
        )
    }

    /// Measured on TT-2375: `0x22010301`, valid, signed, hardened.
    func testOnlyARealSignatureIsTrustedFromTheKernel() {
        XCTAssertTrue(KernelRunningExecutableInspector.isTrusted(status: 0x2201_0301))
        XCTAssertFalse(KernelRunningExecutableInspector.isTrusted(status: 0x2201_0303), "ad-hoc")
        XCTAssertFalse(KernelRunningExecutableInspector.isTrusted(status: 0x2203_0301), "linker-signed")
        XCTAssertFalse(KernelRunningExecutableInspector.isTrusted(status: 0x0201_0301), "not signed")
        XCTAssertFalse(KernelRunningExecutableInspector.isTrusted(status: 0x2201_0300), "not valid")
    }

    func testTheLaunchPathIsReadFromWhereTheKernelKeepsIt() {
        var buffer: [UInt8] = [2, 0, 0, 0]
        buffer += Array("/Users/example/.local/share/claude/versions/2.1.300".utf8) + [0, 0, 0]
        buffer += Array("claude".utf8) + [0] + Array("--bg-spare".utf8) + [0]

        XCTAssertEqual(
            KernelRunningExecutableInspector.executablePath(in: buffer),
            "/Users/example/.local/share/claude/versions/2.1.300"
        )
        XCTAssertNil(KernelRunningExecutableInspector.executablePath(in: [1, 0, 0, 0, 0]))
        XCTAssertNil(KernelRunningExecutableInspector.executablePath(in: [1, 0, 0, 0] + Array("claude".utf8) + [0]))
    }

    #if os(macOS)
    /// What the kernel says is about whatever holds the PID now.
    func testTheKernelIsNotTakenForAProcessThatIsNoLongerTheOneAskedAbout() throws {
        let own = try XCTUnwrap(try DarwinLibprocSystem().processMetadata(pid: getpid())).identity
        let earlier = ProcessIdentity(pid: own.pid, startTime: own.startTime &- 1, uid: own.uid)

        XCTAssertNil(KernelRunningExecutableInspector().executable(of: earlier))
    }
    #endif
}

private struct FixedRunningExecutable: RunningExecutableInspecting {
    let executable: RunningExecutable?

    func executable(of identity: ProcessIdentity) -> RunningExecutable? {
        executable
    }
}

private struct DictionarySignatureProvider: ExecutableSignatureProviding {
    let signatures: [String: ExecutableSignature]

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        signatures[path]
    }
}

private struct ThrowingSignatureProvider: ExecutableSignatureProviding {
    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        throw RecognitionFixtureError.signatureUnavailable
    }
}

private struct FixedEphemeralClassifier: EphemeralArgumentClassifying {
    let vendor: AgentVendor?
    var invocation: AgentInvocation = .session

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: vendor, invocation: invocation)
    }
}

private enum RecognitionFixtureError: Error {
    case signatureUnavailable
}

private final class SignatureCallCounter: ExecutableSignatureProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0

    var count: Int { lock.withLock { calls } }

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        lock.withLock { calls += 1 }
        return nil
    }
}

/// Answers a signature per path and counts how often it was asked.
private final class SignatureAnswers: ExecutableSignatureProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let answers: [String: ExecutableSignature]
    private var calls = 0

    init(_ answers: [String: ExecutableSignature]) { self.answers = answers }

    var count: Int { lock.withLock { calls } }

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        lock.withLock { calls += 1 }
        return answers[path]
    }
}

/// What the card says a session runs on: the version its executable's path
/// names. The owner's question of 2026-10-28.
final class CLIVersionTests: XCTestCase {
    func testItReadsTheVersionThePathOfTheRunningFileNames() {
        let read = AgentRecognizer.cliVersion(ofExecutable:)
        XCTAssertEqual(read("/Users/owner/.local/share/claude/versions/2.1.312"), "2.1.312")
        XCTAssertEqual(
            read("/Users/owner/.codex/packages/app-server-daemon/releases/0.165.0-aarch64-apple-darwin/bin/codex"),
            "0.165.0"
        )
        XCTAssertEqual(read("/usr/local/Caskroom/codex/0.166.0-alpha.2/codex-x86_64-apple-darwin"), "0.166.0-alpha.2")
        XCTAssertEqual(read("/opt/homebrew/Caskroom/claude-code/2.1.312/claude"), "2.1.312")
        XCTAssertEqual(
            read("/Users/owner/.local/share/claude/versions/bundles/2.1.349@be07cd5420f5.3aeb3169/claude.app/Contents/MacOS/claude"),
            "2.1.349",
            "Claude Code 2.1.349 runs from a bundle the version's link leads to"
        )
    }

    func testAPathThatNamesNoVersionGivesNone() {
        let read = AgentRecognizer.cliVersion(ofExecutable:)
        XCTAssertNil(read(nil))
        XCTAssertNil(read("versions/2.1.312"), "not a path from the root")
        XCTAssertNil(read("/opt/homebrew/bin/codex"))
        XCTAssertNil(read("/Users/owner/.npm-global/lib/node_modules/@openai/codex/bin/codex.js"))
        XCTAssertNil(read("/Users/owner/.local/share/claude/versions/latest"))
        XCTAssertNil(read("/Users/owner/elsewhere/claude/versions/2.1.312"), "not Claude Code's own directory")
        XCTAssertNil(read("/opt/homebrew/Caskroom/codex/0.165.0"), "the directory, not a file in it")
        XCTAssertNil(
            read("/Users/owner/.local/share/claude/versions/bundles/latest@be07/claude.app/Contents/MacOS/claude")
        )
        XCTAssertNil(
            read("/Users/owner/elsewhere/claude/versions/bundles/2.1.349@be07/claude.app/Contents/MacOS/claude"),
            "not Claude Code's own directory"
        )
        XCTAssertNil(
            read("/Users/owner/.local/share/claude/versions/bundles/2.1.349@be07/claude.app/Contents/Resources/claude"),
            "not the bundle's executable"
        )
    }

    func testACodexFromNpmIsReadFromItsPackage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("npm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent(
            "lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64"
        )
        let bin = package.appendingPathComponent("vendor/aarch64-apple-darwin/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let manifest = package.appendingPathComponent("package.json")
        try Data(#"{"name": "@openai/codex", "version": "0.166.0-darwin-arm64"}"#.utf8).write(to: manifest)
        let executable = bin.appendingPathComponent("codex").path
        let changed = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: manifest.path)[.modificationDate] as? Date
        )

        XCTAssertNil(AgentRecognizer.cliVersion(ofExecutable: executable), "the path names none")
        XCTAssertEqual(AgentRecognizer.npmVersion(ofExecutable: executable, startedAt: changed), "0.166.0")
        XCTAssertNil(
            AgentRecognizer.npmVersion(ofExecutable: executable, startedAt: changed.addingTimeInterval(-1)),
            "updated after the process started: it runs the file from before"
        )
        try FileManager.default.removeItem(at: manifest)
        XCTAssertNil(AgentRecognizer.npmVersion(ofExecutable: executable, startedAt: changed), "no package.json")
    }

    func testOnlyACodexPlatformPackageHasANpmManifest() {
        let read = AgentRecognizer.npmManifest(ofExecutable:)
        XCTAssertEqual(
            read("/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"),
            "/opt/homebrew/lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64/package.json"
        )
        XCTAssertEqual(
            read("/Users/owner/.npm-global/lib/node_modules/@openai/codex-darwin-x64/vendor/x86_64-apple-darwin/bin/codex"),
            "/Users/owner/.npm-global/lib/node_modules/@openai/codex-darwin-x64/package.json",
            "hoisted beside the launcher"
        )
        XCTAssertEqual(
            read("/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"),
            "/opt/homebrew/lib/node_modules/@openai/codex/package.json",
            "older releases kept the binary in the launcher's own package"
        )
        XCTAssertNil(read(nil))
        XCTAssertNil(read("node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"))
        XCTAssertNil(read("/Users/owner/.npm-global/lib/node_modules/@openai/codex/bin/codex.js"))
        XCTAssertNil(read("/x/node_modules/@other/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"))
        XCTAssertNil(read("/x/node_modules/@openai/agents/vendor/aarch64-apple-darwin/bin/codex"))
    }

    func testTheManifestVersionLosesItsPlatform() {
        let read = { (text: String) in AgentRecognizer.npmVersion(ofManifest: Data(text.utf8)) }
        XCTAssertEqual(read(#"{"version": "0.166.0-darwin-arm64"}"#), "0.166.0")
        XCTAssertEqual(read(#"{"version": "0.166.0-darwin-x64"}"#), "0.166.0")
        XCTAssertEqual(read(#"{"version": "0.167.0-alpha.1"}"#), "0.167.0-alpha.1")
        XCTAssertNil(read(#"{"version": "latest"}"#))
        XCTAssertNil(read(#"{"version": 1}"#))
        XCTAssertNil(read(#"["0.166.0"]"#))
        XCTAssertNil(read("not json"))
    }

    func testOnlyAVersionLikeWordIsAVersion() {
        XCTAssertEqual(AgentRecognizer.version(of: "2.1.312"), "2.1.312")
        XCTAssertEqual(AgentRecognizer.version(of: "0.166.0-alpha.2+b1"), "0.166.0-alpha.2+b1")
        XCTAssertNil(AgentRecognizer.version(of: nil))
        XCTAssertNil(AgentRecognizer.version(of: ""))
        XCTAssertNil(AgentRecognizer.version(of: "v2.1.312"))
        XCTAssertNil(AgentRecognizer.version(of: "2.1 beta"))
        XCTAssertNil(AgentRecognizer.version(of: "2.1.312\n"))
        XCTAssertNil(AgentRecognizer.version(of: "2" + String(repeating: ".1", count: 20)))
    }
}

private final class LockedStamp: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: CachingExecutableSignatureProvider.FileStamp

    init(_ value: CachingExecutableSignatureProvider.FileStamp) { stored = value }

    var value: CachingExecutableSignatureProvider.FileStamp {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}


/// Holds the work the provider hands off, so a test can decide when it runs.
private final class ScheduledValidations: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [@Sendable () -> Void] = []

    func hold(_ work: @escaping @Sendable () -> Void) {
        lock.withLock { pending.append(work) }
    }

    func count() -> Int { lock.withLock { pending.count } }

    func runAll() {
        let work = lock.withLock { let held = pending; pending = []; return held }
        for item in work { item() }
    }
}

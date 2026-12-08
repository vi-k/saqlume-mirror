import Foundation
import XCTest
@testable import SaqlumeCore

/// Every cycle the tracker asks the recognizer about every process of the
/// owner, and nearly all of them are no agent: on 2026-11-18, under a load of
/// sixteen, `realpath` and the profile match of those took 2.6 s in thirty of
/// the helper's actor while every route waited. A process found no agent by
/// its path is that until it runs something else, so the answer is kept.
final class NotAgentMemoryTests: XCTestCase {
    private let agent = "/Users/example/.local/share/claude/versions/2.1.237"
    private let shell = "/bin/zsh"

    func testAProcessNoAgentByItsPathIsNotResolvedAgain() {
        let resolver = CountingPathResolver(paths: [shell: shell])
        let recognizer = AgentRecognizer(pathResolver: resolver)
        let process = snapshot(path: shell)

        XCTAssertEqual(recognizer.recognitionResult(process), .notRecognized)
        XCTAssertEqual(recognizer.recognitionResult(process), .notRecognized)

        XCTAssertEqual(resolver.asked, [shell])
    }

    /// `exec` keeps the pid and the start time and changes the program: the
    /// shell that became the agent is asked about anew.
    func testAProcessThatRunsAnotherProgramIsAskedAgain() {
        let resolver = CountingPathResolver(paths: [shell: shell, agent: agent])
        let recognizer = AgentRecognizer(
            pathResolver: resolver,
            signatureProvider: FixedSignature(),
            argumentClassifier: NoVerdictClassifier()
        )

        XCTAssertEqual(recognizer.recognitionResult(snapshot(path: shell)), .notRecognized)
        XCTAssertEqual(recognizer.recognitionResult(snapshot(path: agent)), .recognized(.claude))

        XCTAssertEqual(resolver.asked, [shell, agent])
    }

    /// The agent's own path goes on to its signature and its arguments every
    /// time: what they say is not kept here.
    func testAnAgentsPathIsAskedEveryTime() {
        let resolver = CountingPathResolver(paths: [agent: agent])
        let recognizer = AgentRecognizer(
            pathResolver: resolver,
            signatureProvider: FixedSignature(),
            argumentClassifier: NoVerdictClassifier()
        )

        _ = recognizer.recognitionResult(snapshot(path: agent))
        _ = recognizer.recognitionResult(snapshot(path: agent))

        XCTAssertEqual(resolver.asked, [agent, agent])
    }

    /// A path that would not resolve may be a moment's failure of the file
    /// system, and an agent among such would be lost for good: not kept.
    func testAPathThatWouldNotResolveIsAskedAgain() {
        let resolver = CountingPathResolver(paths: [:])
        let recognizer = AgentRecognizer(pathResolver: resolver)

        _ = recognizer.recognitionResult(snapshot(path: shell))
        _ = recognizer.recognitionResult(snapshot(path: shell))

        XCTAssertEqual(resolver.asked, [shell, shell])
    }

    /// Kept only for processes still running: the tracker says which.
    func testAProcessNoLongerRunningIsForgotten() {
        let resolver = CountingPathResolver(paths: [shell: shell])
        let recognizer = AgentRecognizer(pathResolver: resolver)
        let process = snapshot(path: shell)

        _ = recognizer.recognitionResult(process)
        recognizer.forgetNotAgents(except: [])
        _ = recognizer.recognitionResult(process)

        XCTAssertEqual(resolver.asked, [shell, shell])
    }

    private func snapshot(path: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: 42, startTime: 100, uid: 501),
            parentPID: 1,
            resolvedExecutablePath: path,
            cwd: "/Users/example/project",
            cpuPercent: MachineCPUShare(percent: 1),
            residentBytes: 1_024,
            basename: (path as NSString).lastPathComponent
        )
    }
}

private final class CountingPathResolver: ExecutablePathResolving, @unchecked Sendable {
    private let paths: [String: String]
    private let lock = NSLock()
    private var _asked: [String] = []
    var asked: [String] { lock.withLock { _asked } }

    init(paths: [String: String]) { self.paths = paths }

    func resolveExecutablePath(_ path: String) -> String? {
        lock.withLock { _asked.append(path) }
        return paths[path]
    }
}

private struct FixedSignature: ExecutableSignatureProviding {
    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        ExecutableSignature(identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW")
    }
}

private struct NoVerdictClassifier: EphemeralArgumentClassifying {
    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: .session)
    }
}

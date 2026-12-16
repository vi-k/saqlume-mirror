import Foundation
import XCTest
#if canImport(os)
import os
#endif
@testable import SaqlumeCore

final class TerminalPathTests: XCTestCase {
    private var folder: String!

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "terminal-path-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    /// A shell that runs its last argument with [path] as `PATH`, saying
    /// [interactive] first when started with `-i`.
    private func shell(path: String, interactive: String = "") throws -> String {
        let file = folder + "/shell"
        try """
            #!/bin/sh
            for word; do last=$word; done
            if [ "$1" = "-i" ]; then
            \(interactive)
            fi
            PATH='\(path)'
            eval "$last"
            """.write(toFile: file, atomically: true, encoding: .utf8)
        chmod(file, 0o755)
        return file
    }

    func testTakesTheMarkedAnswerAfterWhatTheProfileSays() throws {
        let path = TerminalPath(
            shell: try shell(path: "/opt/fvm/bin:bin:/usr/bin:/bin", interactive: "echo 'nvm: welcome'"),
            patience: 5)
        XCTAssertEqual(path.path(), "/opt/fvm/bin:/usr/bin:/bin", "a relative folder is dropped")
    }

    /// The patience covers each question, the login shell's too: a cold
    /// start of it took 0.27 s, and 0.5 s failed it under the full check's
    /// load (task 84's check).
    func testAShellHungOnItsProfileIsAskedAsALoginShell() throws {
        let path = TerminalPath(
            shell: try shell(path: "/login/bin:/usr/bin", interactive: "sleep 30"), patience: 2)
        let started = Date()
        XCTAssertEqual(path.path(), "/login/bin:/usr/bin")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "not the 30 s of the hung profile")
    }

    func testAnAnswerWithoutTheMarkIsAskedAgain() {
        let calls = OSAllocatedUnfairLock<[[String]]>(initialState: [])
        let path = TerminalPath(shell: "/bin/zsh", patience: 1) { _, arguments, _ in
            calls.withLock { $0.append(arguments) }
            return arguments.first == "-i" ? "printed after the answer" : "/usr/local/bin:/usr/bin"
        }
        XCTAssertEqual(path.path(), "/usr/local/bin:/usr/bin")
        XCTAssertEqual(calls.withLock { $0.map { $0.first } }, ["-i", "-l"])
    }

    func testTheAnswerIsKeptUntilForgotten() {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let path = TerminalPath(shell: "/bin/zsh", patience: 1) { _, _, _ in
            count.withLock { $0 += 1 }
            return TerminalPath.mark + "/a:/b"
        }
        XCTAssertEqual(path.path(), "/a:/b")
        XCTAssertEqual(path.path(), "/a:/b")
        XCTAssertEqual(count.withLock { $0 }, 1)
        path.forget()
        XCTAssertEqual(path.path(), "/a:/b")
        XCTAssertEqual(count.withLock { $0 }, 2)
    }

    func testAShellThatSaysNothingIsNoPathAndIsAskedNextTime() {
        let count = OSAllocatedUnfairLock(initialState: 0)
        let path = TerminalPath(shell: "/bin/zsh", patience: 1) { _, _, _ in
            count.withLock { $0 += 1 }
            return nil
        }
        XCTAssertNil(path.path())
        XCTAssertNil(path.path())
        XCTAssertEqual(count.withLock { $0 }, 4, "both ways, twice")
    }

    func testAFailingShellSaysNothing() throws {
        let file = folder + "/failing"
        try "#!/bin/sh\necho /some/bin\nexit 1\n".write(toFile: file, atomically: true, encoding: .utf8)
        chmod(file, 0o755)
        XCTAssertNil(TerminalPath.askShell(file, ["-l", "-c", "x"], 2))
    }

    func testTheOwnersShellIsAnAbsolutePath() {
        XCTAssertTrue(TerminalPath.ownersShell().hasPrefix("/"))
    }
}

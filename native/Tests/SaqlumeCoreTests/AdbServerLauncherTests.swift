import Foundation
import XCTest
@testable import SaqlumeCore

final class AdbServerLauncherTests: XCTestCase {
    /// «Somewhere it looked» is the whole answer here: a missing SDK is the
    /// owner's to fix, and he cannot fix it without knowing where we looked.
    func testWithoutABinaryTheFailureSaysWhereItLooked() {
        let launcher = AdbServerLauncher(
            candidates: [
                URL(fileURLWithPath: "/nowhere/adb"),
                URL(fileURLWithPath: "/nowhere-else/adb"),
            ],
            run: { _ in CommandOutcome(exitStatus: 0, standardError: "") }
        )

        XCTAssertThrowsError(try launcher.start()) { failure in
            XCTAssertEqual(
                failure as? AdbLaunchFailure,
                .binaryNotFound(["/nowhere/adb", "/nowhere-else/adb"])
            )
        }
    }

    func testTheFirstBinaryThatExistsIsTheOneStarted() throws {
        let second = try executableStub()
        let started = StartedBinaries()

        let launcher = AdbServerLauncher(
            candidates: [URL(fileURLWithPath: "/nowhere/adb"), second],
            run: { url in
                started.add(url)
                return CommandOutcome(exitStatus: 0, standardError: "")
            }
        )

        XCTAssertEqual(try launcher.start(), second)
        XCTAssertEqual(started.all, [second])
    }

    func testACommandThatFailsCarriesItsOwnWords() throws {
        let launcher = AdbServerLauncher(
            candidates: [try executableStub()],
            run: { _ in
                CommandOutcome(
                    exitStatus: 1,
                    standardError: "cannot bind listener: Address already in use"
                )
            }
        )

        XCTAssertThrowsError(try launcher.start()) { failure in
            XCTAssertEqual(
                failure as? AdbLaunchFailure,
                .commandFailed("cannot bind listener: Address already in use")
            )
        }
    }

    /// A command that says nothing at all still has to fail with something the
    /// panel can show.
    func testASilentFailureStillHasAWord() throws {
        let launcher = AdbServerLauncher(
            candidates: [try executableStub()],
            run: { _ in CommandOutcome(exitStatus: 9, standardError: "") }
        )

        XCTAssertThrowsError(try launcher.start()) { failure in
            XCTAssertEqual(failure as? AdbLaunchFailure, .commandFailed("exit 9"))
        }
    }

    /// The default list is the one the owner's machine actually has, and the
    /// order is «the SDK first»: that is the copy his own ritual uses.
    func testTheDefaultListStartsWithTheAndroidSdk() {
        // Android Studio's SDK on Linux is `~/Android/Sdk` (task 110).
        #if os(Linux)
        let sdk = "Android/Sdk/platform-tools/adb"
        #else
        let sdk = "Library/Android/sdk/platform-tools/adb"
        #endif
        XCTAssertEqual(
            AdbServerLauncher.defaultCandidates.first?.path,
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(sdk).path
        )
    }

    private func executableStub() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("adb-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appendingPathComponent("adb")
        try Data().write(to: binary)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: binary.path
        )
        return binary
    }
}

/// A box for what the injected launch recorded, shareable with a `@Sendable`
/// closure.
private final class StartedBinaries: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var all: [URL] { lock.withLock { urls } }

    func add(_ url: URL) {
        lock.withLock { urls.append(url) }
    }
}

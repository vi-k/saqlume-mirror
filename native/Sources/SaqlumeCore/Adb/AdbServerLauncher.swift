import Foundation

/// Why a server could not be raised.
enum AdbLaunchFailure: Error, Equatable, Sendable {
    /// No `adb` anywhere it looked, with the places in the order it looked.
    case binaryNotFound([String])
    case commandFailed(String)
}

/// The one thing in Saqlume that needs the `adb` binary.
///
/// Listing devices and every action over one go down a socket; raising a server
/// cannot. And it happens only when the owner presses for it: a server raised
/// by itself would take port 5037, and one raised in a context macOS keeps off
/// the local network holds that port while being unable to reach the phone —
/// measured 2026-09-21, together with the fact that the owner's own ritual
/// starts with `kill-server`, which Saqlume never calls.
struct AdbServerLauncher: Sendable {
    typealias Launch = @Sendable (URL) throws -> CommandOutcome

    /// Where the SDK puts it, then the two package managers, in that order:
    /// the copy under the home directory is the one the owner's own ritual
    /// uses. On Linux (task 110): Android Studio's SDK, the distribution's
    /// package, a copy by hand, a system-wide SDK.
    static let defaultCandidates: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #if os(Linux)
        return [
            home.appendingPathComponent("Android/Sdk/platform-tools/adb"),
            URL(fileURLWithPath: "/usr/bin/adb"),
            URL(fileURLWithPath: "/usr/local/bin/adb"),
            URL(fileURLWithPath: "/opt/android-sdk/platform-tools/adb"),
        ]
        #else
        return [
            home.appendingPathComponent("Library/Android/sdk/platform-tools/adb"),
            URL(fileURLWithPath: "/opt/homebrew/bin/adb"),
            URL(fileURLWithPath: "/usr/local/bin/adb"),
        ]
        #endif
    }()

    private let candidates: [URL]
    private let launch: Launch

    init(candidates: [URL] = AdbServerLauncher.defaultCandidates, run: Launch? = nil) {
        self.candidates = candidates
        launch = run ?? Self.startServer
    }

    /// Starts a server and answers with the binary that did it.
    @discardableResult
    func start() throws -> URL {
        guard let binary = candidates.first(where: {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }) else {
            throw AdbLaunchFailure.binaryNotFound(candidates.map(\.path))
        }

        let outcome: CommandOutcome
        do {
            outcome = try launch(binary)
        } catch BoundedCommandError.timedOut {
            throw AdbLaunchFailure.commandFailed("timed out")
        } catch {
            throw AdbLaunchFailure.commandFailed("\(error)")
        }
        guard outcome.exitStatus == 0 else {
            let words = outcome.standardError.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            throw AdbLaunchFailure.commandFailed(
                words.isEmpty ? "exit \(outcome.exitStatus)" : words
            )
        }
        return binary
    }

    /// `start-server` and nothing else. Ten seconds, because the first start on
    /// a machine also scans for devices.
    private static let startServer: Launch = { binary in
        try BoundedCommand(executable: binary, timeout: 10).run(["start-server"])
    }
}

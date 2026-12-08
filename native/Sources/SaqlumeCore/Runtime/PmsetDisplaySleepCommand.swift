import Foundation

/// Uses the installed macOS command, whose display session differs from a
/// direct SkyLight call inside a long-running helper. The caller serializes it
/// with lid hold/release; no child is left to issue a delayed sleep request.
///
/// The running and waiting live in `BoundedCommand`; what is left here is the
/// one thing that is about displays rather than about processes — how to read
/// what `pmset` said.
struct PmsetDisplaySleepCommand: Sendable {
    let executable: URL
    let timeout: TimeInterval
    private let command: BoundedCommand

    init(executable: URL = URL(fileURLWithPath: "/usr/bin/pmset"), timeout: TimeInterval = 2) {
        self.executable = executable
        self.timeout = timeout
        command = BoundedCommand(executable: executable, timeout: timeout)
    }

    func run() throws {
        let outcome: CommandOutcome
        do {
            outcome = try command.run(["displaysleepnow"])
        } catch BoundedCommandError.timedOut {
            throw DisplaySleepError.timedOut
        } catch {
            throw DisplaySleepError.unavailable
        }
        guard outcome.exitStatus == 0 else {
            throw DisplaySleepError.requestFailed(outcome.exitStatus)
        }
        // pmset can print a display error and still exit zero.
        guard outcome.standardError.isEmpty else {
            throw DisplaySleepError.commandRejected(outcome.standardError)
        }
    }
}

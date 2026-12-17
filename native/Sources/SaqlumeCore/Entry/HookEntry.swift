#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The hook role, `saqlume-hook`: an agent's hook event, its status line or
/// the guard, handed to the helper; never returns.
public enum HookEntry {
    /// `arguments` are those after the program's name.
    public static func run(arguments: [String]) -> Never {
        let runner = HookBridgeRunner()
        let socketURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first.map {
            $0.appendingPathComponent("Saqlume", isDirectory: true)
                .appendingPathComponent("run", isDirectory: true)
                .appendingPathComponent("helper.sock")
        }

        // The guard's reader of one build, started by the guard itself.
        if runner.readAppIdentifier(arguments: arguments, output: { try? FileHandle.standardOutput.write(contentsOf: $0) }) {
            Libc.exit(0)
        }

        // Claude Code's status line (`--status-line`): its input read whole, the
        // limits in it passed on to the helper, and the user's own line in this
        // process's place; back here only with nothing to print.
        if let statusLine = StatusLineBridge(arguments: arguments) {
            // Nothing of the bridge's own may die of a pipe; the user's line is
            // given the default back before it starts.
            signal(SIGPIPE, SIG_IGN)
            statusLine.run(socketURL: socketURL)
            Libc.exit(0)
        }

        // The guard prints its denial, or nothing, and sends no event of the
        // agent's, only its own word of a turn it sent back; all of it, stdin's
        // reading first, is given one deadline from here.
        let startedAt = DispatchTime.now()
        let guarding = HookBridgeRunner.isGuard(arguments: arguments)
        let inputDeadline = guarding ? HookBridgeRunner.guardDeadline(from: startedAt) : nil

        switch BoundedHookInputReader.read(descriptor: STDIN_FILENO, by: inputDeadline) {
        case let .read(input):
            guard let socketURL else { break }
            if guarding {
                // A reader gone from stdout must not turn the exit code into a
                // signal.
                signal(SIGPIPE, SIG_IGN)
                if let answer = runner.guardAnswer(
                    arguments: arguments, input: input, socketURL: socketURL, startedAt: startedAt,
                    bridge: HookBridgeRunner.ownExecutable()
                ) {
                    try? FileHandle.standardOutput.write(contentsOf: answer)
                }
            } else {
                signal(SIGPIPE, SIG_IGN)
                _ = runner.run(
                    arguments: arguments,
                    input: input,
                    transport: UnixSocketHookTransport(socketURL: socketURL),
                    languageBeside: socketURL,
                    output: { try? FileHandle.standardOutput.write(contentsOf: $0) }
                )
            }
        case .tooLarge:
            runner.reportInputTooLarge(arguments: arguments)
        case .unreadable:
            break
        }
        Libc.exit(0)
    }
}

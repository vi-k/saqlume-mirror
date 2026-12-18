import Foundation
#if canImport(os)
import os
#endif

/// The `PATH` the owner's terminal would give, for a periodic task's
/// command (task 84, «Запуск командой»): the helper runs under launchd with
/// the system's short `PATH`, and a command that names `gh`, `node` or
/// `fvm` would fail with `exit 127` by schedule though it runs in a
/// terminal.
///
/// The window's rule (`askAsTerminal`, `runEnvironment` in
/// `lib/console/console_launch.dart`), carried over: the shell is asked
/// interactive and login, so that `.zshrc` is read — nvm, fvm and often
/// Homebrew's line live there; whatever `.zshrc` prints comes before the
/// answer, which a mark tells apart. No marked answer within the patience —
/// a plain login shell is asked. Only absolute folders are kept. The answer
/// is kept until [forget], which the runner calls after `exit 127`.
final class TerminalPath: Sendable {
    /// What a shell answers [arguments] with: its last line with anything
    /// on it, nil when it said nothing within [patience], failed or did
    /// not start.
    typealias Ask = @Sendable (_ shell: String, _ arguments: [String], _ patience: TimeInterval) -> String?

    static let mark = "saqlume-answer:"

    private let shell: String
    private let ask: Ask
    private let patience: TimeInterval
    private let kept = OSAllocatedUnfairLock<String?>(initialState: nil)

    init(shell: String = TerminalPath.ownersShell(), patience: TimeInterval = 5, ask: @escaping Ask = TerminalPath.askShell) {
        self.shell = shell
        self.patience = patience
        self.ask = ask
    }

    /// The `PATH`, asked once and kept; nil when the shell said nothing,
    /// and then asked again next time.
    func path() -> String? {
        if let kept = kept.withLock({ $0 }) { return kept }
        let interactive = ask(shell, ["-i", "-l", "-c", "printf \"%s%s\\n\" \(Self.mark) \"$PATH\""], patience)
        let said: String?
        if let interactive, interactive.hasPrefix(Self.mark) {
            said = String(interactive.dropFirst(Self.mark.count))
        } else {
            said = ask(shell, ["-l", "-c", "printf \"%s\\n\" \"$PATH\""], patience)
        }
        let folders = (said ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        guard !folders.isEmpty else { return nil }
        let path = folders.joined(separator: ":")
        kept.withLock { $0 = path }
        return path
    }

    /// Lets go of the kept answer: a command not found may be one the
    /// owner has put on the `PATH` since.
    func forget() {
        kept.withLock { $0 = nil }
    }

    /// The owner's login shell from the user database, as a terminal
    /// starts it; when it names none, `/bin/zsh` on macOS, and on Linux,
    /// which may have no zsh, `$SHELL`, then `/bin/sh` (task 110).
    static func ownersShell(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let text = String(cString: shell)
            if text.hasPrefix("/") { return text }
        }
        return fallbackShell(environment: environment)
    }

    static func fallbackShell(environment: [String: String]) -> String {
        #if os(Linux)
        if let shell = environment["SHELL"], shell.hasPrefix("/") { return shell }
        return "/bin/sh"
        #else
        return "/bin/zsh"
        #endif
    }

    /// [Ask] for real: the shell in a group of its own, stdin from
    /// `/dev/null`, stderr let go, killed with its group once [patience] is
    /// over, which covers reading its output too — something a profile
    /// starts can hold the output open after the shell has ended.
    static let askShell: Ask = { shell, arguments, patience in
        var output: [Int32] = [-1, -1]
        guard pipe(&output) == 0 else { return nil }
        _ = fcntl(output[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(output[1], F_SETFD, FD_CLOEXEC)
        let silent = open("/dev/null", O_WRONLY | O_CLOEXEC)
        let pid = SpawnedProcess.spawn(
            shell, arguments, folder: NSHomeDirectory(),
            environment: ProcessInfo.processInfo.environment, output: output[1],
            errors: silent >= 0 ? silent : output[1])
        close(output[1])
        if silent >= 0 { close(silent) }
        defer { close(output[0]) }
        guard let pid else { return nil }

        let deadline = Date().addingTimeInterval(patience)
        var said = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 14)
        var polled = pollfd(fd: output[0], events: Int16(POLLIN), revents: 0)
        var open = true
        while open {
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { break }
            let ready = poll(&polled, 1, Int32(min(left, 1) * 1000))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            let got = buffer.withUnsafeMutableBytes { read(output[0], $0.baseAddress, $0.count) }
            if got > 0 {
                said.append(contentsOf: buffer[0..<got])
            } else if got == 0 || errno != EINTR {
                open = false
            }
        }
        var code: Int32? = nil
        while code == nil, deadline.timeIntervalSinceNow > 0 {
            code = SpawnedProcess.ended(pid)
            if code == nil { usleep(20_000) }
        }
        if code == nil || open {
            killpg(pid, SIGKILL)
            if code == nil { _ = SpawnedProcess.wait(pid) }
            return nil
        }
        guard code == 0 else { return nil }
        return lastLine(String(decoding: said, as: UTF8.self))
    }

    /// The last line of [text] with anything on it, without the spaces and
    /// tabs around it.
    static func lastLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
    }
}

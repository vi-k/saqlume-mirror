#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What a short command said when it finished.
struct CommandOutcome: Equatable, Sendable {
    let exitStatus: Int32
    /// Bounded, so a noisy command can neither grow this without limit nor
    /// postpone the deadline by filling the pipe.
    let standardError: String
}

enum BoundedCommandError: Error, Equatable, Sendable {
    /// The command could not be started, or the machinery for starting it could
    /// not be set up.
    case unavailable
    case timedOut
}

/// Runs one short command inside a long-running helper and waits for it.
///
/// Extracted from `PmsetDisplaySleepCommand` when the privileged half of the lid
/// hold needed the same care for `sudo pmset`: a second hand-written copy of
/// this is the kind of duplication that goes wrong in the copy nobody rereads.
///
/// Three properties are the point of it. The child inherits no descriptor of
/// ours, so a helper's socket and database cannot leak into it. The wait has a
/// deadline, and a child that outstays it is killed and reaped before the call
/// returns — until `waitpid` succeeds even an exited child reserves its PID, so
/// the cleanup cannot land on a reused one. And `stderr` is drained while
/// waiting, because a command that fills the pipe would otherwise block forever
/// with the deadline never checked.
///
/// A caller who passes `late` gives up the kill and keeps the rest: the child
/// past its deadline is left to finish, a thread of its own goes on draining
/// and waiting for it, and `late` hears how it ended. That is for a command
/// the kill would not stop anyway — `sudo` killed leaves the `pmset` under it
/// running as root, out of our reach, free to write when nobody is waiting.
struct BoundedCommand: Sendable {
    let executable: URL
    let timeout: TimeInterval

    init(executable: URL, timeout: TimeInterval = 2) {
        self.executable = executable
        self.timeout = timeout
    }

    /// `standardOutput` is a file the child writes its answer into, for the
    /// tools that answer nowhere else; it is made anew and readable by this
    /// user alone. Without one the answer goes to `/dev/null`.
    ///
    /// `spawned` hears the child's pid as soon as it runs, before the wait,
    /// on the calling thread: for a caller who has to leave word of the child
    /// that outlives this process.
    ///
    /// `late`, when given, is called once, from a thread of its own, after a
    /// child that outgrew the deadline ends: with what it said, or `nil` if it
    /// could not be waited for. The call has thrown `timedOut` by then. It is
    /// never called when the call returns or throws anything else.
    func run(
        _ arguments: [String] = [],
        standardOutput: URL? = nil,
        spawned: (pid_t) -> Void = { _ in },
        late: (@Sendable (CommandOutcome?) -> Void)? = nil
    ) throws -> CommandOutcome {
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { throw BoundedCommandError.unavailable }
        // Set when a watcher takes the child over, with the read end and the
        // reaping that go with it.
        var watched = false
        defer {
            if !watched { close(descriptors[0]) }
            if descriptors[1] >= 0 { close(descriptors[1]) }
        }
        guard fcntl(descriptors[0], F_SETFL, O_NONBLOCK) == 0 else {
            throw BoundedCommandError.unavailable
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            throw BoundedCommandError.unavailable
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        let configured = [
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0),
            posix_spawn_file_actions_addopen(
                &actions, STDOUT_FILENO, standardOutput?.path ?? "/dev/null",
                standardOutput == nil ? O_WRONLY : O_WRONLY | O_CREAT | O_TRUNC, 0o600
            ),
            posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDERR_FILENO),
            posix_spawn_file_actions_addclose(&actions, descriptors[0]),
            posix_spawn_file_actions_addclose(&actions, descriptors[1]),
        ]
        guard configured.allSatisfy({ $0 == 0 }) else { throw BoundedCommandError.unavailable }
        #if os(Linux)
        // Linux has no POSIX_SPAWN_CLOEXEC_DEFAULT: close the rest here.
        guard posix_spawn_file_actions_addclosefrom_np(&actions, 3) == 0 else {
            throw BoundedCommandError.unavailable
        }
        #endif

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            throw BoundedCommandError.unavailable
        }
        defer { posix_spawnattr_destroy(&attributes) }
        // Keep helper sockets/database descriptors out of the child.
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0 else {
            throw BoundedCommandError.unavailable
        }
        var pid: pid_t = 0
        let environment = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let result = try Self.withStrings([executable.path] + arguments) { argumentList in
            try Self.withStrings(environment) { environmentList in
                posix_spawn(&pid, executable.path, &actions, &attributes, argumentList, environmentList)
            }
        }
        guard result == 0 else { throw BoundedCommandError.unavailable }
        close(descriptors[1])
        descriptors[1] = -1
        spawned(pid)

        // Only this scope reaps this PID. Until waitpid succeeds, even an exited
        // child reserves its PID, so timeout cleanup cannot hit a reused PID.
        var reaped = false
        defer {
            if !reaped && !watched {
                kill(pid, SIGKILL)
                while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
            }
        }
        var output = Data()
        var status: Int32 = 0
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            Self.drain(descriptors[0], into: &output)
            let finished = waitpid(pid, &status, WNOHANG)
            if finished == pid {
                reaped = true
                break
            }
            if finished == -1 && errno != EINTR {
                if errno == ECHILD { reaped = true }
                throw BoundedCommandError.unavailable
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                if let late {
                    watched = true
                    Self.watch(
                        pid, reading: descriptors[0], said: output, late: late
                    )
                }
                throw BoundedCommandError.timedOut
            }
            usleep(10_000)
        }
        Self.drain(descriptors[0], into: &output)
        return Self.outcome(status: status, said: output)
    }

    /// Waits on its own thread for a child the call stopped waiting for, and
    /// owns what the call owned of it: the read end and the reaping. Polls,
    /// as the call did, because a child that fills the pipe never exits; ten
    /// times slower, because nobody is waiting for the answer any more.
    private static func watch(
        _ pid: pid_t,
        reading descriptor: Int32,
        said: Data,
        late: @escaping @Sendable (CommandOutcome?) -> Void
    ) {
        let watcher = Thread {
            var output = said
            var status: Int32 = 0
            var outcome: CommandOutcome?
            while true {
                drain(descriptor, into: &output)
                let finished = waitpid(pid, &status, WNOHANG)
                if finished == pid {
                    drain(descriptor, into: &output)
                    outcome = Self.outcome(status: status, said: output)
                    break
                }
                if finished == -1 && errno != EINTR { break }
                usleep(100_000)
            }
            close(descriptor)
            late(outcome)
        }
        watcher.name = "saqlume.late-command"
        watcher.start()
    }

    private static func outcome(
        status: Int32, said output: Data
    ) -> CommandOutcome {
        let signal = status & 0x7f
        let exitStatus = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        let said = String(decoding: output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return CommandOutcome(exitStatus: exitStatus, standardError: said)
    }

    private static func drain(_ descriptor: Int32, into output: inout Data) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        // Bound both stored diagnostics and each drain, so noisy stderr cannot
        // consume unbounded memory or postpone the timeout indefinitely.
        for _ in 0..<16 {
            let count = read(descriptor, &buffer, buffer.count)
            guard count > 0 else { return }
            if output.count < 4096 {
                output.append(contentsOf: buffer.prefix(min(count, 4096 - output.count)))
            }
        }
    }

    private static func withStrings<T>(
        _ values: [String], _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T
    ) throws -> T {
        var strings = values.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        guard strings.allSatisfy({ $0 != nil }) else { throw BoundedCommandError.unavailable }
        strings.append(nil)
        return try strings.withUnsafeMutableBufferPointer { try body($0.baseAddress!) }
    }
}

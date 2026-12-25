#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The command of a run: started with `posix_spawnp`, found by `PATH` as a
/// shell finds it, in the wrapper's process group (a terminal's Ctrl-C
/// reaches it as it would without the wrapper), with only 0, 1 and 2 of the
/// wrapper's descriptors: the socket to the helper and the lock of the place
/// stay the wrapper's, and go with it (н.5).
enum LoadRunCommand {
    enum SpawnFailure: Error, Equatable {
        case failed(code: Int32, message: String)
    }

    /// Starts `argv` in `environment`; its pid. `defaultSignals` are put
    /// back to their default in the command: the wrapper ignores them itself
    /// to see them through its event loop, and an ignored signal stays
    /// ignored across `exec`. The command blocks no signal either: a mask
    /// stays across `exec` too, and one the wrapper was started with (a
    /// Dispatch thread's, which blocks nearly all) kept TERM from a command
    /// it ran on Linux till the tree was killed (task 109).
    static func spawn(
        _ argv: [String], environment: [String: String], defaultSignals: [Int32]
    ) throws(SpawnFailure) -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in defaultSignals { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in [0, 1, 2] where fcntl(descriptor, F_GETFD) != -1 {
            posix_spawn_file_actions_addinherit_np(&actions, descriptor)
        }
        #if os(Linux)
        posix_spawn_file_actions_addclosefrom_np(&actions, 3)
        #endif

        let arguments = argv.map { strdup($0) } + [nil]
        let variables = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in arguments { free(pointer) }
            for pointer in variables { free(pointer) }
        }
        var pid: pid_t = 0
        let result = posix_spawnp(&pid, argv[0], &actions, &attributes, arguments, variables)
        guard result == 0 else {
            let message = "\(argv[0]): \(String(cString: strerror(result)))"
            throw .failed(code: result == ENOENT ? 127 : 126, message: message)
        }
        return pid
    }

    /// The command's end as a shell gives it: its code, or 128 and the
    /// signal that ended it. Nil while it runs.
    static func reap(_ pid: pid_t, wait: Bool) -> Int32? {
        var status: Int32 = 0
        while true {
            let found = waitpid(pid, &status, wait ? 0 : WNOHANG)
            if found == pid { return code(status) }
            if found < 0, errno == EINTR { continue }
            // ECHILD: somebody else reaped it, which nobody in this process
            // does; the end is unknown.
            if found < 0 { return 128 + SIGKILL }
            return nil
        }
    }

    /// CONT to `root` and every stopped process of its tree, the leaves
    /// first; to `root` alone where the table cannot be read, as in a
    /// sandbox. The table is of the whole machine, and one process of it
    /// failing to be read fails it: it is read again, for a step left
    /// stopped would stand for good. False when it could not be read and
    /// `root` alone was woken.
    @discardableResult
    static func wakeTree(
        _ root: pid_t, table: () throws -> [ProcessSnapshot] = { try LibprocProcessProvider().snapshot() }
    ) -> Bool {
        var processes: [ProcessSnapshot] = []
        for _ in 0..<wakeReads {
            if let read = try? table() {
                processes = read
                break
            }
        }
        let standing = Set(processes.filter(\.stopped).map(\.identity))
        if let top = processes.first(where: { $0.identity.pid == root }) {
            for process in RunTreeStop.tree(of: top.identity, in: processes) where standing.contains(process) {
                kill(process.pid, SIGCONT)
            }
        }
        kill(root, SIGCONT)
        return !processes.isEmpty
    }

    /// How many times the table is read before `root` alone is woken.
    static let wakeReads = 3

    /// `WIFEXITED`, `WEXITSTATUS` and `WTERMSIG`, which Swift does not see.
    static func code(_ status: Int32) -> Int32 {
        let signal = status & 0x7F
        if signal == 0 { return (status >> 8) & 0xFF }
        return 128 + signal
    }
}

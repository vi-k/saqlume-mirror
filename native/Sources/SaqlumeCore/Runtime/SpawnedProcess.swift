import Foundation

/// A child started straight with `posix_spawn`, as the tracker's git and a
/// periodic task's command are (task 84): stdin from a file, stdout and
/// stderr to descriptors the caller gives, none of this process's other
/// descriptors, an empty signal mask, every signal at its default and a
/// process group of its own. A signal to the helper's group, as launchd
/// sends ending the helper, does not reach it; `killpg` of its group
/// reaches it and everything it started.
enum SpawnedProcess {
    /// Starts [tool] with [arguments] in [folder]; its pid, or nil when it
    /// could not start. [output] and [errors] are dup'ed onto its stdout
    /// and stderr; the caller closes its own copies. With [inputDescriptor]
    /// its stdin is that, such as a pipe's end, and not a file.
    static func spawn(
        _ tool: String, _ arguments: [String], folder: String, environment: [String: String],
        input: String = "/dev/null", inputDescriptor: Int32? = nil, output: Int32, errors: Int32
    ) -> pid_t? {
        spawn(
            tool, arguments, folder: folder, environment: environment,
            streams: .given(input: input, inputDescriptor: inputDescriptor, output: output, errors: errors))
    }

    /// Starts [tool] in this process's own group, on its stdin, stdout and
    /// stderr: in the foreground of a terminal, where Ctrl+C and Ctrl+Z reach
    /// both (task 522).
    static func spawnBeside(
        _ tool: String, _ arguments: [String], folder: String, environment: [String: String]
    ) -> pid_t? {
        spawn(tool, arguments, folder: folder, environment: environment, streams: .own)
    }

    private enum Streams {
        case given(input: String, inputDescriptor: Int32?, output: Int32, errors: Int32)
        /// This process's own, and its group.
        case own
    }

    private static func spawn(
        _ tool: String, _ arguments: [String], folder: String, environment: [String: String], streams: Streams
    ) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        var flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
        var configured = [posix_spawn_file_actions_addchdir_np(&actions, folder)]
        switch streams {
        case let .given(input, inputDescriptor, output, errors):
            flags |= POSIX_SPAWN_SETPGROUP
            configured += [
                inputDescriptor.map { posix_spawn_file_actions_adddup2(&actions, $0, STDIN_FILENO) }
                    ?? posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, input, O_RDONLY, 0),
                posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO),
                posix_spawn_file_actions_adddup2(&actions, errors, STDERR_FILENO),
                posix_spawnattr_setpgroup(&attributes, 0),
            ]
        case .own:
            // Onto itself: the child keeps it past `CLOEXEC_DEFAULT`.
            configured += [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO].map {
                posix_spawn_file_actions_adddup2(&actions, $0, $0)
            }
        }
        configured += [
            posix_spawnattr_setflags(&attributes, Int16(flags)),
            posix_spawnattr_setsigmask(&attributes, &noSignals),
            posix_spawnattr_setsigdefault(&attributes, &allSignals),
        ]
        guard configured.allSatisfy({ $0 == 0 }) else { return nil }
        #if os(Linux)
        // Linux has no POSIX_SPAWN_CLOEXEC_DEFAULT: close the rest here.
        guard posix_spawn_file_actions_addclosefrom_np(&actions, 3) == 0 else { return nil }
        #endif

        var pid: pid_t = 0
        let spawned = withCStrings([tool] + arguments) { argv in
            withCStrings(environment.map { "\($0.key)=\($0.value)" }) { envp in
                posix_spawn(&pid, tool, &actions, &attributes, argv, envp)
            }
        }
        return spawned == 0 ? pid : nil
    }

    /// Reaps [pid]: its exit as a shell says it, killed by a signal being
    /// 128 and its number, never 0; nil when it cannot be waited for.
    static func wait(_ pid: pid_t) -> Int32? {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            guard errno == EINTR else { return nil }
        }
        return code(status)
    }

    /// [pid]'s exit if it has ended, reaped; nil while it runs. One that
    /// cannot be waited for is ended, -1.
    static func ended(_ pid: pid_t) -> Int32? {
        var status: Int32 = 0
        switch waitpid(pid, &status, WNOHANG) {
        case 0: return nil
        case -1: return errno == EINTR ? nil : -1
        default: return code(status)
        }
    }

    /// A wait status as a shell's exit code.
    static func code(_ status: Int32) -> Int32 {
        let signal = status & 0x7f
        return signal == 0 ? (status >> 8) & 0xff : 128 + signal
    }

    /// Calls [body] with [strings] as a C array ending in a null pointer;
    /// -1 when one cannot be copied.
    static func withCStrings(
        _ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Int32
    ) -> Int32 {
        var copies = strings.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        guard copies.allSatisfy({ $0 != nil }) else { return -1 }
        copies.append(nil)
        return copies.withUnsafeBufferPointer { body($0.baseAddress!) }
    }
}

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore

/// A shell on a terminal of its own, as the window gives the owner one: a
/// pty whose other end the shell has for its controlling terminal.
final class TestTerminal: @unchecked Sendable {
    let shell: pid_t
    private let master: Int32
    private let lock = NSLock()
    private var heard = Data()
    private var closing = false
    private var closed = false
    private var reaped: Int32?

    /// The shells of this machine, each with what keeps its owner's files
    /// out; fish only where it is installed.
    static let shells: [(name: String, path: String, arguments: [String])] = [
        ("zsh", ["/bin/zsh", "/usr/bin/zsh"], ["-f", "-i"]),
        ("bash", ["/bin/bash"], ["--norc", "--noprofile", "-i"]),
        ("fish", ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"], ["--no-config", "-i"]),
    ].compactMap { shell in
        shell.1.first { FileManager.default.isExecutableFile(atPath: $0) }.map { (shell.0, $0, shell.2) }
    }

    init?(_ path: String, _ arguments: [String], environment: [String: String], folder: String) {
        // Not `posix_openpt` and `ptsname`: Swift's Glibc module, built
        // without `_GNU_SOURCE`, does not have them.
        var size = winsize(ws_row: 24, ws_col: 200, ws_xpixel: 0, ws_ypixel: 0)
        var ours: Int32 = -1
        var theirs: Int32 = -1
        guard openpty(&ours, &theirs, nil, nil, &size) == 0 else { return nil }
        master = ours
        for descriptor in [ours, theirs] { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        let terminal = ttyname(theirs).map { String(cString: $0) }
        Libc.close(theirs)
        guard let name = terminal else {
            Libc.close(ours)
            return nil
        }
        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        #else
        var actions = posix_spawn_file_actions_t()
        var attributes = posix_spawnattr_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        // The first terminal a session's leader opens is the session's: `sh`
        // opens it, since one opened by the spawn itself is not on macOS.
        #if canImport(Darwin)
        let ownSession = Int32(POSIX_SPAWN_SETSID)
        #else
        // glibc's and musl's `POSIX_SPAWN_SETSID`, which the first hides
        // behind `_GNU_SOURCE`.
        let ownSession: Int32 = 0x80
        #endif
        // Every signal as in a terminal of the owner's: a worker thread of
        // Dispatch on Linux, which an `async` case runs on, blocks nearly
        // all, and a shell that took that over never hears its terminal go.
        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        let flags = ownSession | Int32(POSIX_SPAWN_SETSIGMASK) | Int32(POSIX_SPAWN_SETSIGDEF)
        guard posix_spawnattr_setsigmask(&attributes, &noSignals) == 0,
            posix_spawnattr_setsigdefault(&attributes, &allSignals) == 0,
            posix_spawnattr_setflags(&attributes, Int16(flags)) == 0
        else {
            Libc.close(master)
            return nil
        }
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0)
        }
        posix_spawn_file_actions_addchdir_np(&actions, folder)
        var pid: pid_t = 0
        var all = ProcessInfo.processInfo.environment
        all["TERM"] = "xterm-256color"
        for (name, value) in environment { all[name] = value }
        let opening = ["/bin/sh", "-c", "exec <>\"$0\" >&0 2>&0; exec \"$@\"", name, path] + arguments
        let spawned = SpawnedProcess.withCStrings(opening) { argv in
            SpawnedProcess.withCStrings(all.map { "\($0.key)=\($0.value)" }) { envp in
                posix_spawn(&pid, "/bin/sh", &actions, &attributes, argv, envp)
            }
        }
        guard spawned == 0 else {
            Libc.close(master)
            return nil
        }
        shell = pid
        let master = self.master
        Thread.detachNewThread { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 1 << 14)
            while true {
                // Closed by its reader alone, between two reads: a close
                // waits for a read under way for as long as any process has
                // the other end.
                guard let self, !self.lock.withLock({ self.closing }) else { break }
                var wait = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
                guard poll(&wait, 1, 20) > 0 else { continue }
                let got = buffer.withUnsafeMutableBytes { Libc.read(master, $0.baseAddress, $0.count) }
                if got < 0, errno == EINTR || errno == EAGAIN { continue }
                guard got > 0 else {
                    usleep(20_000)
                    continue
                }
                let chunk = Data(buffer[0..<got])
                self.lock.withLock { self.heard.append(chunk) }
                // What a terminal answers, which fish waits for.
                if chunk.range(of: Data("\u{1B}[c".utf8)) != nil || chunk.range(of: Data("\u{1B}[0c".utf8)) != nil {
                    self.type("\u{1B}[?62c")
                }
                if chunk.range(of: Data("\u{1B}[6n".utf8)) != nil { self.type("\u{1B}[1;1R") }
            }
            Libc.close(master)
            self?.lock.withLock { self?.closed = true }
        }
    }

    var text: String { lock.withLock { String(decoding: heard, as: UTF8.self) } }

    func type(_ text: String) {
        let bytes = Array(text.utf8)
        lock.withLock {
            guard !closing else { return }
            _ = bytes.withUnsafeBytes { Libc.write(master, $0.baseAddress, $0.count) }
        }
    }

    /// Waits till the shell has said what it had to: at its prompt, it
    /// asked the terminal its questions and has the answers.
    func settle() {
        var before = -1
        for _ in 0..<50 {
            let now = lock.withLock { heard.count }
            if now > 0, now == before { return }
            before = now
            usleep(250_000)
        }
    }

    static let interrupt = "\u{3}"
    static let suspend = "\u{1A}"

    /// The terminal goes, as when its tab is closed.
    func close() {
        lock.withLock { closing = true }
        for _ in 0..<500 where !lock.withLock({ closed }) { usleep(10_000) }
    }

    /// Closes it and leaves no shell behind.
    func end() {
        close()
        guard reaped == nil else { return }
        for _ in 0..<100 {
            if let code = SpawnedProcess.ended(shell) {
                reaped = code
                return
            }
            usleep(20_000)
        }
        Libc.kill(shell, SIGKILL)
        reaped = SpawnedProcess.wait(shell)
    }
}

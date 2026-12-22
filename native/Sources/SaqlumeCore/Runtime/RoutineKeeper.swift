#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The process between the helper and a periodic command (task 357),
/// `saqlume-run --keep <folder>`: it starts the command, reads its output
/// into the log, waits for its end and writes that beside the order. The
/// helper only looks at what it wrote, so a helper that goes takes nothing
/// with it.
///
/// Started by the helper in a group of its own: launchd ending the helper
/// does not reach it. The command is in another: whoever stops, freezes or
/// lowers the run's tree does it from the command down and leaves the keeper.
enum RoutineKeeper {
    /// How long the output is read past the command's end. A process the
    /// command left behind with its output may hold the pipe for ever.
    static let drain: TimeInterval = 2

    /// Runs the order of the folder [path] to its end; the exit code, which
    /// nobody reads: what there is to know is in the folder.
    static func run(_ path: String, drain: TimeInterval = drain) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let folder = RoutineRunFolder(path: path)
        guard let order = folder.order, let lock = folder.hold(), let log = RoutineLog(path: order.log)
        else { return 1 }
        var output: [Int32] = [-1, -1]
        guard pipe(&output) == 0 else { return 1 }
        #if os(Linux)
        // A run for while the owner is away lives in its own scope, its whole
        // tree with it: the scope's CPU weight is its priority (task 397).
        // No scope, and it goes as before.
        let scope = scope(of: order, environment: ProcessInfo.processInfo.environment)
        let inScope = scope.map { LinuxRunScope.enter($0) } ?? false
        #endif
        let pid = SpawnedProcess.spawn(
            order.shell, ["-c", order.command], folder: order.project,
            environment: ProcessInfo.processInfo.environment, output: output[1], errors: output[1])
        close(output[1])
        guard let pid else {
            log.close()
            return 127
        }
        guard folder.write(RoutineRunStarted(pid: pid, identity: ProcessIdentity.current(pid))) else {
            // Nobody could find it again: the run did not start.
            kill(-pid, SIGKILL)
            _ = SpawnedProcess.wait(pid)
            log.close()
            return 1
        }
        sayStarted()

        let reading = output[0]
        let heard = LastWords()
        let read = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            while true {
                let got = buffer.withUnsafeMutableBytes { Libc.read(reading, $0.baseAddress, $0.count) }
                if got < 0, errno == EINTR { continue }
                guard got > 0 else { break }
                let chunk = Data(buffer[0..<got])
                log.write(chunk)
                heard.take(chunk)
            }
            read.signal()
        }
        let code = SpawnedProcess.wait(pid) ?? -1
        let at = Date()
        #if os(Linux)
        // What the command left behind goes on at the usual weight: the
        // helper gives it back only to the processes it saw (task 397).
        if inScope, let scope { LinuxRunScope.giveBack(scope) }
        #endif
        let whole = read.wait(timeout: .now() + drain) == .success
        log.close()
        let end = RoutineRunEnd(code: code, lastLine: heard.line, denied: log.sawDenial, at: at)
        // A full disk may have room again: without its end a run that did its
        // work is lost.
        for _ in 0..<60 {
            if folder.write(end) { break }
            sleep(1)
        }
        close(lock)
        // Read on to nowhere: closed, the pipe would end what the command
        // left behind at its next line.
        if !whole { read.wait() }
        return 0
    }

    #if os(Linux)
    /// The scope of the run of [order] (task 397): a run for while the owner
    /// is away has one, which its helper says by `SAQLUME_RUN_CLASS=idle`;
    /// any other run goes without.
    static func scope(of order: RoutineRunOrder, environment: [String: String]) -> String? {
        guard environment["SAQLUME_RUN_CLASS"] == "idle" else { return nil }
        return LinuxRunScope.unit(projectDigest: RoutineCommandRunner.projectDigest(order.project), id: order.id)
    }
    #endif

    /// The helper waits on this process's stdout to know that the command
    /// runs; then the pipe is let go.
    private static func sayStarted() {
        _ = "\n".withCString { Libc.write(STDOUT_FILENO, $0, 1) }
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        guard null >= 0 else { return }
        dup2(null, STDOUT_FILENO)
        close(null)
    }

    /// The end of the output, as much as holds its last line.
    private final class LastWords: @unchecked Sendable {
        private let lock = NSLock()
        private var last = Data()

        func take(_ chunk: Data) {
            lock.withLock {
                last.append(chunk)
                if last.count > 1 << 13 { last = Data(last.suffix(1 << 12)) }
            }
        }

        var line: String? { lock.withLock { TerminalPath.lastLine(String(decoding: last, as: UTF8.self)) } }
    }
}

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The keeper of a routine's command in the owner's terminal (task 522,
/// `docs/records/2026-12-26-manual-routine-design.md`): what `RoutineKeeper`
/// is to one in the background, started by the owner's shell on the line the
/// window typed. The command is in its group, in the foreground, on the
/// terminal itself: its output is not read and it has no log.
///
/// It starts what the helper made ready and nothing else: a line called back
/// from the shell's history finds its run over and says so.
struct RoutineTerminalKeeper {
    /// How long after Ctrl+C a command that ends badly was stopped by it:
    /// servers and containers take their time.
    static let interruptTakes: TimeInterval = 60
    /// How long a command may go on once its terminal is closed: one that
    /// ignores the hangup would go on unseen for good.
    static let hangupPatience: TimeInterval = 10

    /// The folder of the runs (`RoutineCommandRunner.root`).
    let root: String
    /// The window's language, `ru` or `en`.
    let language: String

    /// The address of run [id] of routine [key] in [project], as the line in
    /// the terminal says it.
    static func address(project: String, key: RoutineKey, id: String) -> String {
        "\(RoutineCommandRunner.projectDigest(project))/\(key.value)/\(id)"
    }

    /// The folder of the run at [address]; nil for what no helper wrote.
    func folder(_ address: String) -> RoutineRunFolder? {
        let parts = address.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0].count == 16,
            parts[0].allSatisfy({ $0.isASCII && $0.isHexDigit }), let key = RoutineKey(parts[1]),
            RoutineFormat.runBase(parts[2]) == key.value, RoutineFormat.runCount(parts[2]) != nil
        else { return nil }
        return RoutineRunFolder(
            path: "\(root)/\(parts[0])/\(key.value)/\(RoutineRunFolder.prefix)\(parts[2])")
    }

    /// Runs the command of the run at [address] to its end; its exit code, 1
    /// when there is no such run to start.
    func run(_ address: String) -> Int32 {
        guard isatty(STDIN_FILENO) == 1 else {
            Self.say("saqlume-run: --terminal needs a terminal", to: STDERR_FILENO)
            return 2
        }
        guard let folder = folder(address), let lock = folder.hold(), folder.isHere(lock),
            let order = folder.order, order.terminal != nil, folder.started == nil, folder.end == nil
        else {
            Self.say(over, to: STDERR_FILENO)
            return 1
        }
        // The helper reads who runs before the command says a word: its first
        // may be to ask for a place on the load desk.
        let own = ProcessIdentity.current(getpid())
        guard let own, folder.write(RoutineRunStarted(pid: own.pid, identity: own)) else {
            Self.say(over, to: STDERR_FILENO)
            return 1
        }
        let signals = TerminalSignals()
        Self.say("@\(order.folderOwner) · \(order.command)", to: STDOUT_FILENO)
        var environment = ProcessInfo.processInfo.environment
        for (name, value) in order.environment ?? [:] { environment[name] = value }
        guard let pid = SpawnedProcess.spawnBeside(
            order.shell, ["-c", order.command], folder: order.project, environment: environment)
        else {
            finish(folder, RoutineRunEnd(code: 127, lastLine: nil, denied: false, at: Date()))
            close(lock)
            return 127
        }
        if let command = ProcessIdentity.current(pid) {
            folder.write(RoutineRunStarted(pid: own.pid, identity: own, command: command))
        }
        let hangup = Hangup(own: own)
        signals.hungUp = { hangup.begin() }
        let code = SpawnedProcess.wait(pid) ?? -1
        let at = Date()
        hangup.commandEnded()
        if code != 0 { signals.settle() }
        let noted = signals.noted
        let interrupted = !noted.hungUp && code != 0
            && (code == 128 + SIGINT || noted.interrupted.map { at.timeIntervalSince($0) <= Self.interruptTakes } == true)
        finish(
            folder,
            RoutineRunEnd(
                code: code, lastLine: nil, denied: false, at: at, interrupted: interrupted ? true : nil,
                hungUp: noted.hungUp ? true : nil))
        // The run is over: what is still to be killed holds nobody up.
        close(lock)
        hangup.finish()
        return code
    }

    /// Writes how the run ended; a full disk may have room again.
    private func finish(_ folder: RoutineRunFolder, _ end: RoutineRunEnd) {
        for _ in 0..<60 {
            if folder.write(end) { return }
            sleep(1)
        }
    }

    private var over: String {
        language == "ru"
            ? "saqlume: этот запуск уже закончился или не начался, нажми ▶ в saqlume"
            : "saqlume: this run is over or did not start, press ▶ in saqlume"
    }

    /// [line] with what a terminal would obey taken out: a command may hold
    /// any character.
    private static func say(_ line: String, to descriptor: Int32) {
        let plain = String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        let bytes = Array((plain + "\n").utf8)
        _ = bytes.withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
    }

    /// What the terminal's end does to a command that does not hear it: its
    /// whole group but the keeper is stopped (`RunTreeStop`).
    private final class Hangup: @unchecked Sendable {
        private let own: ProcessIdentity
        private let ended = DispatchSemaphore(value: 0)
        private let killed = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var stopping = false

        init(own: ProcessIdentity) { self.own = own }

        func begin() {
            Thread.detachNewThread { [self] in
                guard ended.wait(timeout: .now() + RoutineTerminalKeeper.hangupPatience) == .timedOut else { return }
                lock.withLock { stopping = true }
                let live = RunTreeStop.live
                let killed = self.killed
                let stop = RunTreeStop(table: live.table, named: live.named, signal: live.signal) { delay, work in
                    live.later(delay) {
                        work()
                        killed.signal()
                    }
                }
                if stop.stop(own, sparing: [own]).isEmpty { killed.signal() }
            }
        }

        func commandEnded() { ended.signal() }

        /// Stays till what outlived the command is killed too.
        func finish() {
            if lock.withLock({ stopping }) { killed.wait() }
        }
    }
}

/// The keeper's ear on its terminal: Ctrl+C and the hangup are noted and not
/// died of, Ctrl+\ is the command's alone. Ctrl+Z stops the keeper with the
/// command.
///
/// The signals are blocked and waited for on a thread: the command gets an
/// empty mask and every signal at its default (`SpawnedProcess`).
private final class TerminalSignals: @unchecked Sendable {
    struct Noted {
        var interrupted: Date?
        var hungUp = false
    }

    private let lock = NSLock()
    private var heard = Noted()
    private var onHangup: (@Sendable () -> Void)?

    init() {
        signal(SIGQUIT, SIG_IGN)
        // Whoever started the shell may have ignored them.
        signal(SIGINT, SIG_DFL)
        signal(SIGHUP, SIG_DFL)
        // A line to a terminal gone is no reason to die.
        signal(SIGPIPE, SIG_IGN)
        var watched = sigset_t()
        sigemptyset(&watched)
        sigaddset(&watched, SIGINT)
        sigaddset(&watched, SIGHUP)
        pthread_sigmask(SIG_BLOCK, &watched, nil)
        Thread.detachNewThread { [weak self] in
            var waited = sigset_t()
            sigemptyset(&waited)
            sigaddset(&waited, SIGINT)
            sigaddset(&waited, SIGHUP)
            while true {
                var number: Int32 = 0
                guard sigwait(&waited, &number) == 0, let self else { continue }
                self.take(number)
            }
        }
    }

    /// Called once, at the hangup; at once when it was before.
    var hungUp: (@Sendable () -> Void)? {
        get { lock.withLock { onHangup } }
        set {
            let already = lock.withLock {
                onHangup = newValue
                return heard.hungUp
            }
            if already { newValue?() }
        }
    }

    var noted: Noted { lock.withLock { heard } }

    /// Waits a moment for the signal the command died of, sent to both at
    /// once: one heard long ago is not it.
    func settle() {
        for _ in 0..<20 {
            let here = lock.withLock {
                heard.hungUp || heard.interrupted.map { Date().timeIntervalSince($0) < 1 } == true
            }
            if here { return }
            usleep(10_000)
        }
    }

    private func take(_ number: Int32) {
        let call: (@Sendable () -> Void)? = lock.withLock {
            if number == SIGINT {
                heard.interrupted = Date()
                return nil
            }
            guard !heard.hungUp else { return nil }
            heard.hungUp = true
            return onHangup
        }
        call?()
    }
}

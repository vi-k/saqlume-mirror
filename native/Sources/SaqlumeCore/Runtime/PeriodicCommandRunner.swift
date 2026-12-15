import CryptoKit
import Darwin
import Foundation

/// Runs a periodic task's command (task 84, «Запуск командой» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): `$SHELL -c` with
/// the terminal's `PATH`, in the project's folder, its own process group,
/// stdin from `/dev/null`, its output into the run's log; the end read by
/// its exit and its result file. The limit is the desk's: it stops the
/// command's tree by `stop`.
final class PeriodicCommandRunner: Sendable {
    /// Where the logs of every project's periodic tasks lie:
    /// `<root>/<hash of the project>/<number>/<run id>.log`.
    let root: String
    private let path: TerminalPath
    private let shell: String
    private let stopper: RunTreeStop
    /// The logs a task keeps; the oldest go after each run.
    static let keptLogs = 30
    /// The logs of the commands going, by path.
    private let writers = OpenLogs()

    init(
        root: String, path: TerminalPath, shell: String = TerminalPath.ownersShell(),
        stopper: RunTreeStop = .live
    ) {
        self.root = root
        self.path = path
        self.shell = shell
        self.stopper = stopper
    }

    /// The folder of task [number]'s logs in [project].
    func folder(project: String, number: Int) -> String {
        let digest = SHA256.hash(data: Data(project.utf8)).map { String(format: "%02x", $0) }.joined()
        return root + "/" + digest.prefix(16) + "/\(number)"
    }

    /// The log of run [id], whether it is still there or not.
    func log(project: String, number: Int, id: String) -> String {
        folder(project: project, number: number) + "/\(id).log"
    }

    /// Starts [order]; [ended] is called once, on a thread of the runner's,
    /// when the command has ended and its output is read. Nil when it could
    /// not start: the desk fails the run.
    func start(
        _ order: PeriodicCommandOrder, ended: @escaping @Sendable (PeriodicCommandResult) -> Void
    ) -> PeriodicCommandStart? {
        let fileManager = FileManager.default
        let logs = folder(project: order.project, number: order.number)
        let work = logs + "/.work-\(order.id)"
        try? fileManager.removeItem(atPath: work)
        guard (try? fileManager.createDirectory(
            atPath: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        let state = work + "/" + PeriodicFormat.stateFile
        let result = work + "/result"
        if let data = order.state { fileManager.createFile(atPath: state, contents: data) }

        var environment = ProcessInfo.processInfo.environment
        if let terminal = path.path() { environment["PATH"] = terminal }
        environment["SAQLUME_PERIODIC_TASK"] = String(order.number)
        environment["SAQLUME_PERIODIC_RUN"] = order.id
        environment["SAQLUME_PERIODIC_STATE"] = state
        environment["SAQLUME_PERIODIC_RESULT"] = result
        if let folder = order.folder { environment["SAQLUME_PERIODIC_FOLDER"] = folder }
        // A run for while the owner is away asks the load desk for the idle
        // class, and so do the scripts it starts that ask for none; any
        // other run asks for what it says (task 152).
        if order.idle { environment["SAQLUME_RUN_CLASS"] = "idle" } else { environment["SAQLUME_RUN_CLASS"] = nil }
        if let bin = order.runBinary { environment["SAQLUME_RUN_BIN"] = bin }

        let logPath = logs + "/\(order.id).log"
        guard let writer = PeriodicLog(path: logPath) else { return nil }
        var output: [Int32] = [-1, -1]
        guard pipe(&output) == 0 else { return nil }
        _ = fcntl(output[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(output[1], F_SETFD, FD_CLOEXEC)
        let pid = SpawnedProcess.spawn(
            shell, ["-c", order.command], folder: order.project, environment: environment,
            output: output[1], errors: output[1])
        close(output[1])
        guard let pid else {
            close(output[0])
            writer.close()
            try? fileManager.removeItem(atPath: work)
            return nil
        }
        let identity = ProcessIdentity.current(pid)
        let reading = output[0]
        let path = self.path
        let writers = self.writers
        writers.open(logPath, writer)
        Thread.detachNewThread {
            let tail = Self.read(reading, into: writer)
            close(reading)
            let code = SpawnedProcess.wait(pid) ?? -1
            writers.close(logPath)
            writer.close()
            if code == 127 { path.forget() }
            ended(Self.result(
                code: code, lastLine: tail, resultFile: result, stateFile: state,
                denied: writer.sawDenial, log: order.id))
            try? FileManager.default.removeItem(atPath: work)
            Self.prune(logs)
        }
        return PeriodicCommandStart(pid: pid, identity: identity, log: logPath)
    }

    /// Stops the command [identity] and everything below it: TERM to the
    /// tree, KILL after [grace] (`RunTreeStop`).
    @discardableResult
    func stop(_ identity: ProcessIdentity, grace: TimeInterval = RunTreeStop.grace) -> Set<ProcessIdentity> {
        stopper.stop(identity, grace: grace)
    }

    /// A line of the helper's own in [log], a command's going; nothing once
    /// it ended. The report is read of the command's output, not of this.
    func note(_ line: String, log: String) { writers.note(line, log: log) }

    private final class OpenLogs: @unchecked Sendable {
        private let lock = NSLock()
        private var logs: [String: PeriodicLog] = [:]

        func open(_ path: String, _ log: PeriodicLog) { lock.withLock { logs[path] = log } }
        func close(_ path: String) { lock.withLock { logs[path] = nil } }
        func note(_ line: String, log path: String) { lock.withLock { logs[path] }?.note(line) }
    }

    /// Whether [identity] is a process that still runs: its pid lives and
    /// started when it did.
    static func running(_ identity: ProcessIdentity) -> Bool {
        ProcessIdentity.current(identity.pid) == identity
    }

    /// The end of a command as the run's end says it.
    static func result(
        code: Int32, lastLine: String?, resultFile: String, stateFile: String, denied: Bool, log: String,
        now: Date = Date()
    ) -> PeriodicCommandResult {
        let fallback = PeriodicFormat.line(lastLine ?? "", limit: PeriodicFormat.reportLimit)
        let state = FileManager.default.contents(atPath: stateFile).flatMap {
            PeriodicFormat.isState($0) ? $0 : nil
        }
        guard code == 0 else {
            let why = code > 128 ? PeriodicWhy.signal(code - 128) : PeriodicWhy.exit(code)
            return PeriodicCommandResult(
                outcome: .failed, report: fallback, why: why, state: state, denied: denied, log: log)
        }
        guard let data = FileManager.default.contents(atPath: resultFile) else {
            return PeriodicCommandResult(outcome: .nothing, report: fallback, state: state, log: log)
        }
        // A shift outside a minute to thirty days is a slip as much as a
        // key misspelt.
        guard let said = PeriodicResult.parse(String(decoding: data, as: UTF8.self)),
            said.next.map({ PeriodicRule.shiftAllowed($0, now: now) }) ?? true
        else {
            return PeriodicCommandResult(
                outcome: .failed, report: fallback, why: PeriodicWhy.badResult.rawValue, state: state,
                log: log)
        }
        return PeriodicCommandResult(
            outcome: said.outcome, report: said.report ?? fallback, next: said.next,
            reason: said.reason, state: state, log: log)
    }

    /// Reads [descriptor] to its end into [writer]; the last line with
    /// anything on it.
    private static func read(_ descriptor: Int32, into writer: PeriodicLog) -> String? {
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var last = Data()
        while true {
            let got = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { break }
            let chunk = Data(buffer[0..<got])
            writer.write(chunk)
            last.append(chunk)
            if last.count > 1 << 13 { last = last.suffix(1 << 12) }
        }
        return TerminalPath.lastLine(String(decoding: last, as: UTF8.self))
    }

    /// Keeps the [keptLogs] newest logs of a task's folder.
    static func prune(_ folder: String) {
        let fileManager = FileManager.default
        let logs = ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.hasSuffix(".log") }
            .map { name -> (String, Date) in
                let path = folder + "/" + name
                let date = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                return (path, date ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }
        for (path, _) in logs.dropFirst(keptLogs) { try? fileManager.removeItem(atPath: path) }
    }
}

/// What a command is to run as.
struct PeriodicCommandOrder: Equatable, Sendable {
    /// The project's folder: the command's working folder.
    let project: String
    let number: Int
    /// The run's id: its log's name.
    let id: String
    let command: String
    /// The task's memory, which the command gets a copy of.
    var state: Data? = nil
    /// The task's folder in the tracker, `SAQLUME_PERIODIC_FOLDER`: where
    /// its script is.
    var folder: String? = nil
    /// A run for while the owner is away: `SAQLUME_RUN_CLASS=idle`.
    var idle = false
    /// The wrapper the helper published, `SAQLUME_RUN_BIN`.
    var runBinary: String? = nil
}

/// A command that started.
struct PeriodicCommandStart: Equatable, Sendable {
    let pid: pid_t
    /// The leader of its group as the header's `run_process` keeps it.
    let identity: ProcessIdentity?
    let log: String
}

/// How a command ended.
struct PeriodicCommandResult: Equatable, Sendable {
    var outcome: PeriodicOutcome
    var report: String
    var why: String? = nil
    var next: Date? = nil
    var reason: String? = nil
    /// Its memory written back: JSON within the limit, else nil.
    var state: Data? = nil
    /// Its output says macOS refused it something (`Operation not
    /// permitted`): a command from the helper has no local network and no
    /// protected folders.
    var denied = false
    var log: String
}

/// A run's log with a ceiling, as `RunLog` of the window keeps one
/// (`lib/agents/desk/run_log.dart`): the first [head] bytes as they come,
/// then only the newest [tail] bytes, written at [close] after a line that
/// says what fell out between.
final class PeriodicLog: @unchecked Sendable {
    static let defaultHead = 8 << 20
    static let defaultTail = 1 << 20
    private static let denial = Data("Operation not permitted".utf8)

    /// The command's output and the helper's notes are written by two.
    private let lock = NSLock()
    private let handle: FileHandle
    private let head: Int
    private let tail: Int
    private var written = 0
    private var kept = Data()
    private var dropped = 0
    private var seam = Data()
    private var denied = false
    private var closed = false
    private var midLine = false

    var sawDenial: Bool { lock.withLock { denied } }

    init?(path: String, head: Int = PeriodicLog.defaultHead, tail: Int = PeriodicLog.defaultTail) {
        guard FileManager.default.createFile(atPath: path, contents: nil),
            let handle = FileHandle(forWritingAtPath: path)
        else { return nil }
        self.handle = handle
        self.head = head
        self.tail = tail
    }

    func write(_ data: Data) {
        lock.withLock {
            if !denied {
                let look = seam + data
                if look.range(of: Self.denial) != nil { denied = true }
                seam = look.suffix(Self.denial.count - 1)
            }
            append(data)
        }
    }

    /// A line of the helper's, on a line of its own.
    func note(_ line: String) {
        lock.withLock {
            guard !closed else { return }
            append(Data(((midLine ? "\n" : "") + "saqlume: " + line + "\n").utf8))
        }
    }

    private func append(_ data: Data) {
        if let last = data.last { midLine = last != UInt8(ascii: "\n") }
        var rest = data
        if written < head {
            let part = rest.prefix(head - written)
            try? handle.write(contentsOf: part)
            written += part.count
            rest = rest.dropFirst(part.count)
        }
        guard !rest.isEmpty else { return }
        kept.append(rest)
        if kept.count > tail {
            dropped += kept.count - tail
            kept = kept.suffix(tail)
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            if dropped > 0 {
                try? handle.write(contentsOf: Data("\n… \(dropped) bytes left out …\n".utf8))
            }
            if !kept.isEmpty { try? handle.write(contentsOf: kept) }
            kept = Data()
            try? handle.close()
        }
    }
}

extension ProcessIdentity {
    /// The process [pid] is now, by its start time; nil when none runs.
    static func current(_ pid: pid_t) -> ProcessIdentity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let start = info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec
        return ProcessIdentity(pid: pid, startTime: start, uid: info.pbi_uid)
    }
}

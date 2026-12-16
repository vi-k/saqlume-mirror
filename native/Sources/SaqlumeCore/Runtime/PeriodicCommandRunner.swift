#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

/// Runs a periodic task's command (task 84, «Запуск командой» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): `$SHELL -c` with
/// the terminal's `PATH`, in the project's folder, its own process group,
/// stdin from `/dev/null`, its output into the run's log; the end read by
/// its exit and its result file. The limit is the desk's: it stops the
/// command's tree by `stop`.
///
/// Between the two stands the command's keeper (`PeriodicKeeper`, task 357):
/// the run is in its folder, and a runner of the next helper takes it up
/// there (`adopt`) as this one watches its own.
final class PeriodicCommandRunner: Sendable {
    /// Where the logs of every project's periodic tasks lie:
    /// `<root>/<hash of the project>/<number>/<run id>.log`.
    let root: String
    private let path: TerminalPath
    private let shell: String
    private let stopper: RunTreeStop
    /// The logs a task keeps; the oldest go after each run.
    static let keptLogs = 30
    /// Where `saqlume-run` is, whose hidden `--keep` the keeper is.
    private let keeper: @Sendable () -> String?
    /// The Mac's boot: a run of another is lost whole.
    private let boot: @Sendable () -> String?
    /// How long a keeper may take to start its command.
    static let startPatience: TimeInterval = 10

    init(
        root: String, path: TerminalPath, shell: String = TerminalPath.ownersShell(),
        stopper: RunTreeStop = .live, keeper: @escaping @Sendable () -> String? = { nil },
        boot: @escaping @Sendable () -> String? = { PeriodicRunOrder.currentBoot() }
    ) {
        self.root = root
        self.path = path
        self.shell = shell
        self.stopper = stopper
        self.keeper = keeper
        self.boot = boot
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

    private func work(project: String, number: Int, id: String) -> PeriodicRunFolder {
        PeriodicRunFolder(path: folder(project: project, number: number) + "/" + PeriodicRunFolder.prefix + id)
    }

    /// Starts [order]; [ended] is called once, on a thread of the runner's,
    /// when the command has ended and its output is read. Nil when it could
    /// not start: the desk fails the run. The run's folder stays till
    /// `forget`: its end is there until the tracker has it.
    func start(
        _ order: PeriodicCommandOrder, ended: @escaping @Sendable (PeriodicCommandResult) -> Void
    ) -> PeriodicCommandStart? {
        let fileManager = FileManager.default
        let logs = folder(project: order.project, number: order.number)
        let work = work(project: order.project, number: order.number, id: order.id)
        work.remove()
        guard let keeper = keeper(), (try? fileManager.createDirectory(
            atPath: work.path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        if let data = order.state { fileManager.createFile(atPath: work.state, contents: data) }
        let logPath = logs + "/\(order.id).log"
        let kept = PeriodicRunOrder(
            project: order.project, number: order.number, title: order.title, id: order.id, shell: shell,
            command: order.command, log: logPath, boot: boot())

        var environment = ProcessInfo.processInfo.environment
        if let terminal = path.path() { environment["PATH"] = terminal }
        environment["SAQLUME_PERIODIC_TASK"] = String(order.number)
        environment["SAQLUME_PERIODIC_RUN"] = order.id
        environment["SAQLUME_PERIODIC_STATE"] = work.state
        environment["SAQLUME_PERIODIC_RESULT"] = work.result
        if let folder = order.folder { environment["SAQLUME_PERIODIC_FOLDER"] = folder }
        // A run for while the owner is away asks the load desk for the idle
        // class, and so do the scripts it starts that ask for none; any
        // other run asks for what it says (task 152).
        if order.idle { environment["SAQLUME_RUN_CLASS"] = "idle" } else { environment["SAQLUME_RUN_CLASS"] = nil }
        if let bin = order.runBinary { environment["SAQLUME_RUN_BIN"] = bin }

        guard work.write(kept), let pid = startKeeper(keeper, of: work, environment: environment) else {
            work.remove()
            return nil
        }
        guard let started = work.started else {
            // Its shell did not start, or it took too long to say so.
            kill(pid, SIGKILL)
            _ = SpawnedProcess.wait(pid)
            if let late = work.started?.identity { stop(late) }
            work.remove()
            return nil
        }
        watch(work, kept, started, keeper: pid, ended: ended)
        return PeriodicCommandStart(pid: started.pid, identity: started.identity, log: logPath)
    }

    /// Starts the keeper of [work] and waits till it said its command runs,
    /// ended, or took longer than [startPatience]; its pid.
    private func startKeeper(_ keeper: String, of work: PeriodicRunFolder, environment: [String: String]) -> pid_t? {
        var said: [Int32] = [-1, -1]
        guard pipe(&said) == 0 else { return nil }
        defer { close(said[0]) }
        _ = fcntl(said[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(said[1], F_SETFD, FD_CLOEXEC)
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        let pid = null < 0 ? nil : SpawnedProcess.spawn(
            keeper, [SaqlumeRunMain.keep, work.path], folder: "/", environment: environment, output: said[1], errors: null)
        close(said[1])
        if null >= 0 { close(null) }
        guard let pid else { return nil }
        let until = Date().addingTimeInterval(Self.startPatience)
        var wait = pollfd(fd: said[0], events: Int16(POLLIN), revents: 0)
        while poll(&wait, 1, Int32(max(0, until.timeIntervalSinceNow) * 1000)) < 0, errno == EINTR {}
        return pid
    }

    /// Calls [ended] once the run of [work] no longer goes, whichever helper
    /// started it. [keeper] is reaped after: it may read on what the command
    /// left behind, and the end does not wait for that.
    private func watch(
        _ work: PeriodicRunFolder, _ order: PeriodicRunOrder, _ started: PeriodicRunStarted, keeper: pid_t?,
        ended: @escaping @Sendable (PeriodicCommandResult) -> Void
    ) {
        Thread.detachNewThread {
            work.waitForEnd()
            ended(self.ending(of: work, order, started, lostAt: Date()))
            if let keeper { _ = SpawnedProcess.wait(keeper) }
        }
    }

    /// How the run of [work], which no longer goes, ended: as its keeper
    /// wrote, or lost — with the Mac's boot, or with a keeper killed, and
    /// then what is left of its command is stopped.
    private func ending(
        of work: PeriodicRunFolder, _ order: PeriodicRunOrder, _ started: PeriodicRunStarted?, lostAt: Date
    ) -> PeriodicCommandResult {
        guard let end = work.end else {
            let sameBoot = order.boot == nil || order.boot == boot()
            if sameBoot, let identity = started?.identity { stop(identity) }
            return PeriodicCommandResult(
                outcome: .failed, report: "", why: (sameBoot ? PeriodicWhy.commandGone : .macRestarted).rawValue,
                log: order.id, at: lostAt)
        }
        if end.code == 127 { path.forget() }
        var result = Self.result(
            code: end.code, lastLine: end.lastLine, resultFile: work.result, stateFile: work.state,
            denied: end.denied, log: order.id, now: end.at)
        result.at = end.at
        return result
    }

    // MARK: - Runs of the helper before

    /// The runs whose folders are there, of every project.
    func kept() -> [PeriodicRunOrder] {
        let fileManager = FileManager.default
        func inside(_ folder: String) -> [String] {
            ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).sorted().map { folder + "/" + $0 }
        }
        return inside(root).flatMap(inside).flatMap(inside)
            .filter { ($0 as NSString).lastPathComponent.hasPrefix(PeriodicRunFolder.prefix) }
            .compactMap { PeriodicRunFolder(path: $0).order }
    }

    /// Takes up the run of [order], which a helper before this one started:
    /// watched as this one's own, or ended already.
    func adopt(
        _ order: PeriodicRunOrder, ended: @escaping @Sendable (PeriodicCommandResult) -> Void
    ) -> PeriodicAdoption {
        let work = work(project: order.project, number: order.number, id: order.id)
        // Held and not started: its keeper is at it this instant.
        var started = work.started
        for _ in 0..<100 where started == nil && work.isHeld {
            usleep(10_000)
            started = work.started
        }
        guard work.isHeld, let started else {
            return .ended(
                ending(of: work, order, work.started, lostAt: work.remembered ?? Date()), work.memory)
        }
        watch(work, order, started, keeper: nil, ended: ended)
        return .going(
            PeriodicCommandStart(pid: started.pid, identity: started.identity, log: order.log), work.memory)
    }

    /// The process of the run of [order] if it still goes, for a run no task
    /// has.
    func going(_ order: PeriodicRunOrder) -> PeriodicRunStarted? {
        let work = work(project: order.project, number: order.number, id: order.id)
        return work.isHeld ? work.started : nil
    }

    /// Whether a command of task [number] goes, the header's run or not.
    func isBusy(project: String, number: Int) -> Bool {
        let logs = folder(project: project, number: number)
        return ((try? FileManager.default.contentsOfDirectory(atPath: logs)) ?? [])
            .contains { $0.hasPrefix(PeriodicRunFolder.prefix) && PeriodicRunFolder(path: logs + "/" + $0).isHeld }
    }

    /// Keeps [memory] of run [id] for the helper after this one.
    func remember(_ memory: PeriodicRunMemory, project: String, number: Int, id: String) {
        work(project: project, number: number, id: id).write(memory)
    }

    /// The end of run [id] is written, or nobody's: its folder goes, and the
    /// oldest logs of its task.
    func forget(project: String, number: Int, id: String) {
        work(project: project, number: number, id: id).remove()
        Self.prune(folder(project: project, number: number))
    }

    // MARK: - A run going

    /// Stops the command [identity] and everything below it: TERM to the
    /// tree, KILL after [grace] (`RunTreeStop`).
    @discardableResult
    func stop(_ identity: ProcessIdentity, grace: TimeInterval = RunTreeStop.grace) -> Set<ProcessIdentity> {
        stopper.stop(identity, grace: grace)
    }

    /// A line of the helper's own in [log], a command's going: beside what
    /// the keeper writes there. The report is read of the command's output,
    /// not of this.
    func note(_ line: String, log: String) { PeriodicLog.note(line, path: log) }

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
        // A shift outside a minute to ninety days is a slip as much as a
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
    var title = ""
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
    /// When it ended; nil for now.
    var at: Date? = nil
}

/// A run of the helper before as the next one finds it.
enum PeriodicAdoption: Equatable, Sendable {
    /// It goes on, and what the desk remembered of it.
    case going(PeriodicCommandStart, PeriodicRunMemory?)
    case ended(PeriodicCommandResult, PeriodicRunMemory?)
}

/// A run's log with a ceiling, as `RunLog` of the window keeps one
/// (`lib/agents/desk/run_log.dart`): the first [head] bytes as they come,
/// then only the newest [tail] bytes, written at [close] after a line that
/// says what fell out between. Every write is at the file's end: the helper
/// writes its own lines there while the command's keeper writes the output
/// (`note`).
final class PeriodicLog: @unchecked Sendable {
    static let defaultHead = 8 << 20
    static let defaultTail = 1 << 20
    private static let denial = Data("Operation not permitted".utf8)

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

    var sawDenial: Bool { lock.withLock { denied } }

    init?(path: String, head: Int = PeriodicLog.defaultHead, tail: Int = PeriodicLog.defaultTail) {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return nil }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        self.head = head
        self.tail = tail
    }

    func write(_ data: Data) {
        lock.withLock {
            guard !closed else { return }
            if !denied {
                let look = seam + data
                if look.range(of: Self.denial) != nil { denied = true }
                seam = look.suffix(Self.denial.count - 1)
            }
            append(data)
        }
    }

    /// A line of the helper's in the log [path], on a line of its own;
    /// nothing with no log there.
    static func note(_ line: String, path: String) {
        let descriptor = open(path, O_RDWR | O_APPEND | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { Libc.close(descriptor) }
        var last = UInt8(ascii: "\n")
        let size = lseek(descriptor, 0, SEEK_END)
        if size > 0 { _ = pread(descriptor, &last, 1, size - 1) }
        let text = Array(((last == UInt8(ascii: "\n") ? "" : "\n") + "saqlume: " + line + "\n").utf8)
        _ = text.withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
    }

    private func append(_ data: Data) {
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
        #if os(macOS)
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let start = info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec
        return ProcessIdentity(pid: pid, startTime: start, uid: info.pbi_uid)
        #else
        (try? SystemServices.libprocSystem().processMetadata(pid: pid))??.identity
        #endif
    }
}

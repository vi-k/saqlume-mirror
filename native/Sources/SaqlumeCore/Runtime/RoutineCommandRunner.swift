#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Runs a periodic task's command (task 84, «Запуск командой» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): `$SHELL -c` with
/// the terminal's `PATH`, in the project's folder, its own process group,
/// stdin from `/dev/null`, its output into the run's log; the end read by
/// its exit and its result file. The limit is the desk's: it stops the
/// command's tree by `stop`.
///
/// Between the two stands the command's keeper (`RoutineKeeper`, task 357):
/// the run is in its folder, and a runner of the next helper takes it up
/// there (`adopt`) as this one watches its own.
final class RoutineCommandRunner: Sendable {
    /// Where the logs of every project's routines lie:
    /// `<root>/<hash of the project>/<owner>/<run id>.log`, the owner a
    /// routine's key or a reviewed task's number (task 426).
    let root: String
    /// Where they lay before task 393, `periodic-runs` beside a root named
    /// `routine-runs`: a log or a run's folder there is found by its id as
    /// one under [root] is, until `moveFormerLogs` has moved it.
    let formerRoot: String?
    /// The root's name, and its name before task 393.
    static let rootName = "routine-runs"
    static let formerRootName = "periodic-runs"
    private let path: TerminalPath
    private let shell: String
    private let stopper: RunTreeStop
    /// The prefixes of the variables a command is told its run by: its
    /// family, and its family before task 393.
    static let variableFamilies = ["SAQLUME_ROUTINE_", "SAQLUME_PERIODIC_"]
    /// The families this runner's commands are told their run by: a
    /// review's (task 390) has its own, and no script takes it for a
    /// periodic task's.
    private let families: [String]
    /// The logs a task keeps; the oldest go after each run.
    static let keptLogs = 30
    private let tuned: SettingsInForce
    /// Where `saqlume-run` is, whose hidden `--keep` the keeper is.
    private let keeper: @Sendable () -> String?
    /// The Mac's boot: a run of another is lost whole.
    private let boot: @Sendable () -> String?
    /// How long a keeper may take to start its command.
    static let startPatience: TimeInterval = 10

    init(
        root: String, path: TerminalPath, shell: String = TerminalPath.ownersShell(),
        stopper: RunTreeStop = .live, keeper: @escaping @Sendable () -> String? = { nil },
        boot: @escaping @Sendable () -> String? = { RoutineRunOrder.currentBoot() },
        families: [String] = RoutineCommandRunner.variableFamilies, tuned: @escaping SettingsInForce = { .untouched }
    ) {
        self.tuned = tuned
        self.families = families
        self.root = root
        formerRoot = (root as NSString).lastPathComponent == Self.rootName
            ? (root as NSString).deletingLastPathComponent + "/" + Self.formerRootName : nil
        self.path = path
        self.shell = shell
        self.stopper = stopper
        self.keeper = keeper
        self.boot = boot
    }

    /// The folder of the logs of [owner]'s runs in [project]: a routine's
    /// key, or a reviewed task's number (task 426).
    func folder(project: String, owner: String) -> String {
        Self.folder(in: root, project: project, owner: owner)
    }

    static func folder(in root: String, project: String, owner: String) -> String {
        root + "/" + projectDigest(project) + "/\(owner)"
    }

    /// The 16 hex digits that tell [project] apart in the logs' folder, and
    /// in a Linux run's scope (task 397).
    static func projectDigest(_ project: String) -> String {
        String(SHA256.hash(data: Data(project.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    /// The task's folder under [formerRoot]; nil with none.
    private func formerFolder(project: String, owner: String) -> String? {
        formerRoot.map { Self.folder(in: $0, project: project, owner: owner) }
    }

    /// [name] in the task's folder: under [formerRoot] when it is there and
    /// not under [root], else under [root].
    private func found(_ name: String, project: String, owner: String) -> String {
        let path = folder(project: project, owner: owner) + "/" + name
        guard let former = formerFolder(project: project, owner: owner).map({ $0 + "/" + name }) else {
            return path
        }
        var info = stat()
        return lstat(path, &info) != 0 && lstat(former, &info) == 0 ? former : path
    }

    /// The log of run [id], whether it is still there or not.
    func log(project: String, owner: String, id: String) -> String {
        found("\(id).log", project: project, owner: owner)
    }

    private func work(project: String, owner: String, id: String) -> RoutineRunFolder {
        RoutineRunFolder(path: found(RoutineRunFolder.prefix + id, project: project, owner: owner))
    }

    /// Starts [order]; [ended] is called once, on a thread of the runner's,
    /// when the command has ended and its output is read. Nil when it could
    /// not start: the desk fails the run. The run's folder stays till
    /// `forget`: its end is there until the tracker has it.
    func start(
        _ order: RoutineCommandOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
    ) -> RoutineCommandStart? {
        let fileManager = FileManager.default
        let logs = folder(project: order.project, owner: order.folderOwner)
        let work = work(project: order.project, owner: order.folderOwner, id: order.id)
        work.remove()
        guard let keeper = keeper(), (try? fileManager.createDirectory(
            atPath: work.path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        if let data = order.state { fileManager.createFile(atPath: work.state, contents: data) }
        if let data = order.events { fileManager.createFile(atPath: work.events, contents: data) }
        let logPath = logs + "/\(order.id).log"
        let kept = RoutineRunOrder(
            project: order.project, owner: order.owner, title: order.title, id: order.id, shell: shell,
            command: order.command, log: logPath, boot: boot())

        var environment = ProcessInfo.processInfo.environment
        if let terminal = path.path() { environment["PATH"] = terminal }
        for (name, value) in told(order, work) { environment[name] = value }
        // A run for while the owner is away asks the load desk for the idle
        // class, and so do the scripts it starts that ask for none; any
        // other run asks for what it says (task 152).
        if order.idle { environment["SAQLUME_RUN_CLASS"] = "idle" } else { environment["SAQLUME_RUN_CLASS"] = nil }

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
        return RoutineCommandStart(pid: started.pid, identity: started.identity, log: logPath)
    }

    /// The variables the command of [order], its run's folder [work], is told
    /// its run by.
    private func told(_ order: RoutineCommandOrder, _ work: RoutineRunFolder) -> [String: String] {
        var environment: [String: String] = [:]
        // Each under its name and its name before task 393, the same: a
        // script of before reads the old.
        // A routine's command is told its key (task 426), a review's its
        // task: a routine's number is gone.
        var said = ["RUN": order.id, "STATE": work.state, "RESULT": work.result]
        switch order.owner {
        case let .routine(key): said["KEY"] = key.value
        case let .task(number): said["TASK"] = String(number)
        }
        if let folder = order.folder { said["FOLDER"] = folder }
        if order.events != nil { said["EVENTS"] = work.events }
        if let event = order.event { said["EVENT"] = event }
        for (name, value) in said {
            for family in families { environment[family + name] = value }
        }
        for (name, value) in order.environment { environment[name] = value }
        if let bin = order.runBinary { environment["SAQLUME_RUN_BIN"] = bin }
        return environment
    }

    // MARK: - A run in the owner's terminal (task 522)

    /// Makes [order] ready to be started in a terminal by the line the window
    /// types there: its folder and nothing more. [now] is when. Nil when it
    /// could not.
    func prepare(_ order: RoutineCommandOrder, now: Date) -> RoutineTerminalReady? {
        let work = work(project: order.project, owner: order.folderOwner, id: order.id)
        work.remove()
        guard let keeper = keeper(), (try? FileManager.default.createDirectory(
            atPath: work.path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
        else { return nil }
        if let data = order.state { FileManager.default.createFile(atPath: work.state, contents: data) }
        if let data = order.events { FileManager.default.createFile(atPath: work.events, contents: data) }
        let kept = RoutineRunOrder(
            project: order.project, owner: order.owner, title: order.title, id: order.id, shell: shell,
            command: order.command, log: folder(project: order.project, owner: order.folderOwner) + "/\(order.id).log",
            boot: boot(), environment: told(order, work), terminal: now)
        guard work.write(kept) else {
            work.remove()
            return nil
        }
        return RoutineTerminalReady(
            order: kept, keeper: keeper,
            address: "\(Self.projectDigest(order.project))/\(order.folderOwner)/\(order.id)")
    }

    /// Whether the keeper of [order] began in its terminal, or is over.
    func begun(_ order: RoutineRunOrder) -> Bool {
        let work = work(project: order.project, owner: order.folderOwner, id: order.id)
        return work.started != nil || work.end != nil
    }

    /// Takes the folder of [order] away before its keeper comes; false when
    /// it is there, or was.
    func giveUp(_ order: RoutineRunOrder) -> Bool {
        work(project: order.project, owner: order.folderOwner, id: order.id).giveUp()
    }

    /// Stops the command whose keeper in a terminal is [keeper], the keeper
    /// left to write its end.
    @discardableResult
    func stopInTerminal(_ keeper: ProcessIdentity, grace: TimeInterval = RunTreeStop.grace) -> Set<ProcessIdentity> {
        stopper.stopInTerminal(keeper, grace: grace)
    }

    /// Starts the keeper of [work] and waits till it said its command runs,
    /// ended, or took longer than [startPatience]; its pid.
    private func startKeeper(_ keeper: String, of work: RoutineRunFolder, environment: [String: String]) -> pid_t? {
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
        _ work: RoutineRunFolder, _ order: RoutineRunOrder, _ started: RoutineRunStarted, keeper: pid_t?,
        ended: @escaping @Sendable (RoutineCommandResult) -> Void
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
        of work: RoutineRunFolder, _ order: RoutineRunOrder, _ started: RoutineRunStarted?, lostAt: Date
    ) -> RoutineCommandResult {
        guard let end = work.end else {
            if order.terminal != nil, started == nil { return .notStarted(order.id, at: lostAt) }
            let sameBoot = order.boot == nil || order.boot == boot()
            // In a terminal the keeper killed is the root: what is left is
            // the command.
            if sameBoot, let identity = started?.command ?? started?.identity { stop(identity) }
            return RoutineCommandResult(
                outcome: .failed, report: "", why: (sameBoot ? RoutineWhy.commandGone : .macRestarted).rawValue,
                log: order.id, at: lostAt, inTerminal: order.terminal != nil)
        }
        // The owner's hand ended it: a quiet end, and no memory of a command
        // cut short, which may be half written.
        if end.hungUp == true || end.interrupted == true {
            return RoutineCommandResult(
                outcome: .nothing, report: "",
                why: (end.hungUp == true ? RoutineWhy.terminalClosed : .stoppedByOwner).rawValue,
                log: order.id, at: end.at, code: end.code, inTerminal: true)
        }
        if end.code == 127 { path.forget() }
        var result = Self.result(
            code: end.code, lastLine: end.lastLine, resultFile: work.result, stateFile: work.state,
            denied: end.denied, log: order.id, now: end.at)
        result.at = end.at
        result.code = end.code
        result.inTerminal = order.terminal != nil
        return result
    }

    // MARK: - Runs of the helper before

    /// The runs whose folders are there, of every project.
    func kept() -> [RoutineRunOrder] {
        let fileManager = FileManager.default
        func inside(_ folder: String) -> [String] {
            ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).sorted().map { folder + "/" + $0 }
        }
        return ([root] + (formerRoot.map { [$0] } ?? [])).flatMap(inside).flatMap(inside).flatMap(inside)
            .filter { ($0 as NSString).lastPathComponent.hasPrefix(RoutineRunFolder.prefix) }
            .compactMap { RoutineRunFolder(path: $0).order }
    }

    /// Takes up the run of [order], which a helper before this one started:
    /// watched as this one's own, or ended already.
    func adopt(
        _ order: RoutineRunOrder, ended: @escaping @Sendable (RoutineCommandResult) -> Void
    ) -> RoutineAdoption {
        let work = work(project: order.project, owner: order.folderOwner, id: order.id)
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
            RoutineCommandStart(pid: started.pid, identity: started.identity, log: order.log), work.memory)
    }

    /// The process of the run of [order] if it still goes, for a run no task
    /// has.
    func going(_ order: RoutineRunOrder) -> RoutineRunStarted? {
        let work = work(project: order.project, owner: order.folderOwner, id: order.id)
        return work.isHeld ? work.started : nil
    }

    /// Whether a command of task [number] goes, the header's run or not.
    func isBusy(project: String, owner: String) -> Bool {
        folders(project: project, owner: owner).contains { logs in
            ((try? FileManager.default.contentsOfDirectory(atPath: logs)) ?? [])
                .contains { $0.hasPrefix(RoutineRunFolder.prefix) && RoutineRunFolder(path: logs + "/" + $0).isHeld }
        }
    }

    /// The task's folder, and its folder under [formerRoot].
    private func folders(project: String, owner: String) -> [String] {
        [folder(project: project, owner: owner)] + (formerFolder(project: project, owner: owner).map { [$0] } ?? [])
    }

    /// Keeps [memory] of run [id] for the helper after this one.
    func remember(_ memory: RoutineRunMemory, project: String, owner: String, id: String) {
        work(project: project, owner: owner, id: id).write(memory)
    }

    /// The end of run [id] is written, or nobody's: its folder goes, and the
    /// oldest logs of its task.
    func forget(project: String, owner: String, id: String) {
        work(project: project, owner: owner, id: id).remove()
        prune(project: project, owner: owner)
    }

    /// Keeps the [keptLogs] newest logs of task [number], counted under
    /// [root] and [formerRoot] together; and the link the move apart left at
    /// a routine's number to [owner]'s folder goes once no run is going in
    /// it (`moveNumbered`).
    func prune(project: String, owner: String) {
        Self.prune(folders(project: project, owner: owner), keeping: tuned()[.routineLogs])
        Self.dropNumberedLinks(root: root, project: project, owner: owner)
    }

    /// Moves the logs of routine [number] of [project], as a build before
    /// task 426 kept them under its number, to its key's folder (task 426):
    /// the folder whole, with a run's folder going in it, and a link at the
    /// old place, for the keeper of a command going writes by its path. A
    /// folder moved already, or one the key has already, stays.
    static func moveNumbered(root: String, project: String, number: Int, key: RoutineKey) {
        let from = folder(in: root, project: project, owner: String(number))
        let to = folder(in: root, project: project, owner: key.value)
        var info = stat()
        guard lstat(from, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, lstat(to, &info) != 0, errno == ENOENT
        else { return }
        guard TrackerDesk.renameExclusively(from, to) else { return }
        symlink(key.value, from)
    }

    /// The links `moveNumbered` left to [owner]'s folder of [project], gone
    /// once no run's folder is in it.
    private static func dropNumberedLinks(root: String, project: String, owner: String) {
        let target = folder(in: root, project: project, owner: owner)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: target)) ?? []
        guard !names.contains(where: { $0.hasPrefix(RoutineRunFolder.prefix) }) else { return }
        let base = (target as NSString).deletingLastPathComponent
        for name in (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
        where Int(name) != nil {
            let path = base + "/" + name
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == owner { unlink(path) }
        }
    }

    /// Moves the logs under [formerRoot] to their place under [root], each
    /// the folder of a task: a helper's start does it. A log whose run's
    /// folder is still there stays with it, and so does the folder: its
    /// keeper writes by its path, and its order names the log. Folders left
    /// empty go, the former root with them; one moved already, or one that
    /// cannot move, stays where it is, found by its id.
    func moveFormerLogs() {
        guard let formerRoot else { return }
        let fileManager = FileManager.default
        func inside(_ folder: String) -> [String] {
            ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).sorted()
        }
        for digest in inside(formerRoot) {
            for number in inside(formerRoot + "/" + digest) {
                let from = formerRoot + "/" + digest + "/" + number
                let to = root + "/" + digest + "/" + number
                let names = inside(from)
                let working = Set(names.filter { $0.hasPrefix(RoutineRunFolder.prefix) }
                    .map { String($0.dropFirst(RoutineRunFolder.prefix.count)) + ".log" })
                for name in names where name.hasSuffix(".log") && !name.hasPrefix(".") && !working.contains(name) {
                    try? fileManager.createDirectory(atPath: to, withIntermediateDirectories: true)
                    _ = TrackerDesk.renameExclusively(from + "/" + name, to + "/" + name)
                }
                rmdir(from)
            }
            rmdir(formerRoot + "/" + digest)
        }
        rmdir(formerRoot)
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
    func note(_ line: String, log: String) { RoutineLog.note(line, path: log) }

    /// Whether [identity] is a process that still runs: its pid lives and
    /// started when it did.
    static func running(_ identity: ProcessIdentity) -> Bool {
        ProcessIdentity.current(identity.pid) == identity
    }

    /// The end of a command as the run's end says it.
    static func result(
        code: Int32, lastLine: String?, resultFile: String, stateFile: String, denied: Bool, log: String,
        now: Date = Date()
    ) -> RoutineCommandResult {
        let fallback = RoutineFormat.line(lastLine ?? "", limit: RoutineFormat.reportLimit)
        let state = FileManager.default.contents(atPath: stateFile).flatMap {
            RoutineFormat.isState($0) ? $0 : nil
        }
        guard code == 0 else {
            let why = code > 128 ? RoutineWhy.signal(code - 128) : RoutineWhy.exit(code)
            return RoutineCommandResult(
                outcome: .failed, report: fallback, why: why, state: state, denied: denied, log: log)
        }
        guard let data = FileManager.default.contents(atPath: resultFile) else {
            return RoutineCommandResult(outcome: .nothing, report: fallback, state: state, log: log)
        }
        // A shift outside a minute to ninety days is a slip as much as a
        // key misspelt.
        guard let said = RoutineResult.parse(String(decoding: data, as: UTF8.self)),
            said.next.map({ RoutineRule.shiftAllowed($0, now: now) }) ?? true
        else {
            return RoutineCommandResult(
                outcome: .failed, report: fallback, why: RoutineWhy.badResult.rawValue, state: state,
                log: log)
        }
        return RoutineCommandResult(
            outcome: said.outcome, report: said.report ?? fallback, next: said.next,
            reason: said.reason, state: state, log: log)
    }

    /// Keeps the [kept] newest logs of a task's [folders], together.
    static func prune(_ folders: [String], keeping kept: Int = keptLogs) {
        let fileManager = FileManager.default
        let logs = folders.flatMap { folder in
            ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".log") }.map { folder + "/" + $0 }
        }
            .map { path -> (String, Date) in
                let date = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                return (path, date ?? .distantPast)
            }
            .sorted { $0.1 > $1.1 }
        for (path, _) in logs.dropFirst(kept) { try? fileManager.removeItem(atPath: path) }
    }
}

/// What a command is to run as.
struct RoutineCommandOrder: Equatable, Sendable {
    /// The project's folder: the command's working folder.
    let project: String
    /// Whose run it is: a routine's, or a task's review (task 426).
    let owner: RunOwner
    /// The run's id: its log's name.
    let id: String
    let command: String
    var title = ""
    /// The task's memory, which the command gets a copy of.
    var state: Data? = nil
    /// The task's folder in the tracker, `SAQLUME_ROUTINE_FOLDER`: where
    /// its script is.
    var folder: String? = nil
    /// A run for while the owner is away: `SAQLUME_RUN_CLASS=idle`.
    var idle = false
    /// The wrapper the helper published, `SAQLUME_RUN_BIN`.
    var runBinary: String? = nil
    /// What it is for, `SAQLUME_ROUTINE_EVENTS` the file of it, and the last
    /// of it in a word, `SAQLUME_ROUTINE_EVENT` (task 383). A routine's run
    /// is given the file always, with none in it when it is for none.
    var events: Data? = nil
    var event: String? = nil
    /// Variables of its own, over the helper's: a review's login (task
    /// 390).
    var environment: [String: String] = [:]
}

/// A command that started.
struct RoutineCommandStart: Equatable, Sendable {
    let pid: pid_t
    /// The leader of its group as the header's `run_process` keeps it.
    let identity: ProcessIdentity?
    let log: String
}

/// How a command ended.
struct RoutineCommandResult: Equatable, Sendable {
    var outcome: RoutineOutcome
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
    /// Its exit as a shell says it; nil for a run lost (task 390).
    var code: Int32? = nil
    /// It ran in the owner's terminal: no log (task 522).
    var inTerminal = false

    /// The end of run [id] made for a terminal, whose command never began.
    static func notStarted(_ id: String, at: Date) -> RoutineCommandResult {
        RoutineCommandResult(
            outcome: .failed, report: "", why: RoutineWhy.terminalNotStarted.rawValue, log: id, at: at,
            inTerminal: true)
    }
}

/// A run made ready for the owner's terminal (task 522).
struct RoutineTerminalReady: Equatable, Sendable {
    let order: RoutineRunOrder
    /// Where `saqlume-run` is.
    let keeper: String
    /// Its run for `saqlume-run --terminal` (`RoutineTerminalKeeper.folder`).
    let address: String
}

/// A run of the helper before as the next one finds it.
enum RoutineAdoption: Equatable, Sendable {
    /// It goes on, and what the desk remembered of it.
    case going(RoutineCommandStart, RoutineRunMemory?)
    case ended(RoutineCommandResult, RoutineRunMemory?)
}

/// A run's log with a ceiling, as `RunLog` of the window keeps one
/// (`lib/agents/desk/run_log.dart`): the first [head] bytes as they come,
/// then only the newest [tail] bytes, written at [close] after a line that
/// says what fell out between. Every write is at the file's end: the helper
/// writes its own lines there while the command's keeper writes the output
/// (`note`).
final class RoutineLog: @unchecked Sendable {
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

    init?(path: String, head: Int = RoutineLog.defaultHead, tail: Int = RoutineLog.defaultTail) {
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

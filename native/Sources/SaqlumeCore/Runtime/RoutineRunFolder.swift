#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// A periodic command's run on disk (task 357): the folder its keeper and the
/// helper speak through, so that a helper which starts midway finds the run
/// as the one before left it. `docs/records/2026-12-15-periodic-run-keeper-design.md`.
///
/// Every file is written whole, beside its name and renamed over it. The run
/// goes on while its keeper holds the lock: the kernel lets it go however the
/// keeper ends, and no stranger under the same pid holds it.
struct RoutineRunFolder: Equatable, Sendable {
    static let prefix = ".work-"

    let path: String

    var state: String { path + "/" + RoutineFormat.stateFile }
    var result: String { path + "/result" }
    /// What the run is for (task 383).
    var events: String { path + "/events.json" }
    private var lock: String { path + "/lock" }

    /// What to run; nil for one this build cannot read, of another version
    /// too.
    var order: RoutineRunOrder? {
        read("order.json", RoutineRunOrder.self)
    }
    var started: RoutineRunStarted? { read("started.json", RoutineRunStarted.self) }
    var end: RoutineRunEnd? { read("end.json", RoutineRunEnd.self) }
    var memory: RoutineRunMemory? { read("desk.json", RoutineRunMemory.self) }

    @discardableResult
    func write(_ order: RoutineRunOrder) -> Bool { write(order, "order.json") }
    @discardableResult
    func write(_ started: RoutineRunStarted) -> Bool { write(started, "started.json") }
    @discardableResult
    func write(_ end: RoutineRunEnd) -> Bool { write(end, "end.json") }
    @discardableResult
    func write(_ memory: RoutineRunMemory) -> Bool { write(memory, "desk.json") }

    /// When the helper last wrote what it remembers: once a minute at least,
    /// so the last it saw of the run.
    var remembered: Date? {
        (try? FileManager.default.attributesOfItem(atPath: path + "/desk.json"))?[.modificationDate] as? Date
    }

    func remove() { try? FileManager.default.removeItem(atPath: path) }

    // MARK: - The lock

    /// The keeper's hold on the run, given up by closing it: nil while
    /// another has it, or with no folder. A helper looking whether the run
    /// goes holds it for an instant, which is waited out.
    func hold(patience: TimeInterval = 2) -> Int32? {
        let descriptor = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        let until = Date().addingTimeInterval(patience)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EINTR || (errno == EWOULDBLOCK && Date() < until) else {
                close(descriptor)
                return nil
            }
            usleep(10_000)
        }
        return descriptor
    }

    /// Whether [descriptor], a hold of this folder, is of the folder there
    /// is: a lock file removed while its hold was waited for is held by
    /// nobody else, and its run is over.
    func isHere(_ descriptor: Int32) -> Bool {
        var held = stat()
        var here = stat()
        return fstat(descriptor, &held) == 0 && lstat(lock, &here) == 0
            && held.st_ino == here.st_ino && held.st_dev == here.st_dev
    }

    /// Takes the folder of a run made for a terminal away, under its lock;
    /// false when its keeper is at it, or was. A keeper that comes to the
    /// lock later finds the folder gone (`isHere`) and starts nothing.
    func giveUp() -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return true }
        guard let held = hold(patience: 0) else { return false }
        defer { close(held) }
        guard isHere(held), started == nil, end == nil else { return false }
        remove()
        return true
    }

    /// Whether the run goes on.
    var isHeld: Bool {
        let descriptor = open(lock, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    /// Returns once the run no longer goes.
    func waitForEnd() {
        let descriptor = open(lock, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_SH) != 0, errno == EINTR {}
    }

    // MARK: - The files

    private func read<T: Decodable>(_ name: String, _ type: T.Type) -> T? {
        FileManager.default.contents(atPath: path + "/" + name).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func write<T: Encodable>(_ value: T, _ name: String) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path + "/" + name), options: .atomic)) != nil
    }
}

/// Whose run a command is (task 426): a routine's, by its key, or a task's
/// review, by the task's number.
enum RunOwner: Hashable, Sendable {
    case routine(RoutineKey)
    case task(Int)

    /// The name of the folder of its logs.
    var folderName: String {
        switch self {
        case let .routine(key): key.value
        case let .task(number): String(number)
        }
    }
}

extension RoutineCommandOrder {
    /// The name of the folder of the order's logs.
    var folderOwner: String { owner.folderName }
}

/// `order.json`: what the keeper runs, and for which routine or task.
struct RoutineRunOrder: Codable, Equatable, Sendable {
    /// A keeper of one build meets the helper of the next: what either reads
    /// of the other changes with this number. Version 2 (task 426) names a
    /// routine by its key (`routine`) or a review by its task (`task`),
    /// exactly one; version 1, still read, has `number` alone — a reviewed
    /// task's under `review-runs`, a routine's under `routine-runs`, which
    /// the desk finds by the run's id in its header.
    static let version = 2

    var version = RoutineRunOrder.version
    let project: String
    /// The routine of a version 2 order.
    var routine: RoutineKey? = nil
    /// The reviewed task of a version 2 order.
    var task: Int? = nil
    /// The number of a version 1 order.
    var number: Int? = nil
    let title: String
    let id: String
    let shell: String
    let command: String
    let log: String
    /// The Mac's boot the run began in (`kern.bootsessionuuid`).
    let boot: String?
    /// The variables the run is told itself by, over the terminal's own: of a
    /// run in a terminal alone (task 522), whose shell the helper did not
    /// start.
    var environment: [String: String]? = nil
    /// When it was made for a terminal: the window types its line there, and
    /// the keeper starts by it. Nil for a run in the background.
    var terminal: Date? = nil

    init(
        project: String, owner: RunOwner, title: String, id: String, shell: String, command: String, log: String,
        boot: String?, environment: [String: String]? = nil, terminal: Date? = nil
    ) {
        self.environment = environment
        self.terminal = terminal
        self.project = project
        switch owner {
        case let .routine(key): routine = key
        case let .task(number): task = number
        }
        self.title = title
        self.id = id
        self.shell = shell
        self.command = command
        self.log = log
        self.boot = boot
    }

    /// An order of version 1, as a build before task 426 wrote it.
    init(
        project: String, number: Int, title: String, id: String, shell: String, command: String, log: String,
        boot: String?
    ) {
        version = 1
        self.project = project
        self.number = number
        self.title = title
        self.id = id
        self.shell = shell
        self.command = command
        self.log = log
        self.boot = boot
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        project = try container.decode(String.self, forKey: .project)
        routine = try container.decodeIfPresent(RoutineKey.self, forKey: .routine)
        task = try container.decodeIfPresent(Int.self, forKey: .task)
        number = try container.decodeIfPresent(Int.self, forKey: .number)
        title = try container.decode(String.self, forKey: .title)
        id = try container.decode(String.self, forKey: .id)
        shell = try container.decode(String.self, forKey: .shell)
        command = try container.decode(String.self, forKey: .command)
        log = try container.decode(String.self, forKey: .log)
        boot = try container.decodeIfPresent(String.self, forKey: .boot)
        environment = try container.decodeIfPresent([String: String].self, forKey: .environment)
        terminal = try container.decodeIfPresent(Date.self, forKey: .terminal)
        // Version 1 names its number alone; version 2 a routine or a task,
        // exactly one. Any other is no order of a build this one meets.
        let fits = switch version {
        case 1: number != nil && routine == nil && task == nil
        case 2: number == nil && (routine == nil) != (task == nil)
        default: false
        }
        guard fits else {
            throw DecodingError.dataCorruptedError(
                forKey: .version, in: container, debugDescription: "no order of version \(version)")
        }
    }

    /// Its owner, nil for a version 1 order (`number`).
    var owner: RunOwner? { routine.map(RunOwner.routine) ?? task.map(RunOwner.task) }

    /// The name of the folder of its logs: the key, or the number.
    var folderOwner: String { routine?.value ?? (task ?? number).map(String.init) ?? "" }

    /// The boot the Mac is in now.
    static func currentBoot() -> String? {
        #if os(macOS)
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        #else
        // Linux names each boot in /proc/sys/kernel/random/boot_id.
        guard let text = try? String(contentsOfFile: "/proc/sys/kernel/random/boot_id", encoding: .utf8) else {
            return nil
        }
        let boot = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return boot.isEmpty ? nil : boot
        #endif
    }
}

/// `started.json`: the command's process, the root of the run's tree. The
/// keeper is none of it. In a terminal (task 522) the root is the keeper: it
/// leads the group the command is in, and is there before the command.
struct RoutineRunStarted: Codable, Equatable, Sendable {
    let pid: pid_t
    /// Nil for a command that ended before it was looked at.
    let identity: ProcessIdentity?
    /// In a terminal, the command itself once it runs: the root left when
    /// the keeper was killed.
    var command: ProcessIdentity? = nil
}

/// `end.json`: how the command ended.
struct RoutineRunEnd: Codable, Equatable, Sendable {
    /// Its exit as a shell says it.
    let code: Int32
    /// The last line of its output with anything on it.
    let lastLine: String?
    /// macOS refused it something.
    let denied: Bool
    let at: Date
    /// In a terminal (task 522): the owner stopped it with Ctrl+C.
    var interrupted: Bool? = nil
    /// In a terminal: it was closed under the command.
    var hungUp: Bool? = nil
}

/// `desk.json`: what the desk of periodic tasks remembers of a run and could
/// not learn again.
struct RoutineRunMemory: Codable, Equatable, Sendable {
    var by: RoutineTrigger
    var whenAway: Bool
    var say: AwayRunSay
    var plan: AwayPlan
    var pausedAt: Date?
    var saidBy: LoadPauseBy?
    var stoodAt: Date?
    var cannotStand: Bool
    var stopping: Bool
    var interrupting: RoutineInterruption?
    /// Had a place on the load desk once.
    var begun: Bool
    /// The seconds worked, up to which moment of the monotonic clock, and
    /// whether the time went on counting from there: the clock is one for
    /// every process of a boot, and no run outlives the boot.
    var worked: TimeInterval
    var workedTo: TimeInterval
    var counting: Bool
}

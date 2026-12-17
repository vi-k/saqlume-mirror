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
    private var lock: String { path + "/lock" }

    /// What to run; nil for one this build cannot read, of another version
    /// too.
    var order: RoutineRunOrder? {
        read("order.json", RoutineRunOrder.self).flatMap { $0.version == RoutineRunOrder.version ? $0 : nil }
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

/// `order.json`: what the keeper runs, and for which task.
struct RoutineRunOrder: Codable, Equatable, Sendable {
    /// A keeper of one build meets the helper of the next: what either reads
    /// of the other changes with this number.
    static let version = 1

    var version = RoutineRunOrder.version
    let project: String
    let number: Int
    let title: String
    let id: String
    let shell: String
    let command: String
    let log: String
    /// The Mac's boot the run began in (`kern.bootsessionuuid`).
    let boot: String?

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
/// keeper is none of it.
struct RoutineRunStarted: Codable, Equatable, Sendable {
    let pid: pid_t
    /// Nil for a command that ended before it was looked at.
    let identity: ProcessIdentity?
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

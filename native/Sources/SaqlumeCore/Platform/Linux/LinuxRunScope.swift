#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The systemd scope a run for while the owner is away lives in on Linux
/// (task 397): its keeper moves itself there before the command starts, and
/// the command's whole tree is born inside. Its CPU weight is the run's
/// priority: lowered while the owner is back, given back when they leave.
enum LinuxRunScope {
    static let prefix = "saqlume-run-"
    static let usualWeight: UInt64 = 100
    static let loweredWeight: UInt64 = 1

    /// The unit's name for run [id] of the project whose log folder is
    /// [projectDigest]: the run's id is unique within its project only.
    static func unit(projectDigest: String, id: String) -> String {
        let safe = (projectDigest + "-" + id).map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return prefix + String(safe) + ".scope"
    }

    /// The scope of process [pid], read from `/proc/<pid>/cgroup`: its unit's
    /// name and its folder under [cgroupRoot]; `nil` for a process in no
    /// run's scope, or gone.
    static func scope(
        of pid: pid_t, proc: String = "/proc", cgroupRoot: String = "/sys/fs/cgroup"
    ) -> (unit: String, folder: String)? {
        guard let text = try? String(contentsOfFile: "\(proc)/\(pid)/cgroup", encoding: .utf8) else { return nil }
        // cgroup v2: one line, `0::/user.slice/…/app.slice/<unit>`.
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("0::") }) else { return nil }
        let path = String(line.dropFirst(3))
        guard let last = path.split(separator: "/").last, last.hasPrefix(prefix), last.hasSuffix(".scope") else {
            return nil
        }
        return (String(last), cgroupRoot + path)
    }

    /// Whether the run whose root is [pid] can be lowered: it lives in its
    /// scope and the scope has the `cpu` controller, so its weight acts.
    static func canLower(_ pid: pid_t, proc: String = "/proc", cgroupRoot: String = "/sys/fs/cgroup") -> Bool {
        guard let scope = scope(of: pid, proc: proc, cgroupRoot: cgroupRoot),
              let controllers = try? String(contentsOfFile: scope.folder + "/cgroup.controllers", encoding: .utf8)
        else { return false }
        return controllers.split(whereSeparator: \.isWhitespace).contains("cpu")
    }

    // MARK: - systemd

    static let manager = (
        destination: "org.freedesktop.systemd1", path: "/org/freedesktop/systemd1",
        interface: "org.freedesktop.systemd1.Manager")
    /// How long the keeper waits to find itself in the new scope.
    static let patience: TimeInterval = 5

    /// Moves this process into a new scope [unit] of the user's systemd and
    /// waits till `/proc/self/cgroup` says so; whether it is there. No
    /// systemd of the user, a refusal or a scope that does not come in time
    /// is false: the run goes as before, outside a scope, and is paused
    /// rather than lowered when the owner is back.
    static func enter(
        _ unit: String, bus: SharedDBusConnection = .session, pid: pid_t = getpid(),
        proc: String = "/proc", patience: TimeInterval = patience
    ) -> Bool {
        do {
            _ = try bus.call(.call(
                destination: manager.destination, path: manager.path, interface: manager.interface,
                member: "StartTransientUnit",
                body: [
                    .string(unit), .string("fail"),
                    .array(element: "(sv)", [
                        .structure([.string("PIDs"), .variant(.array(element: "u", [.uint32(UInt32(pid))]))]),
                        .structure([.string("Description"), .variant(.string("Saqlume run for while the owner is away"))]),
                        .structure([.string("CPUWeight"), .variant(.uint64(usualWeight))]),
                    ]),
                    .array(element: "(sa(sv))", []),
                ]))
        } catch {
            return false
        }
        let until = Date().addingTimeInterval(patience)
        while true {
            if scope(of: pid, proc: proc)?.unit == unit { return true }
            guard Date() < until else { return false }
            usleep(50_000)
        }
    }

    /// How often the keeper asks for the usual weight back.
    static let giveBackTries = 5

    /// Gives scope [unit] the usual weight back as its command ends; whether
    /// systemd took it. Asked again a few times: what the command left
    /// behind would otherwise stay lowered with nobody to give it back, as
    /// the helper no longer sees the run (task 397).
    @discardableResult
    static func giveBack(
        _ unit: String, bus: SharedDBusConnection = .session, tries: Int = giveBackTries,
        pause: TimeInterval = 1
    ) -> Bool {
        for attempt in 0..<tries {
            if (try? setWeight(unit, usualWeight, bus: bus)) != nil { return true }
            if attempt + 1 < tries { usleep(useconds_t(pause * 1_000_000)) }
        }
        return false
    }

    /// Sets the CPU weight of scope [unit] for as long as it lives.
    static func setWeight(_ unit: String, _ weight: UInt64, bus: SharedDBusConnection = .session) throws {
        _ = try bus.call(.call(
            destination: manager.destination, path: manager.path, interface: manager.interface,
            member: "SetUnitProperties",
            body: [
                .string(unit), .boolean(true),
                .array(element: "(sv)", [.structure([.string("CPUWeight"), .variant(.uint64(weight))])]),
            ]))
    }
}
/// The weights of runs' scopes as the helper set them (task 397): the
/// priority of a tree is lowered and given back process by process
/// (`RunTreePriority`), and every process of a run shares its scope, so the
/// bus is called only when a scope's weight is to change.
final class LinuxScopeWeights: @unchecked Sendable {
    static let live = LinuxScopeWeights(
        scope: { LinuxRunScope.scope(of: $0)?.unit },
        apply: { try LinuxRunScope.setWeight($0, $1) })
    /// Runs end and their scopes with them: past this many, what was set is
    /// forgotten, and the next look sets each again once.
    static let remembered = 256

    private let lock = NSLock()
    private var set: [String: UInt64] = [:]
    private let scope: @Sendable (pid_t) -> String?
    private let apply: @Sendable (String, UInt64) throws -> Void

    init(scope: @escaping @Sendable (pid_t) -> String?, apply: @escaping @Sendable (String, UInt64) throws -> Void) {
        self.scope = scope
        self.apply = apply
    }

    /// Lowers the scope of process [pid], or gives its weight back; a
    /// process in no run's scope is left alone. A call the bus refused is
    /// tried again at the next look.
    func lower(_ pid: pid_t, _ lowered: Bool) {
        guard let unit = scope(pid) else { return }
        let weight = lowered ? LinuxRunScope.loweredWeight : LinuxRunScope.usualWeight
        guard lock.withLock({ set[unit] != weight }) else { return }
        guard (try? apply(unit, weight)) != nil else { return }
        lock.withLock {
            if set.count >= Self.remembered { set.removeAll() }
            set[unit] = weight
        }
    }
}
#endif

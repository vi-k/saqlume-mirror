#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The machine's counters on Linux, from `/proc` and `/sys` (task 109).
///
/// Shaped as macOS's: `RawHostCounters` in, `HostMetricsProvider` computes the
/// sample. Memory is counted in pages of one KiB, the unit `/proc/meminfo`
/// speaks: «used» is `MemTotal − MemAvailable`, all of it in the active
/// pages, as the kernel's own estimate of what cannot be had back without
/// swapping. Nothing is counted as compressed: zram and zswap hide their
/// pages inside the swap figures.
struct LinuxHostCounters: Sendable {
    var proc = ProcFileSystem()
    var system = "/sys"
    var disk = DiskMonitor()
    var owner: uid_t = getuid()
    var now: @Sendable () -> Date = Date.init

    func read() throws -> RawHostCounters {
        guard let cpu = Self.cpu(proc.text("stat")) else {
            throw SystemServiceUnavailable(service: "/proc/stat")
        }
        guard let memory = Self.memory(proc.text("meminfo")) else {
            throw SystemServiceUnavailable(service: "/proc/meminfo")
        }
        let swappedOutKiB = Self.vmstat(proc.text("vmstat"), "pswpout").map {
            $0 &* UInt64(max(sysconf(Int32(_SC_PAGESIZE)), 1)) / 1024
        } ?? 0
        let space = try disk.currentSpace()
        return RawHostCounters(
            capturedAt: now(),
            cpuUserTicks: cpu.user,
            cpuSystemTicks: cpu.system,
            cpuNiceTicks: cpu.nice,
            cpuIdleTicks: cpu.idle,
            pageSizeBytes: 1024,
            freePages: memory.availableKiB,
            activePages: memory.totalKiB - min(memory.availableKiB, memory.totalKiB),
            inactivePages: 0,
            wiredPages: 0,
            compressedPages: 0,
            swapOutPages: swappedOutKiB,
            memoryTotalBytes: memory.totalKiB &* 1024,
            memoryAvailableBytes: memory.availableKiB &* 1024,
            memoryPressure: Self.pressure(proc.text("pressure/memory")),
            thermalState: LinuxThermalZones(root: system + "/class/thermal").level(),
            diskFreeBytes: space.freeBytes,
            diskTotalBytes: space.totalBytes,
            userProcessCount: userProcessCount()
        )
    }

    /// `/proc/<pid>` belongs to the process's effective user: one `stat` a
    /// process, and no file of it opened.
    func userProcessCount() -> Int {
        (proc.processIDs() ?? []).count { pid in
            var status = stat()
            return stat(proc.path("\(pid)"), &status) == 0 && status.st_uid == owner
        }
    }

    struct CPU: Equatable {
        let user: UInt64
        let nice: UInt64
        let system: UInt64
        let idle: UInt64
    }

    /// The `cpu` line: user, nice, system, idle, iowait, irq, softirq,
    /// steal (guest time is already inside user). Waiting for the disk is
    /// idle, the interrupts and time a hypervisor took are the system's.
    static func cpu(_ text: String?) -> CPU? {
        guard let line = text?.split(separator: "\n").first(where: { $0.hasPrefix("cpu ") }) else { return nil }
        let numbers = line.split(separator: " ").dropFirst().compactMap { UInt64($0) }
        guard numbers.count >= 4 else { return nil }
        func at(_ index: Int) -> UInt64 { index < numbers.count ? numbers[index] : 0 }
        return CPU(
            user: at(0), nice: at(1),
            system: at(2) &+ at(5) &+ at(6) &+ at(7),
            idle: at(3) &+ at(4))
    }

    struct Memory: Equatable {
        let totalKiB: UInt64
        let availableKiB: UInt64
    }

    static func memory(_ text: String?) -> Memory? {
        guard let text else { return nil }
        var values: [Substring: UInt64] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == ":" || $0 == " " })
            if parts.count >= 2, let value = UInt64(parts[1]) { values[parts[0]] = value }
        }
        guard let total = values["MemTotal"], total > 0, let available = values["MemAvailable"] else { return nil }
        return Memory(totalKiB: total, availableKiB: available)
    }

    static func vmstat(_ text: String?, _ key: String) -> UInt64? {
        text?.split(separator: "\n").lazy.compactMap { line -> UInt64? in
            let parts = line.split(separator: " ")
            return parts.count == 2 && parts[0] == key ? UInt64(parts[1]) : nil
        }.first
    }

    /// A tenth of the last ten seconds — the share PSI's `avg10` counts in
    /// percent — is where a stall stops being a blip: `some` (a task waited
    /// on memory) is a warning, `full` (every task waited) is critical.
    /// macOS's own levels have no number to borrow; this is the nearest to
    /// «memory now slows the machine down» PSI can say.
    static let pressureStallPercent = 10.0

    /// `/proc/pressure/memory`; no file (a kernel without PSI) is no reading.
    static func pressure(_ text: String?) -> MemoryPressureLevel {
        guard let text else { return .unknown }
        func average(_ kind: String) -> Double? {
            guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(kind + " ") }),
                  let field = line.split(separator: " ").first(where: { $0.hasPrefix("avg10=") })
            else { return nil }
            return Double(field.dropFirst("avg10=".count))
        }
        guard let some = average("some") else { return .unknown }
        if let full = average("full"), full >= pressureStallPercent { return .critical }
        return some >= pressureStallPercent ? .warning : .normal
    }
}

/// How hot the machine runs, by the kernel's thermal zones and the trip
/// points their drivers named (task 109).
///
/// Each zone stands at the highest trip it has reached: `passive` (the
/// kernel starts slowing the processor) is `fair`, `hot` is `serious`,
/// `critical` (the kernel shuts down) is `critical`; below them, `nominal`.
/// The machine is its hottest zone. `active` trips only start fans and say
/// nothing of strain. No zone with such a trip is no reading: `unknown`.
struct LinuxThermalZones: Sendable {
    var root = "/sys/class/thermal"

    func level() -> ThermalLevel {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return .unknown }
        var hottest: ThermalLevel?
        for name in names.sorted() where name.hasPrefix("thermal_zone") {
            guard let level = zoneLevel(root + "/" + name) else { continue }
            if hottest.map({ level.severityRank > $0.severityRank }) ?? true { hottest = level }
        }
        return hottest ?? .unknown
    }

    private func number(_ path: String) -> Int64? {
        (try? String(contentsOfFile: path, encoding: .utf8))
            .flatMap { Int64($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func zoneLevel(_ zone: String) -> ThermalLevel? {
        guard let temperature = number(zone + "/temp"),
              let files = try? FileManager.default.contentsOfDirectory(atPath: zone)
        else { return nil }
        var trips: [ThermalLevel: Int64] = [:]
        for file in files where file.hasPrefix("trip_point_") && file.hasSuffix("_type") {
            let type = (try? String(contentsOfFile: zone + "/" + file, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let level: ThermalLevel? = switch type {
            case "passive": .fair
            case "hot": .serious
            case "critical": .critical
            default: nil
            }
            // A trip at zero or below is one the driver left unset.
            guard let level,
                  let at = number(zone + "/" + file.dropLast("_type".count) + "_temp"), at > 0
            else { continue }
            trips[level] = min(trips[level] ?? at, at)
        }
        guard !trips.isEmpty else { return nil }
        return [ThermalLevel.critical, .serious, .fair].first { level in
            trips[level].map { temperature >= $0 } ?? false
        } ?? .nominal
    }
}

/// The battery from `/sys/class/power_supply` (task 109): the system's
/// own, not a mouse's (`scope` `Device`). Several are one: their charge
/// summed by energy where they say it. Wall power is any `Mains`, `USB`
/// or `USB_C` supply that is online. No battery is no reading.
struct LinuxPowerSupplies: Sendable {
    var root = "/sys/class/power_supply"

    /// A battery of this machine is listed and no battery's charge could be
    /// read (task 113): not the absence of a battery, which is no reason to
    /// let the lid go, but a charge nobody knows.
    func batteryUnreadable() -> Bool {
        guard battery() == nil,
              let names = try? FileManager.default.contentsOfDirectory(atPath: root)
        else { return false }
        return names.contains { name in
            let supply = root + "/" + name
            func text(_ file: String) -> String? {
                (try? String(contentsOfFile: supply + "/" + file, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return text("type") == "Battery" && text("scope") != "Device" && text("present") != "0"
        }
    }

    func battery() -> BatteryReading? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return nil }
        var percents: [(percent: Double, weight: Double)] = []
        var charging = false
        var wall = false
        for name in names.sorted() {
            let supply = root + "/" + name
            func text(_ file: String) -> String? {
                (try? String(contentsOfFile: supply + "/" + file, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            switch text("type") {
            case "Battery":
                guard text("scope") != "Device", text("present") != "0",
                      let percent = text("capacity").flatMap(Double.init)
                else { continue }
                let weight = (text("energy_full") ?? text("charge_full")).flatMap(Double.init) ?? 1
                percents.append((percent, max(weight, 1)))
                if text("status") == "Charging" { charging = true }
            case "Mains", "USB", "USB_C":
                if text("online") == "1" { wall = true }
            default:
                continue
            }
        }
        guard !percents.isEmpty else { return nil }
        let total = percents.reduce(0) { $0 + $1.weight }
        let percent = percents.reduce(0) { $0 + $1.percent * $1.weight } / total
        return BatteryReading(percent: percent, isCharging: charging, isOnWallPower: wall || charging)
    }
}
#endif

#if os(Linux)
/// The sample of each cycle against the counters of the cycle before, as
/// `MachHostMetricsProvider` keeps them on macOS.
final class LinuxHostMetricsProvider: @unchecked Sendable {
    private let lock = NSLock()
    private let counters: LinuxHostCounters
    private var previous: RawHostCounters?

    init(counters: LinuxHostCounters = LinuxHostCounters()) {
        self.counters = counters
    }

    func sample() throws -> HostSample {
        try lock.withLock {
            let current = try counters.read()
            let sample = try HostMetricsProvider(readCounters: { current }).sample(previous: previous)
            previous = current
            return sample
        }
    }
}
#endif

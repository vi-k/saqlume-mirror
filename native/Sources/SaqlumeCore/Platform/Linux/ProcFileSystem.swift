#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// `/proc/<pid>/stat`, the fields the helper reads (task 109).
///
/// The name sits in parentheses and may hold spaces and parentheses of its
/// own: it ends at the last `)`, and the fields are counted from there.
struct ProcStat: Equatable, Sendable {
    /// `comm`: the kernel's name, cut to 15 bytes.
    let name: String
    /// `R`, `S`, `D`, `T` (stopped by a signal), `t` (stopped by a tracer)…
    let state: Character
    let parentPID: Int32
    let processGroupID: Int32
    /// `session`: the pid of the session's leader.
    let sessionLeader: Int32
    /// `tty_nr`: the controlling terminal's device, 0 for none.
    let terminal: UInt32
    let userTicks: UInt64
    let systemTicks: UInt64
    /// `cutime`, `cstime`: the children this process waited for.
    let reapedUserTicks: UInt64
    let reapedSystemTicks: UInt64
    /// Ticks from boot to the process's start.
    let startTicks: UInt64

    var stopped: Bool { state == "T" || state == "t" }

    init?(_ text: String) {
        guard let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"), open < close else {
            return nil
        }
        name = String(text[text.index(after: open)..<close])
        // Field 3 (state) is the first after the name.
        let fields = text[text.index(after: close)...].split(separator: " ", omittingEmptySubsequences: true)
        guard fields.count >= 20, let state = fields[0].first,
              let parent = Int32(fields[1]), let group = Int32(fields[2]),
              let leader = Int32(fields[3]),
              let terminal = Int64(fields[4]),
              let user = UInt64(fields[11]), let system = UInt64(fields[12]),
              let reapedUser = Int64(fields[13]), let reapedSystem = Int64(fields[14]),
              let start = UInt64(fields[19])
        else { return nil }
        self.state = state
        parentPID = parent
        processGroupID = group
        sessionLeader = leader
        self.terminal = UInt32(truncatingIfNeeded: terminal)
        userTicks = user
        systemTicks = system
        reapedUserTicks = UInt64(max(reapedUser, 0))
        reapedSystemTicks = UInt64(max(reapedSystem, 0))
        startTicks = start
    }
}

/// The terminal `tty_nr` names, as `ps` writes it: `pts/3`, `tty2`; nil for
/// none or a device that is not a terminal the helper knows.
func linuxTerminalName(_ device: UInt32) -> String? {
    guard device != 0 else { return nil }
    let major = (device >> 8) & 0xfff
    let minor = (device & 0xff) | ((device >> 12) & 0xfff00)
    switch major {
    case 136...143: return "pts/\((major - 136) * 256 + minor)"
    case 4 where minor < 64: return "tty\(minor)"
    default: return nil
    }
}

/// What the helper names a process: the last component of `argv[0]` when its
/// first 15 bytes are `comm`, so a link keeps its own name and a long name is
/// not cut (`codex-code-mode-host`); `comm` otherwise — a process that
/// rewrote its arguments, or a kernel thread with none.
func linuxProcessName(comm: String, arguments: [String]) -> String {
    guard let first = arguments.first, !first.isEmpty else { return comm }
    let last = (first as NSString).lastPathComponent
    guard !last.isEmpty, last.utf8.prefix(15).elementsEqual(comm.utf8) else { return comm }
    return last
}

/// `/proc` and the files beside it, under a root the cases can replace.
struct ProcFileSystem: Sendable {
    let root: String

    init(root: String = "/proc") {
        self.root = root
    }

    func path(_ relative: String) -> String { root + "/" + relative }

    func text(_ relative: String) -> String? {
        guard let data = Self.contents(atPath: path(relative)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The whole file, read until a read gives nothing. A file of `/proc`
    /// says it is empty, and Foundation's `contents(atPath:)` takes a read
    /// that gives less than it asked for as the end; a table such as
    /// `/proc/net/tcp` gives a page at a time, and was read as its first
    /// 4050 bytes of two and a half megabytes, a process's own pair lost past
    /// them (check-linux of task 109, 2026-12-17). Nil when the file cannot
    /// be opened or read.
    static func contents(atPath path: String) -> Data? {
        let descriptor = Libc.open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { Libc.close(descriptor) }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { Libc.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { return data }
            data.append(contentsOf: chunk[0..<count])
        }
    }

    /// The target of a link of `/proc`, and the errno when there is none.
    func link(_ relative: String) -> (target: String?, error: Int32) {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = readlink(path(relative), &buffer, buffer.count - 1)
        guard count >= 0 else { return (nil, errno) }
        buffer[count] = 0
        return (String(cString: buffer), 0)
    }

    func stat(of pid: Int32) -> ProcStat? {
        text("\(pid)/stat").flatMap(ProcStat.init)
    }

    /// What the threads of a process now waited on a run queue in all: the
    /// second number of each `task/<tid>/schedstat`, as the process's own
    /// file tells of its first thread alone (task 462). Zero from a kernel
    /// built without it. A thread that ended takes its waiting along, so the
    /// sum may go down.
    func waitedNanoseconds(of pid: Int32) -> UInt64 {
        guard let threads = try? FileManager.default.contentsOfDirectory(atPath: path("\(pid)/task")) else { return 0 }
        return threads.reduce(0) { sum, thread in
            let numbers = text("\(pid)/task/\(thread)/schedstat")?.split(whereSeparator: \.isWhitespace) ?? []
            guard numbers.count >= 2, let waited = UInt64(numbers[1]) else { return sum }
            return sum &+ waited
        }
    }

    /// `argv`, split at its NULs; empty for a kernel thread or a process of
    /// another user the kernel will not show.
    func arguments(of pid: Int32) -> [String] {
        guard let data = Self.contents(atPath: path("\(pid)/cmdline")) else { return [] }
        var parts = data.split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        if parts.last == "" { parts.removeLast() }
        return parts
    }

    /// The effective uid, `Uid:`'s second number.
    func effectiveUID(of pid: Int32) -> uid_t? {
        guard let status = text("\(pid)/status") else { return nil }
        for line in status.split(separator: "\n") where line.hasPrefix("Uid:") {
            let numbers = line.dropFirst(4).split(whereSeparator: \.isWhitespace)
            guard numbers.count >= 2 else { return nil }
            return uid_t(numbers[1])
        }
        return nil
    }

    /// `btime` of `/proc/stat`: the boot, in seconds of the epoch, as the
    /// clock stands now.
    func bootTime() -> UInt64? {
        guard let stat = text("stat") else { return nil }
        for line in stat.split(separator: "\n") where line.hasPrefix("btime ") {
            return UInt64(line.dropFirst(6).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    func bootID() -> String? {
        text("sys/kernel/random/boot_id")?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The pids of `/proc`.
    func processIDs() -> [Int32]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { return nil }
        return names.compactMap { name in
            guard let first = name.utf8.first, first >= UInt8(ascii: "1"), first <= UInt8(ascii: "9") else {
                return nil
            }
            return Int32(name)
        }
    }
}

/// Ticks of the kernel's clock a second (`CLK_TCK`, 100 on every Linux the
/// helper meets).
let linuxClockTicks: UInt64 = {
    let ticks = sysconf(Int32(_SC_CLK_TCK))
    return ticks > 0 ? UInt64(ticks) : 100
}()

/// The moment of this boot, taken once for the whole boot (task 109).
///
/// A process's start on Linux is ticks from boot, and the boot's moment,
/// `btime`, is worked out again from the clock each time it is read: a step
/// of the clock (a sync after logging in or waking) moves it, and with it
/// the start of every process. An identity is compared across processes
/// and restarts — tracker holders write it down — so the boot's moment is
/// read once and kept in a file named by the boot's id: the first reader of
/// a boot makes it, whoever it is, and every reader after reads it.
final class BootAnchor: @unchecked Sendable {
    static let shared = BootAnchor(
        directory: HelperPlaces.current.data,
        proc: ProcFileSystem())

    private let directory: URL?
    private let proc: ProcFileSystem
    private let lock = NSLock()
    private var kept: (boot: String, seconds: UInt64)?

    init(directory: URL?, proc: ProcFileSystem) {
        self.directory = directory
        self.proc = proc
    }

    static let prefix = "boot-"

    /// The boot's moment in seconds of the epoch; the live `btime` when the
    /// boot's id or the folder cannot be had, as before the anchor.
    func seconds() -> UInt64? {
        guard let boot = proc.bootID(), !boot.isEmpty else { return proc.bootTime() }
        if let kept = lock.withLock({ kept }), kept.boot == boot { return kept.seconds }
        guard let directory else { return proc.bootTime() }
        let file = directory.appendingPathComponent(Self.prefix + boot)
        if let found = Self.read(file) { return keep(boot, found) }
        guard let live = proc.bootTime() else { return nil }
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
        else { return live }
        // Made whole aside, then linked in: a second reader either links first
        // or finds the first one's file, never half of one.
        let draft = directory.appendingPathComponent(".\(Self.prefix)\(boot).\(getpid()).\(UInt32.random(in: 0...UInt32.max))")
        guard FileManager.default.createFile(atPath: draft.path, contents: Data("\(live)\n".utf8)) else { return live }
        defer { unlink(draft.path) }
        if link(draft.path, file.path) == 0 {
            removeOtherBoots(than: boot, in: directory)
            return keep(boot, live)
        }
        if let found = Self.read(file) { return keep(boot, found) }
        return live
    }

    private func keep(_ boot: String, _ seconds: UInt64) -> UInt64 {
        lock.withLock { kept = (boot, seconds) }
        return seconds
    }

    private static func read(_ file: URL) -> UInt64? {
        guard let data = ProcFileSystem.contents(atPath: file.path) else { return nil }
        return UInt64(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func removeOtherBoots(than boot: String, in directory: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name.hasPrefix(Self.prefix) && name != Self.prefix + boot {
            unlink(directory.appendingPathComponent(name).path)
        }
    }

    /// Now in microseconds of the epoch, counted as a process's start is: the
    /// boot's moment and the time since boot. A step of the clock after the
    /// anchor was made moves `Date()`, and a start read now would seem to
    /// lie ahead of it or behind; it moves neither of these.
    func now() -> UInt64? {
        guard let boot = seconds() else { return nil }
        let (base, overflow) = boot.multipliedReportingOverflow(by: 1_000_000)
        let (sum, overflow2) = base.addingReportingOverflow(
            clock_gettime_nsec_np(clockid_t(CLOCK_BOOTTIME)) / 1_000)
        guard !overflow, !overflow2 else { return nil }
        return sum
    }

    /// A process's start in microseconds of the epoch: the boot's moment and
    /// the ticks of `stat`, 10 ms apart, the same for the whole boot.
    func startTime(ticks: UInt64) -> UInt64? {
        guard let boot = seconds() else { return nil }
        let (base, overflow) = boot.multipliedReportingOverflow(by: 1_000_000)
        let (since, overflow2) = ticks.multipliedReportingOverflow(by: 1_000_000 / linuxClockTicks)
        let (sum, overflow3) = base.addingReportingOverflow(since)
        guard !overflow, !overflow2, !overflow3 else { return nil }
        return sum
    }
}
#endif

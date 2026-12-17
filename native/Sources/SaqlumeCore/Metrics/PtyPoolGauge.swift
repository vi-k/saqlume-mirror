#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// How many of the machine's pseudo-terminals are taken, out of how many there
/// can be.
///
/// The machine's, not the owner's: on 2026-11-03 617 orphaned `cmux events`
/// held all 511, and no terminal would open anywhere — in Saqlume, in
/// Terminal, in anybody's session. See
/// `docs/records/2026-11-03-orphan-reaper-design.md`.
struct PtyPool: Equatable, Sendable {
    let used: Int
    /// `kern.tty.ptmx_max`. Always above zero: the gauge reports no pool
    /// rather than one nothing could be a share of.
    let limit: Int

    /// The share taken, in percent of the limit.
    var percent: Double { Double(used) / Double(limit) * 100 }
}

/// Reads the pool once a cycle.
///
/// Counts device nodes rather than holders: devfs makes `/dev/ttysNNN` when a
/// pseudo-terminal is handed out and removes it when it is freed (measured
/// 2026-11-03: thirty nodes, five `openpty` — thirty-five, closed — thirty).
/// The nodes see every user's terminals, where the holders the helper may ask
/// about are its own user's only — twenty against thirty on the same machine
/// at the same moment. Listing `/dev` is a few hundred names, nothing to do
/// every five seconds.
///
/// Both readings are injected so that no case counts the terminals of the
/// machine running it.
struct PtyPoolGauge: Sendable {
    typealias ListDevices = @Sendable () throws -> [String]
    typealias CountTaken = @Sendable () throws -> Int
    typealias ReadLimit = @Sendable () -> Int?

    private let countTaken: CountTaken
    private let readLimit: ReadLimit

    /// macOS: the `ttysNNN` nodes of `/dev`.
    init(
        listDevices: @escaping ListDevices = {
            try FileManager.default.contentsOfDirectory(atPath: "/dev")
        },
        readLimit: @escaping ReadLimit = PtyPoolGauge.readKernelLimit
    ) {
        self.init(countTaken: { try listDevices().count(where: Self.isPseudoTerminal) }, readLimit: readLimit)
    }

    init(countTaken: @escaping CountTaken, readLimit: @escaping ReadLimit) {
        self.countTaken = countTaken
        self.readLimit = readLimit
    }

    /// The gauge of the system it runs on.
    static func system() -> PtyPoolGauge {
        #if os(macOS)
        PtyPoolGauge()
        #else
        PtyPoolGauge(countTaken: readLinuxTaken, readLimit: readKernelLimit)
        #endif
    }

    /// `nil` when either half could not be read — nothing to say, which is not
    /// an empty pool.
    func read() -> PtyPool? {
        guard let limit = readLimit(), limit > 0,
              let used = try? countTaken() else { return nil }
        return PtyPool(used: used, limit: limit)
    }

    /// `ttys` and digits, and nothing else. `/dev` also holds `ttysa` to
    /// `ttysf` — old BSD pseudo-terminal names that are there whether or not
    /// anyone holds a terminal — and a prefix alone would count those six as
    /// taken on every machine.
    static func isPseudoTerminal(_ name: String) -> Bool {
        let utf8 = name.utf8
        guard utf8.count > 4, name.hasPrefix("ttys") else { return false }
        return utf8.dropFirst(4).allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
    }

    /// macOS `kern.tty.ptmx_max`; Linux `/proc/sys/kernel/pty/max`.
    @Sendable static func readKernelLimit() -> Int? {
        #if os(macOS)
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.tty.ptmx_max", &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
        #else
        return readLinuxNumber("sys/kernel/pty/max")
        #endif
    }

    #if os(Linux)
    /// Linux counts the terminals handed out itself, for every user:
    /// `/proc/sys/kernel/pty/nr`.
    @Sendable static func readLinuxTaken() throws -> Int {
        guard let taken = readLinuxNumber("sys/kernel/pty/nr") else { throw CocoaError(.fileReadUnknown) }
        return taken
    }

    static func readLinuxNumber(_ relative: String, proc: ProcFileSystem = ProcFileSystem()) -> Int? {
        proc.text(relative).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    #endif
}

#if canImport(Darwin)
import Darwin
#else
import Glibc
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
    typealias ReadLimit = @Sendable () -> Int?

    private let listDevices: ListDevices
    private let readLimit: ReadLimit

    init(
        listDevices: @escaping ListDevices = {
            try FileManager.default.contentsOfDirectory(atPath: "/dev")
        },
        readLimit: @escaping ReadLimit = PtyPoolGauge.readKernelLimit
    ) {
        self.listDevices = listDevices
        self.readLimit = readLimit
    }

    /// `nil` when either half could not be read — nothing to say, which is not
    /// an empty pool.
    func read() -> PtyPool? {
        guard let limit = readLimit(), limit > 0,
              let names = try? listDevices() else { return nil }
        return PtyPool(used: names.count(where: Self.isPseudoTerminal), limit: limit)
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

    @Sendable static func readKernelLimit() -> Int? {
        #if os(macOS)
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.tty.ptmx_max", &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
        #else
        // Linux: /proc/sys/kernel/pty/max and /dev/pts, task 109.
        return nil
        #endif
    }
}

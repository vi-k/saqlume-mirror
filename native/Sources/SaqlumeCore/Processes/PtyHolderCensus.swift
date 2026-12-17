#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The program holding the most pseudo-terminals, among the processes the
/// helper can see.
///
/// A program rather than a process: on 2026-11-03 every one of the 617
/// orphans held one terminal, and «process 97680 holds one» would have named
/// nothing worth stopping. «cmux — 503 terminals in 503 processes» names the
/// leak.
struct PtyHolders: Equatable, Sendable {
    /// The basename the processes run under. Never the arguments, for the
    /// reason `RuleReason.program` says.
    let program: String
    /// Distinct terminals its processes hold between them. A shell and the
    /// command it runs share one, and it is counted once.
    let terminals: Int
    /// How many of its processes hold at least one.
    let processes: Int
}

/// Who holds the pseudo-terminals, asked rarely.
///
/// Expensive where the gauge is cheap: every descriptor of every process of
/// the monitored user is listed and each vnode asked for its path. So the
/// sampling loop asks only while the pool is at or above the rule's
/// «stays open» mark, and the census itself walks at most once a minute,
/// answering from the last walk in between. A leak that has filled most of
/// the pool does not change its name in a minute.
///
/// Only the monitored user's processes, because `libproc` lists nobody
/// else's descriptors without privileges. The gauge counts everyone's; the
/// census names the biggest holder it can see, and says nothing when it can
/// see none.
struct PtyHolderCensus: Sendable {
    /// The paths of the files a process has open; empty for one that has
    /// gone or that cannot be read.
    typealias OpenFiles = @Sendable (_ pid: Int32) -> [String]

    /// The shortest time between two walks.
    static let interval: TimeInterval = 60

    private let monitoredUID: uid_t
    private let openFiles: OpenFiles
    private let clock: @Sendable () -> TimeInterval
    private var last: (at: TimeInterval, top: PtyHolders?)?

    init(
        monitoredUID: uid_t = getuid(),
        openFiles: @escaping OpenFiles,
        clock: @escaping @Sendable () -> TimeInterval
    ) {
        self.monitoredUID = monitoredUID
        self.openFiles = openFiles
        self.clock = clock
    }

    /// The biggest holder among `processes`, walked afresh only when the last
    /// walk is a minute old. A walk that found nobody is remembered as such:
    /// nobody is an answer, and asking again every cycle would cost the same
    /// walk for the same answer.
    mutating func top(of processes: [ProcessSnapshot]) -> PtyHolders? {
        let now = clock()
        if let last, now - last.at < Self.interval { return last.top }
        let top = Self.top(
            of: processes.filter { $0.identity.uid == monitoredUID },
            openFiles: openFiles
        )
        last = (now, top)
        return top
    }

    /// One walk. Ties go to the program with more processes, then to the name
    /// that sorts first, so the same machine names the same program twice.
    static func top(of processes: [ProcessSnapshot], openFiles: OpenFiles) -> PtyHolders? {
        var terminals: [String: Set<String>] = [:]
        var holders: [String: Int] = [:]
        for process in processes {
            let held = Set(openFiles(process.identity.pid).filter(isPseudoTerminalPath))
            guard !held.isEmpty else { continue }
            terminals[process.basename, default: []].formUnion(held)
            holders[process.basename, default: 0] += 1
        }
        let groups = terminals.map { program, held in
            PtyHolders(program: program, terminals: held.count, processes: holders[program] ?? 0)
        }
        return groups.min { left, right in
            if left.terminals != right.terminals { return left.terminals > right.terminals }
            if left.processes != right.processes { return left.processes > right.processes }
            return left.program < right.program
        }
    }

    /// The same names the gauge counts, under `/dev/`: macOS's
    /// `/dev/ttysNNN`, Linux's `/dev/pts/N`.
    static func isPseudoTerminalPath(_ path: String) -> Bool {
        if path.hasPrefix("/dev/pts/") {
            let number = path.utf8.dropFirst("/dev/pts/".utf8.count)
            return !number.isEmpty && number.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
        }
        guard path.hasPrefix("/dev/") else { return false }
        return PtyPoolGauge.isPseudoTerminal(String(path.dropFirst("/dev/".count)))
    }
}

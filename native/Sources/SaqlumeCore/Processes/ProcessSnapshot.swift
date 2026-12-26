#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Decoded, never encoded: the conformance exists so the process-tree fixtures can
/// be read. A hand-written encoder alongside it had no caller and no case, and would
/// have gone quietly out of step with the type at the first new field.
struct ProcessSnapshot: Decodable, Equatable, Sendable {
    let identity: ProcessIdentity
    let parentPID: Int32
    let resolvedExecutablePath: String?
    let cwd: String?
    let cpuPercent: MachineCPUShare
    let residentBytes: UInt64
    let basename: String

    /// The controlling terminal, as `ps` names it, and nothing without one.
    let tty: String?

    /// The leader of the session `tty` belongs to: the process the terminal
    /// was opened with. A terminal closed is the next one's by the same name,
    /// and the leader tells the two apart (task 528).
    let ttyLeader: Int32?

    /// Stopped by a signal — Ctrl+Z in its terminal, or `kill -STOP`.
    let stopped: Bool

    /// The process group, and nothing where the scan did not say. Kept by an
    /// adopted process (`ProcessAdopters`), so it names the command an orphan came out of
    /// after its parent is gone (`DescendantMembership.claimStrays`).
    let processGroupID: Int32?

    init(
        identity: ProcessIdentity,
        parentPID: Int32,
        resolvedExecutablePath: String?,
        cwd: String?,
        cpuPercent: MachineCPUShare,
        residentBytes: UInt64,
        basename: String,
        tty: String? = nil,
        ttyLeader: Int32? = nil,
        stopped: Bool = false,
        processGroupID: Int32? = nil
    ) {
        self.identity = identity
        self.parentPID = parentPID
        self.resolvedExecutablePath = resolvedExecutablePath
        self.cwd = cwd
        self.cpuPercent = cpuPercent
        self.residentBytes = residentBytes
        self.basename = basename
        self.tty = tty
        self.ttyLeader = ttyLeader
        self.stopped = stopped
        self.processGroupID = processGroupID
    }

    private enum CodingKeys: String, CodingKey {
        case pid
        case parentPID = "ppid"
        case startTime
        case uid
        case resolvedExecutablePath
        case cwd
        case cpuPercent
        case residentBytes
        case basename
        case tty
        case ttyLeader
        case stopped
        case processGroupID = "pgid"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identity = ProcessIdentity(
            pid: try container.decode(Int32.self, forKey: .pid),
            startTime: try container.decode(UInt64.self, forKey: .startTime),
            uid: try container.decode(uid_t.self, forKey: .uid)
        )
        parentPID = try container.decode(Int32.self, forKey: .parentPID)
        resolvedExecutablePath = try container.decodeIfPresent(
            String.self,
            forKey: .resolvedExecutablePath
        )
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        cpuPercent = try container.decode(MachineCPUShare.self, forKey: .cpuPercent)
        residentBytes = try container.decode(UInt64.self, forKey: .residentBytes)
        basename = try container.decode(String.self, forKey: .basename)
        // Fixtures written before the field simply have none.
        tty = try container.decodeIfPresent(String.self, forKey: .tty)
        ttyLeader = try container.decodeIfPresent(Int32.self, forKey: .ttyLeader)
        stopped = try container.decodeIfPresent(Bool.self, forKey: .stopped) ?? false
        processGroupID = try container.decodeIfPresent(Int32.self, forKey: .processGroupID)
    }
}

protocol ProcessProviding: Sendable {
    func snapshot() throws -> [ProcessSnapshot]

    /// The core count the shares in `snapshot()` were normalised against. It travels
    /// with the provider so nothing has to guess the base a share came from, and so
    /// a consumer that wants fully busy cores converts back with the same number.
    var processorCount: Int { get }
}

extension ProcessProviding {
    var processorCount: Int { ProcessInfo.processInfo.activeProcessorCount }
}

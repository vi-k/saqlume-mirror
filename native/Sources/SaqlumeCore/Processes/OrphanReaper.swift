#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Stops the `cmux events` a Saqlume window left behind.
///
/// The window subscribes to cmux with `cmux events --reconnect`, a child that
/// never ends by itself. A window that crashes or is killed with `kill -9`
/// leaves it to launchd, and there it holds a pseudo-terminal for good: on
/// 2026-11-03 617 of them held all of the machine's 511
/// (`docs/records/2026-11-03-cmux-orphans-report.md`). See
/// `docs/records/2026-11-03-orphan-reaper-design.md`.
///
/// Cheap for everything else: only a process of the monitored user, parented
/// to launchd and named `cmux` has its arguments read, and each such process
/// is read once for as long as it lives.
struct OrphanReaper: Sendable {
    /// Who holds a pid now. Asked just before every signal, because the
    /// snapshot and the arguments were read a moment ago, and a pid freed in
    /// that moment may already belong to something else.
    typealias CurrentIdentity = @Sendable (_ pid: Int32) -> ProcessIdentity?

    /// How long an orphan has after `SIGTERM` before it gets `SIGKILL`.
    static let killDelay: TimeInterval = 30

    static let journalEvent = "runtime.orphan.stopped"

    private let monitoredUID: uid_t
    private let arguments: any EphemeralArgumentReading
    private let signals: any StopSignalSending
    private let clock: @Sendable () -> TimeInterval
    private let currentIdentity: CurrentIdentity

    /// The orphans already signalled, by what was last sent and when.
    private var signalled: [ProcessIdentity: Signalled] = [:]

    /// Candidates whose arguments said they are not orphans. Arguments do not
    /// change after `exec`, so cmux itself — an application launchd starts,
    /// with launchd for a parent — is read once rather than every pass.
    private var spared: Set<ProcessIdentity> = []

    private enum Signalled {
        case terminated(at: TimeInterval, window: OrphanWindow)
        case killed
    }

    /// The window that left an orphan, as far as the journal is told.
    enum OrphanWindow: Equatable, Sendable {
        /// The pid the marker carries.
        case pid(Int32)
        /// A marker whose value is not a pid.
        case unreadable
        /// A build before the marker: `CMUX_QUIET=1` alone and `--reconnect`.
        case legacy

        var journalValue: DiagnosticLogValue {
            switch self {
            case let .pid(pid): .number(Double(pid))
            case .unreadable: .string("unreadable")
            case .legacy: .string("legacy")
            }
        }
    }

    init(
        monitoredUID: uid_t = getuid(),
        arguments: any EphemeralArgumentReading,
        signals: any StopSignalSending,
        clock: @escaping @Sendable () -> TimeInterval,
        currentIdentity: @escaping CurrentIdentity = { pid in
            (try? SystemServices.libprocSystem().processMetadata(pid: pid))?.identity
        }
    ) {
        self.monitoredUID = monitoredUID
        self.arguments = arguments
        self.signals = signals
        self.clock = clock
        self.currentIdentity = currentIdentity
    }

    /// How many processes the reaper remembers, signalled or spared. Only for
    /// the case that says it forgets what is gone.
    var rememberedCount: Int { signalled.count + spared.count }

    /// One pass over a snapshot of the processes. Each signal sent is one line
    /// in `journal`.
    mutating func reap(_ processes: [ProcessSnapshot], journal: DiagnosticsLogger?) {
        let candidates = processes.filter {
            $0.identity.uid == monitoredUID && $0.parentPID == 1 && $0.basename == "cmux"
        }
        let present = Set(candidates.map(\.identity))
        // A process that is gone is gone for good: its pid comes back with
        // another start time, which is another identity.
        signalled = signalled.filter { present.contains($0.key) }
        spared.formIntersection(present)

        for candidate in candidates {
            let identity = candidate.identity
            switch signalled[identity] {
            case .killed:
                continue
            case let .terminated(at, window):
                guard clock() - at >= Self.killDelay else { continue }
                if send(.kill, to: identity, window: window, journal: journal) {
                    signalled[identity] = .killed
                }
            case nil:
                guard !spared.contains(identity) else { continue }
                guard let read = try? arguments.arguments(of: identity),
                      read.invocation != nil else {
                    // Unreadable, which is what a process on its way out
                    // looks like. Asked again next pass, not spared.
                    continue
                }
                guard let window = Self.window(ofOrphan: read) else {
                    spared.insert(identity)
                    continue
                }
                if send(.terminate, to: identity, window: window, journal: journal) {
                    signalled[identity] = .terminated(at: clock(), window: window)
                }
            }
        }
    }

    /// What the journal says of the window that left this orphan — its pid
    /// from the marker, `legacy` for a build before the marker — or nothing
    /// when the process is not one.
    ///
    /// The parent being launchd is what says the window has gone; the live
    /// window is the parent of its own child. The marker only says the child
    /// is the window's.
    static func window(ofOrphan arguments: EphemeralArguments) -> OrphanWindow? {
        guard arguments.first == "events" else { return nil }
        switch arguments.windowMark {
        case let .marked(windowPID):
            return windowPID.map(OrphanWindow.pid) ?? .unreadable
        case .quietOnly:
            return arguments.namesReconnect ? .legacy : nil
        case .none:
            return nil
        }
    }

    /// Sends one signal to the process if it is still the one the snapshot
    /// saw, and writes the line. Whether it is worth remembering: a process
    /// that turned out to be gone, or someone else, is not.
    private func send(
        _ signal: StopSignal,
        to identity: ProcessIdentity,
        window: OrphanWindow,
        journal: DiagnosticsLogger?
    ) -> Bool {
        guard currentIdentity(identity.pid) == identity else { return false }
        let outcome = signals.send(signal, to: .process(identity))
        guard outcome != .alreadyExited, outcome != .invalidTarget else { return false }
        try? journal?.log(
            level: .warning,
            event: Self.journalEvent,
            fields: [
                "component": .string("orphans"),
                "pid": .number(Double(identity.pid)),
                "start_time": .number(Double(identity.startTime)),
                "window_pid": window.journalValue,
                "signal": .string(Self.name(of: signal)),
                "status": .string(outcome.rawValue),
            ]
        )
        return true
    }

    private static func name(of signal: StopSignal) -> String {
        switch signal {
        case .interrupt: "SIGINT"
        case .terminate: "SIGTERM"
        case .kill: "SIGKILL"
        }
    }
}

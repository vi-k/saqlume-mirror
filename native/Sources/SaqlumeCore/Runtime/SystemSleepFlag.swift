import Foundation

/// Reading the machine-wide sleep-disable flag.
///
/// Its own seam because the halves are unlike: the read is a registry property
/// anyone may look at, the write is the one command the owner granted.
protocol SleepDisabledReading: Sendable {
    /// `nil` only when `IOPMrootDomain` could not be reached at all. Unknown is
    /// never reported as «not disabled»: a hold nobody can confirm is fragile,
    /// and saying otherwise is how a Mac cooks in a bag.
    func isDisabled() -> Bool?
}

/// Writing it, through the one command the owner granted.
protocol SleepDisableWriting: Sendable {
    /// Whether the grant is in place, asked without changing anything.
    func isGranted() -> Bool
    /// `started` hears the pid of the process writing, as soon as it runs.
    ///
    /// Throws `commandTimedOut` when the command outgrows its limit. It is
    /// not over then: it is left running, and `ended` is called once, from
    /// another thread, when it ends. Never called on any other outcome.
    func write(
        disabled: Bool,
        started: (Int32) -> Void,
        ended: @escaping @Sendable (LateSleepWrite) -> Void
    ) throws
}

/// How a write that outgrew its limit ended.
enum LateSleepWrite: Equatable, Sendable {
    case landed
    case refused
    /// It could not be told: whatever it wrote may still come.
    case unknown
}

enum SystemSleepFlagError: Error, Equatable, Sendable {
    /// No privileged grant on this machine. Not a breakage: the lid is still
    /// held by the kernel bit, exactly as it was before the grant existed.
    case notGranted
    case commandFailed(Int32)
    case commandRejected(String)
    /// The command outgrew its limit and is not over: it runs on, and how it
    /// ends is known only when it does.
    case commandTimedOut
    /// An earlier write is still running, so this one was not made: one
    /// write at a time, and the running one decides where the flag lands.
    case writeInFlight
    /// The command said yes and the kernel did not move.
    case readbackDisagrees
    case unreadable
    /// The marker could not be written, so the flag must not go up: a flag we
    /// could not claim is a flag we could never put down.
    case markerUnwritable
}

extension SystemSleepFlagError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .notGranted:
            "saqlume has no privileged grant for holding a closed lid."
        case let .commandFailed(status):
            "The privileged sleep command failed (status \(status))."
        case let .commandRejected(message):
            "The privileged sleep command refused: \(message)"
        case .commandTimedOut:
            "The privileged sleep command did not answer in time."
        case .writeInFlight:
            "An earlier privileged sleep command is still running."
        case .readbackDisagrees:
            "The privileged sleep command reported success the kernel does not show."
        case .unreadable:
            "Machine-wide sleep state could not be read."
        case .markerUnwritable:
            "The closed-lid hold could not record that the machine-wide flag is saqlume's."
        }
    }
}

/// The privileged half of the lid hold, as the controller sees it.
///
/// Mirrors `ClamshellHolding` and for the same reason: neither the real kernel
/// nor a real `sudo` takes any part in the tests. Two more methods than that
/// one, because this flag is shared with the whole machine and the controller
/// has to be able to ask whose it is.
protocol SystemSleepDisabling: Sendable {
    func raise() throws
    func lower() throws
    /// Whether the flag stands, whoever raised it. `nil` when unreadable.
    func isRaised() -> Bool?
    /// Whether the standing flag is ours to lower.
    func isOurs() -> Bool
}

/// The half of the lid hold `powerd` cannot wipe.
///
/// What it owns is one machine-wide flag with no reference count, which outlives
/// the process that raised it and the reboot after that — measured 2026-09-19,
/// see `docs/records/2026-09-19-what-root-buys-for-the-lid-report.md`. Three
/// rules follow, and all three are about not doing harm rather than about
/// holding:
///
/// - a marker file beside the socket is claimed before the flag goes up, so a
///   helper killed mid-write still knows the flag may be its own;
/// - nothing without that marker is ever lowered: a flag someone else raised is
///   someone else's business;
/// - every write is confirmed by a read, because a command that exits zero
///   without the kernel moving would leave an imaginary hold on the screen.
///
/// The marker says the standing flag *may* be ours, and it is put away as soon
/// as nothing of ours can raise the flag any more: a write the command refused,
/// or a flag found down already. Kept past that, it would claim the next flag
/// raised by anybody — the owner's own `pmset`, or another app's — and the
/// first release would lower it (`tool/sleep_model/`, world `stale_marker`).
///
/// A write that outgrows its limit is not given up on but left to finish
/// (`PmsetSleepDisableCommand`), and until it ends it alone decides where the
/// flag lands: nothing else is written, the marker is not touched, and a
/// raise or a lowering asked for meanwhile throws `writeInFlight` — the hold
/// is fragile, the lowering owed. When it ends, the marker goes if the flag
/// is left without our one under it, a raise refused or a lowering that went
/// through, as after the same answer in time. Given up on, such a write
/// landed after a release had taken the marker away (worlds `hung_write` and
/// `hung_write_old`).
///
/// Such a write may outlive the helper too, and the next one would know
/// nothing of it (world `hung_gone`). So every write leaves a trace beside
/// the marker while it runs: the pid of the process writing and when that
/// process started. The next helper that finds the process alive treats the
/// write as running, just as the helper that started it did, and once the
/// process is gone reads the flag as it finds it. How the write ended it
/// never learns, and that leaves one window (world `hung_trace_others`): a
/// lowering that went through, the owner's own flag raised before its
/// process ended, and the marker taking that flag for ours.
///
/// Who may hold it at all is decided outside: only the account's own
/// installation is handed one of these. See `HelperInstallation`.
///
/// Called only by `SleepController`, under its lock. The end of a write that
/// outgrew its limit comes from the thread that waited for it, and `lock`
/// keeps it apart from them.
final class SystemSleepFlag: SystemSleepDisabling, @unchecked Sendable {
    private enum Write {
        case raising
        case lowering
    }

    private let reader: any SleepDisabledReading
    private let writer: any SleepDisableWriting
    private let marker: URL
    private let trace: URL
    private let processes: any ProcessStartReading
    private let files: FileManager
    private let lock = NSLock()
    /// The write under way: set before the command starts, so that an end
    /// reported before `write` has even returned finds it, and cleared when
    /// the command ends, in time or late.
    private var running: Write?
    /// A raise said yes without the kernel moving, or ended late in a way
    /// that could not be told, and has not been followed by one that went
    /// through. Its write may still land, and until then the marker stays
    /// whatever the flag reads now: a flag of ours with no marker is a Mac
    /// nobody may put to sleep, and that is worse than lowering somebody
    /// else's.
    private var writeMayLand = false

    /// What the trace says: the process writing, by its pid and its start.
    private struct WriteTrace: Codable {
        let pid: Int32
        let started: ProcessStart
    }

    init(
        reader: any SleepDisabledReading,
        writer: any SleepDisableWriting,
        marker: URL,
        trace: URL,
        processes: any ProcessStartReading = SystemServices.processStarts(),
        files: FileManager = .default
    ) {
        self.reader = reader
        self.writer = writer
        self.marker = marker
        self.trace = trace
        self.processes = processes
        self.files = files
    }

    func isRaised() -> Bool? { reader.isDisabled() }

    func isOurs() -> Bool { files.fileExists(atPath: marker.path) }

    func raise() throws {
        // First of all: a flag standing while a lowering of ours runs is no
        // hold, and one lying while a raise runs may yet go up.
        guard lock.withLock({ running == nil && !inheritedWriteRuns() }) else {
            throw SystemSleepFlagError.writeInFlight
        }
        guard writer.isGranted() else { throw SystemSleepFlagError.notGranted }
        guard let standing = reader.isDisabled() else {
            throw SystemSleepFlagError.unreadable
        }
        // Already up — ours to keep, or someone else's to leave alone. Either
        // way the lid is held firmly and there is nothing to write. This is also
        // the ordinary path: the decision asks for the hold every cycle.
        guard !standing else { return }
        // Claimed before the write, and the write is abandoned if the claim did
        // not stick: raising a flag we cannot record as ours would leave the
        // machine awake with nobody left who is allowed to put it down.
        claimMarker()
        guard isOurs() else { throw SystemSleepFlagError.markerUnwritable }
        do {
            try write(.raising)
        } catch SystemSleepFlagError.commandTimedOut {
            throw SystemSleepFlagError.commandTimedOut
        } catch {
            // Refused, and over: the flag lay down before this write and
            // nothing of ours is left to raise it — unless an earlier raise
            // still may (`writeMayLand`).
            if !lock.withLock({ writeMayLand }) { releaseMarker() }
            throw error
        }
        guard reader.isDisabled() == true else {
            lock.withLock { writeMayLand = true }
            throw SystemSleepFlagError.readbackDisagrees
        }
        lock.withLock { writeMayLand = false }
    }

    func lower() throws {
        // Both at once: the end of a write running puts the marker in order
        // and clears `running` in one step, and a marker read before that end
        // with `running` read after it would lower the owner's flag.
        let (ours, busy) = lock.withLock {
            (isOurs(), running != nil || inheritedWriteRuns())
        }
        // Never lower what we did not raise. With a machine-wide flag that is
        // the 2026-09-09 mistake one size larger: there it was our own bit, here
        // it would be somebody else's hold.
        guard ours else { return }
        // Owed, not dropped: the controller asks again, and by then the write
        // running has ended and said whether the flag is ours — or, if the
        // run before started it, its process is gone and the flag says.
        guard !busy else { throw SystemSleepFlagError.writeInFlight }
        // Down already, with no write of ours on its way: there is nothing to
        // write, and the grant is not needed to put the marker away. The owner
        // may have taken the grant back and lowered the flag by hand.
        if !lock.withLock({ writeMayLand }), reader.isDisabled() == false {
            releaseMarker()
            return
        }
        guard writer.isGranted() else { throw SystemSleepFlagError.notGranted }
        try write(.lowering)
        guard reader.isDisabled() == false else {
            throw SystemSleepFlagError.readbackDisagrees
        }
        releaseMarker()
    }

    /// One write, through the command. One that outgrows its limit stays
    /// `running` past this call, and `ended` takes it from there.
    private func write(_ write: Write) throws {
        lock.withLock { running = write }
        do {
            try writer.write(
                disabled: write == .raising,
                started: { [self] pid in leaveTrace(of: pid) }
            ) { [self] how in
                ended(write, how)
            }
        } catch SystemSleepFlagError.commandTimedOut {
            throw SystemSleepFlagError.commandTimedOut
        } catch {
            lock.withLock {
                running = nil
                eraseTrace()
            }
            throw error
        }
        lock.withLock {
            running = nil
            eraseTrace()
        }
    }

    /// Called as the process writing starts, before anything can end it.
    /// Without its start the pid alone could name somebody else's process
    /// by the time the next helper looks, and a write waited for that never
    /// ends is a hold never firm again: no trace is left then, as before
    /// there were any.
    private func leaveTrace(of pid: Int32) {
        guard let started = processes.startTime(of: pid),
              let data = try? JSONEncoder().encode(
                  WriteTrace(pid: pid, started: started)
              )
        else { return }
        try? data.write(to: trace, options: .atomic)
    }

    /// Whether a write the run before left behind is still running: its
    /// trace names a process that is still the one that started it. A trace
    /// of a process gone, or one that cannot be read, is put away. Called
    /// under `lock`, and only when no write of this run's own is running:
    /// then the trace is that write's.
    private func inheritedWriteRuns() -> Bool {
        guard running == nil,
              let data = files.contents(atPath: trace.path)
        else { return false }
        if let left = try? JSONDecoder().decode(WriteTrace.self, from: data),
           processes.startTime(of: left.pid) == left.started {
            return true
        }
        eraseTrace()
        return false
    }

    private func eraseTrace() {
        try? files.removeItem(at: trace)
    }

    /// The end of a write that outgrew its limit. The marker goes when the
    /// flag is left without our one under it — the raise refused, the
    /// lowering gone through — unless an earlier raise may still land. The
    /// owner may have raised a flag of their own meanwhile, and the marker
    /// kept would claim it.
    private func ended(_ write: Write, _ how: LateSleepWrite) {
        lock.withLock {
            switch (write, how) {
            case (.raising, .refused), (.lowering, .landed):
                if !writeMayLand { releaseMarker() }
            case (.raising, .unknown):
                writeMayLand = true
            case (.raising, .landed), (.lowering, .refused),
                 (.lowering, .unknown):
                break
            }
            running = nil
            eraseTrace()
        }
    }

    private func claimMarker() {
        guard !isOurs() else { return }
        try? files.createDirectory(
            at: marker.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        files.createFile(atPath: marker.path, contents: Data())
    }

    private func releaseMarker() {
        try? files.removeItem(at: marker)
    }
}

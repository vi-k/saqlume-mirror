#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Dispatch
import Foundation
#if canImport(os)
import os
#endif

/// Notices the helper standing still, and has its threads sampled while it
/// still stands.
///
/// On 2026-11-18 from 13:48 to 13:50 the helper answered no route — the
/// window waited thirty seconds three times over, an agent's MCP server took
/// the silence for «outside» — while its own network requests went on. What
/// held it could not be told afterwards: nobody had sampled its threads, and
/// the log does not say. This is the sample taken at the moment, so that the
/// next stall names its cause.
///
/// A thread of its own, outside the cooperative pool, knocks every
/// `interval` with `probe` — a call into the helper's actor — and waits
/// `patience` for it to come back. A probe that does not is a stall, whether
/// the actor is held or the pool has no thread left to run it on; `sample`
/// is then called, at most once in `rest`, and two lines go to the log: the
/// stall with what the sample said, and how long it lasted once the probe
/// comes back.
public final class HelperStallWatch: @unchecked Sendable {
    public struct Timing: Sendable {
        public var interval: TimeInterval
        public var patience: TimeInterval
        public var rest: TimeInterval

        /// Twenty seconds: a route the window waits thirty for has used two
        /// thirds of them, and nothing the actor does on its own takes that
        /// long. One sample in ten minutes: a stall that comes back sooner is
        /// the same stall.
        public static let standard = Timing(interval: 5, patience: 20, rest: 600)

        public init(interval: TimeInterval, patience: TimeInterval, rest: TimeInterval) {
            self.interval = interval
            self.patience = patience
            self.rest = rest
        }
    }

    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "helper")

    private let probe: @Sendable () async -> Void
    private let sample: @Sendable () -> String
    private let timing: Timing
    private let note: @Sendable (String) -> Void
    private let stopping = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var stopped = false
    private var finished: DispatchSemaphore?

    /// `sample` takes the sample and says in a few words what became of it;
    /// `note` is where the two lines go, the system log unless a case listens.
    public init(
        timing: Timing = .standard,
        probe: @escaping @Sendable () async -> Void,
        sample: @escaping @Sendable () -> String,
        note: (@Sendable (String) -> Void)? = nil
    ) {
        self.timing = timing
        self.probe = probe
        self.sample = sample
        self.note = note ?? { line in Self.log.error("\(line, privacy: .public)") }
    }

    public func start() {
        let done = DispatchSemaphore(value: 0)
        lock.withLock { finished = done }
        let thread = Thread { [self] in
            watch()
            done.signal()
        }
        thread.name = "com.saqlume.helper.stall-watch"
        thread.start()
    }

    /// Returns once the thread is gone, or at once for a watch never started.
    /// A probe still out is left to finish on its own.
    public func stop() {
        let done: DispatchSemaphore? = lock.withLock {
            stopped = true
            return finished
        }
        stopping.signal()
        done?.wait()
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func watch() {
        var lastSample: TimeInterval?
        while !isStopped {
            if stopping.wait(timeout: .now() + timing.interval) == .success { return }
            let answered = DispatchSemaphore(value: 0)
            let started = ProcessInfo.processInfo.systemUptime
            let probe = probe
            Task.detached {
                await probe()
                answered.signal()
            }
            switch waitFor(answered, upTo: timing.patience) {
            case .answered: continue
            case .stopped: return
            case .silent: break
            }
            let said: String
            if let last = lastSample, started - last < timing.rest {
                said = "not sampled again: the last sample is \(Int(started - last)) s old"
            } else {
                lastSample = started
                said = sample()
            }
            note("the helper did not answer its own probe in \(Int(timing.patience)) s; \(said)")
            guard waitFor(answered, upTo: .infinity) == .answered else { return }
            let lasted = Int((ProcessInfo.processInfo.systemUptime - started).rounded())
            note("the helper answered its probe again after \(lasted) s")
        }
    }

    private enum Wait { case answered, silent, stopped }

    /// Waits for the probe up to `limit`, a second at a time so that `stop`
    /// is not kept waiting behind a stall.
    private func waitFor(_ answered: DispatchSemaphore, upTo limit: TimeInterval) -> Wait {
        let end = ProcessInfo.processInfo.systemUptime + limit
        while true {
            if isStopped { return .stopped }
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return .silent }
            if answered.wait(timeout: .now() + min(left, 1)) == .success { return .answered }
        }
    }
}

/// `/usr/bin/sample` of one process into a folder of its own, the newest
/// `keep` kept.
///
/// The hardened runtime of a release build does not stand in the way: a
/// process signed with it and no entitlements, started by launchd, sampled
/// itself with full stacks on macOS 26.6, signed ad hoc and with an Apple
/// Development identity alike. Should `sample` refuse all the same, what it
/// said is the answer, so the log tells the stall and why there is no sample
/// beside it.
public struct ThreadSampler: Sendable {
    public let directory: URL
    public let keep: Int
    public let seconds: Int
    private let executable: URL
    private let now: @Sendable () -> Date

    public init(
        directory: URL,
        keep: Int = 5,
        seconds: Int = 3,
        executable: URL = URL(fileURLWithPath: "/usr/bin/sample"),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.directory = directory
        self.keep = keep
        self.seconds = seconds
        self.executable = executable
        self.now = now
    }

    static let suffix = "-helper-stall.txt"

    /// Samples `pid` and says where the sample went, or why there is none.
    public func sample(pid: pid_t) -> String {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            return "no sample: the folder could not be made (\(error.localizedDescription))"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let name = formatter.string(from: now()) + Self.suffix
        let file = directory.appendingPathComponent(name)
        // Sampling takes `seconds`, and reading the symbols afterwards takes
        // as long again on a loaded machine; a minute is far past both.
        let command = BoundedCommand(executable: executable, timeout: TimeInterval(seconds) + 60)
        let outcome: CommandOutcome
        do {
            outcome = try command.run(["\(pid)", "\(seconds)", "-mayDie", "-file", file.path])
        } catch {
            return "no sample: sample did not finish (\(error))"
        }
        guard outcome.exitStatus == 0, FileManager.default.fileExists(atPath: file.path) else {
            let said = outcome.standardError.isEmpty ? "" : ": \(outcome.standardError.prefix(200))"
            return "no sample: sample exited \(outcome.exitStatus)\(said)"
        }
        prune()
        return "threads sampled to \(directory.lastPathComponent)/\(name)"
    }

    /// The oldest samples past `keep`, by the time their names begin with.
    func prune() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return
        }
        let samples = names.filter { $0.hasSuffix(Self.suffix) }.sorted()
        for name in samples.dropLast(keep) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}

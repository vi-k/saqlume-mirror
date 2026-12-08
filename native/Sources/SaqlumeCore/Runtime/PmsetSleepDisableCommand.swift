import Foundation

/// Writes the machine-wide sleep-disable flag through the one command the owner
/// granted, and answers whether that grant is there at all.
///
/// `sudo -n`, always: a LaunchAgent has no terminal, and without `-n` a missing
/// grant would hang on a password prompt nobody can answer instead of failing in
/// milliseconds. The arguments are spelled out in full to match the grant
/// exactly — see `scripts/install-lid-grant.sh`, which allows these two
/// invocations of `pmset` and no other.
struct PmsetSleepDisableCommand: SleepDisableWriting {
    private static let pmset = "/usr/bin/pmset"
    private let command: BoundedCommand

    init(
        sudo: URL = URL(fileURLWithPath: "/usr/bin/sudo"),
        timeout: TimeInterval = 5
    ) {
        command = BoundedCommand(executable: sudo, timeout: timeout)
    }

    /// Asked without changing anything: `-l <command>` answers whether that
    /// command would be allowed and runs nothing. Measured 2026-09-19 with no
    /// grant in place — exit 1, «a password is required», no prompt and no wait.
    func isGranted() -> Bool {
        let outcome = try? command.run(["-n", "-l", Self.pmset, "-a", "disablesleep", "1"])
        return outcome?.exitStatus == 0
    }

    /// Past its limit the command is left to finish rather than killed: with
    /// `session required pam_permit.so` in `/etc/pam.d/sudo`, as macOS ships
    /// it, `sudo` runs `pmset` as a child and waits for it (measured
    /// 2026-12-02, sudo 1.9.17p2), so a kill would stop `sudo` alone and
    /// leave `pmset` free to write when nobody was waiting for it. `sudo`
    /// ends only after `pmset`, and with its status.
    ///
    /// The pid `started` hears is `sudo`'s, for the same reason: it lives
    /// as long as the write does.
    func write(
        disabled: Bool,
        started: (Int32) -> Void,
        ended: @escaping @Sendable (LateSleepWrite) -> Void
    ) throws {
        let outcome: CommandOutcome
        do {
            outcome = try command.run(
                ["-n", Self.pmset, "-a", "disablesleep", disabled ? "1" : "0"],
                spawned: started,
                late: { ended(Self.lateWrite($0)) }
            )
        } catch BoundedCommandError.timedOut {
            throw SystemSleepFlagError.commandTimedOut
        } catch {
            throw SystemSleepFlagError.commandFailed(-1)
        }
        guard outcome.exitStatus == 0 else {
            guard outcome.standardError.isEmpty else {
                throw SystemSleepFlagError.commandRejected(outcome.standardError)
            }
            throw SystemSleepFlagError.commandFailed(outcome.exitStatus)
        }
    }

    /// A status `sudo` exited with is `pmset`'s, or its own refusal before
    /// `pmset` ran. Killed by a signal, it says nothing of `pmset`: `sudo`
    /// passes a signal on, and `pmset` may be anywhere in its write.
    static func lateWrite(_ outcome: CommandOutcome?) -> LateSleepWrite {
        guard let outcome else { return .unknown }
        switch outcome.exitStatus {
        case 0: return .landed
        case 1..<128: return .refused
        default: return .unknown
        }
    }
}

/// The grant asked once and then known.
///
/// Asking is `sudo -n -l`, a child process of up to five seconds, and the
/// lid's flag asks on every raise — twice a cycle, under the sleep
/// controller's lock, on the helper's actor: 0.29 s in fifteen on 2026-11-18
/// while every route of the window waited. The grant is a file the owner
/// installs by hand (`scripts/install-lid-grant.sh`), so it changes seldom:
/// the first question waits for the answer, and after that the answer known
/// is given at once and, once it is `freshFor` old, asked again [aside].
/// A grant installed or taken away shows within a minute and a cycle.
final class RememberedSleepGrant: SleepDisableWriting, @unchecked Sendable {
    static let freshFor: TimeInterval = 60

    typealias Aside = @Sendable (@escaping @Sendable () -> Void) -> Void

    private let inner: any SleepDisableWriting
    private let now: @Sendable () -> Date
    private let aside: Aside
    private let lock = NSLock()
    private var known: (granted: Bool, at: Date)?
    private var asking = false

    init(
        asking inner: any SleepDisableWriting,
        now: @escaping @Sendable () -> Date = Date.init,
        aside: @escaping Aside = { DispatchQueue.global(qos: .utility).async(execute: $0) }
    ) {
        self.inner = inner
        self.now = now
        self.aside = aside
    }

    func isGranted() -> Bool {
        let (answer, askAside): (Bool?, Bool) = lock.withLock {
            guard let known else { return (nil, false) }
            guard now().timeIntervalSince(known.at) >= Self.freshFor, !asking else {
                return (known.granted, false)
            }
            asking = true
            return (known.granted, true)
        }
        if askAside {
            aside { [self] in
                let granted = inner.isGranted()
                let at = now()
                lock.withLock {
                    known = (granted, at)
                    asking = false
                }
            }
        }
        if let answer { return answer }
        let granted = inner.isGranted()
        let at = now()
        lock.withLock { known = (granted, at) }
        return granted
    }

    /// A failed write may be the grant gone: the next question asks.
    func write(
        disabled: Bool,
        started: (Int32) -> Void,
        ended: @escaping @Sendable (LateSleepWrite) -> Void
    ) throws {
        do {
            try inner.write(disabled: disabled, started: started, ended: ended)
        } catch {
            lock.withLock { known = nil }
            throw error
        }
    }
}

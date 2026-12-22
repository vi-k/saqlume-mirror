import Foundation

/// The facts `Presence.decide` is made from, read once a sampling cycle.
protocol PresenceFactsReading: Sendable {
    /// - Parameter onWallPower: what the battery said this cycle; a change of
    ///   power source asks `pmset` again, because the profile in use changed.
    func read(onWallPower: Bool?) -> PresenceFacts
}

/// The display sleep of the profile in use, as `pmset -g` prints it.
enum PmsetDisplaySleep {
    /// Seconds, or `nil` for «never» (`0`), a missing line or one that does
    /// not read.
    static func seconds(from output: String) -> Double? {
        for line in output.split(separator: "\n") {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.first == "displaysleep", words.count >= 2,
                let minutes = Int(words[1])
            else { continue }
            return minutes > 0 ? Double(minutes) * 60 : nil
        }
        return nil
    }
}

/// The system's idle threshold: the shorter of the two that are set.
enum SystemIdleThreshold {
    static func combine(displaySleep: Double?, screenSaver: Double?) -> Double? {
        [displaySleep, screenSaver].compactMap { $0 }.filter { $0 > 0 }.min()
    }
}

/// What the session dictionary (`CGSessionCopyCurrentDictionary`) says.
struct SessionPresence: Equatable {
    static let lockedKey = "CGSSessionScreenIsLocked"
    static let onConsoleKey = "kCGSSessionOnConsoleKey"

    let locked: Bool?
    let onConsole: Bool?

    /// No dictionary — a helper outside the window's session — knows neither.
    /// A dictionary without the lock key is a screen that is not locked.
    init(dictionary: [String: Any]?) {
        guard let dictionary else {
            locked = nil
            onConsole = nil
            return
        }
        locked = dictionary[Self.lockedKey] as? Bool ?? false
        onConsole = dictionary[Self.onConsoleKey] as? Bool
    }
}

/// The reader over the system's calls, each passed in so a case can stand in
/// for it. The live calls are in `SystemPresenceSources.swift`.
///
/// `pmset` is a process, so it is asked once a minute and when the power
/// source changes, not every cycle; the rest are cheap calls.
final class MacPresenceFacts: PresenceFactsReading, @unchecked Sendable {
    static let pmsetInterval: TimeInterval = 60

    private let pmset: @Sendable () -> String?
    private let screenSaverIdle: @Sendable () -> Double?
    private let session: @Sendable () -> [String: Any]?
    private let hidIdle: @Sendable () -> Double?
    private let lidClosed: @Sendable () -> Bool?
    private let externalDisplay: @Sendable () -> Bool?
    private let screensOff: @Sendable () -> Bool?
    private let uptime: @Sendable () -> TimeInterval

    private let lock = NSLock()
    private var displaySleep: Double?
    private var askedAt: TimeInterval?
    private var askedOnWallPower: Bool?

    init(
        pmset: @escaping @Sendable () -> String?,
        screenSaverIdle: @escaping @Sendable () -> Double?,
        session: @escaping @Sendable () -> [String: Any]?,
        hidIdle: @escaping @Sendable () -> Double?,
        lidClosed: @escaping @Sendable () -> Bool?,
        externalDisplay: @escaping @Sendable () -> Bool?,
        screensOff: @escaping @Sendable () -> Bool? = { nil },
        uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.pmset = pmset
        self.screenSaverIdle = screenSaverIdle
        self.session = session
        self.hidIdle = hidIdle
        self.lidClosed = lidClosed
        self.externalDisplay = externalDisplay
        self.screensOff = screensOff
        self.uptime = uptime
    }

    func read(onWallPower: Bool?) -> PresenceFacts {
        let sessionFacts = SessionPresence(dictionary: session())
        let threshold = SystemIdleThreshold.combine(
            displaySleep: displaySleepSeconds(onWallPower: onWallPower),
            screenSaver: screenSaverIdle()
        )
        return PresenceFacts(
            locked: sessionFacts.locked,
            onConsole: sessionFacts.onConsole,
            lidClosed: lidClosed(),
            externalDisplay: externalDisplay(),
            idleSeconds: hidIdle(),
            threshold: threshold,
            screensOff: screensOff()
        )
    }

    private func displaySleepSeconds(onWallPower: Bool?) -> Double? {
        let now = uptime()
        lock.lock()
        let due = askedAt.map { now - $0 >= Self.pmsetInterval } ?? true
        let changed = askedAt != nil && askedOnWallPower != onWallPower
        let cached = displaySleep
        lock.unlock()
        guard due || changed else { return cached }
        let fresh = pmset().flatMap(PmsetDisplaySleep.seconds(from:))
        lock.lock()
        displaySleep = fresh
        askedAt = now
        askedOnWallPower = onWallPower
        lock.unlock()
        return fresh
    }
}

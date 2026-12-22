import Foundation

/// What the system says about the owner and the Mac, read once a sampling
/// cycle. Every field may be unknown, and an unknown fact never sends the
/// owner away: a heavy run started under him is worse than an idle spell
/// missed.
struct PresenceFacts: Equatable, Sendable {
    /// The screen is locked (`CGSSessionScreenIsLocked`).
    let locked: Bool?
    /// The user's session is the one on the console.
    let onConsole: Bool?
    let lidClosed: Bool?
    /// At least one display that is not the built-in one is online.
    let externalDisplay: Bool?
    /// Seconds since the last keyboard, mouse or trackpad input.
    let idleSeconds: Double?
    /// The system's own idle threshold in seconds: the shorter of display
    /// sleep and the screen saver, whichever is set. `nil` is a system that
    /// says «never», or one that would not answer.
    let threshold: Double?
    /// Every connected screen is turned off by the system: Linux's idle
    /// threshold, Plasma's «Turn off screen» (task 397), where no input
    /// time can be read. `nil` on the Mac, and with no screen or one whose
    /// state would not read.
    var screensOff: Bool? = nil
}

/// Why the owner is taken to be away. The order is the order of the rule.
enum PresenceWhy: String, Codable, Equatable, Sendable {
    case locked
    case console
    case lid
    case idle
}

struct PresenceVerdict: Equatable, Sendable {
    let away: Bool
    /// The first reason that holds; `nil` exactly when the owner is here.
    let why: PresenceWhy?
}

/// The presence the helper keeps, with the moment the answer last changed.
struct PresenceReading: Equatable, Sendable {
    let away: Bool
    let why: PresenceWhy?
    let since: Date
}

/// Whether the owner is at the Mac. A pure function of the system's facts,
/// with no threshold of its own: the idle threshold is the one the system
/// gives (`docs/architecture.md`, «Присутствие»). No hysteresis either: the
/// system's threshold is long already, and input below it, or unlocking,
/// brings the owner straight back.
enum Presence {
    static func decide(_ facts: PresenceFacts) -> PresenceVerdict {
        if facts.locked == true {
            return PresenceVerdict(away: true, why: .locked)
        }
        if facts.onConsole == false {
            return PresenceVerdict(away: true, why: .console)
        }
        if facts.lidClosed == true, facts.externalDisplay == false {
            return PresenceVerdict(away: true, why: .lid)
        }
        if facts.screensOff == true {
            return PresenceVerdict(away: true, why: .idle)
        }
        if let threshold = facts.threshold, let idle = facts.idleSeconds, idle >= threshold {
            return PresenceVerdict(away: true, why: .idle)
        }
        return PresenceVerdict(away: false, why: nil)
    }

    /// The next reading: `since` moves only when `away` does.
    static func next(_ facts: PresenceFacts, previous: PresenceReading?, now: Date) -> PresenceReading {
        let verdict = decide(facts)
        let since = previous.flatMap { $0.away == verdict.away ? $0.since : nil } ?? now
        return PresenceReading(away: verdict.away, why: verdict.why, since: since)
    }
}

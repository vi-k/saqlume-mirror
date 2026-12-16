#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct DisplaySleepState: Sendable {
    let isBuiltIn: Bool
    let isAsleep: Bool
}

protocol DisplaySleepManaging: Sendable {
    func onlineDisplays() throws -> [DisplaySleepState]
    func sleepDisplays() throws
}

/// Reconciles display sleep while the caller owns a closed-lid hold.
/// The owner serializes calls with its hold/release lock.
final class ClosedLidDisplaySleep {
    private let lid: any ClamshellStateReading
    private let displays: any DisplaySleepManaging
    private let now: @Sendable () -> TimeInterval
    private var lastAttempt: TimeInterval?

    init(
        lid: any ClamshellStateReading,
        displays: any DisplaySleepManaging,
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.lid = lid
        self.displays = displays
        self.now = now
    }

    /// Returns true only when a new display sleep request was accepted.
    /// Acceptance is asynchronous; the next eligible tick checks actual sleep.
    func update() throws -> Bool {
        guard lid.isClosed() == true else {
            reset()
            return false
        }
        let time = now()
        if let lastAttempt, time - lastAttempt < 5 { return false }
        lastAttempt = time

        let online = try displays.onlineDisplays()
        // The idle request affects every display. Never blank an external or
        // virtual screen, including one that is online but not currently active.
        guard !online.isEmpty, online.allSatisfy(\.isBuiltIn),
            online.contains(where: { !$0.isAsleep })
        else {
            reset()
            return false
        }
        // The owner may have opened the lid while CoreGraphics was answering.
        guard lid.isClosed() == true else {
            reset()
            return false
        }
        try displays.sleepDisplays()
        return true
    }

    func reset() { lastAttempt = nil }
}

enum DisplaySleepError: Error, LocalizedError {
    case queryFailed(Int32)
    case incompleteInventory
    case unavailable
    case requestFailed(Int32)
    case timedOut
    case commandRejected(String)

    var errorDescription: String? {
        switch self {
        case .queryFailed(let code):
            "The display list could not be read (code \(code))."
        case .incompleteInventory:
            "The complete display list could not be read."
        case .unavailable:
            "The display sleep service is unavailable."
        case .requestFailed(let code):
            "The display sleep request failed (code \(code))."
        case .timedOut:
            "The display sleep command timed out."
        case .commandRejected(let message):
            "The display sleep command was refused: \(message)"
        }
    }
}

#if os(macOS)
struct MacDisplaySleepManager: DisplaySleepManaging {
    private let command: PmsetDisplaySleepCommand

    init(command: PmsetDisplaySleepCommand = .init()) {
        self.command = command
    }

    func onlineDisplays() throws -> [DisplaySleepState] {
        // One query avoids a count/list race. A full buffer is ambiguous, so
        // decline rather than risk omitting an external display.
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        let result = CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count)
        guard result == .success else { throw DisplaySleepError.queryFailed(result.rawValue) }
        guard count < ids.count else { throw DisplaySleepError.incompleteInventory }
        return ids.prefix(Int(count)).map {
            DisplaySleepState(isBuiltIn: CGDisplayIsBuiltin($0) != 0, isAsleep: CGDisplayIsAsleep($0) != 0)
        }
    }

    func sleepDisplays() throws {
        try command.run()
    }
}
#endif

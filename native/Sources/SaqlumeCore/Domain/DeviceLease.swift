import Foundation

/// Who holds a phone, or waits for one.
///
/// A session is named the way the helper's tracker knows it, not the way the
/// agent introduces itself: the vendor and the identifier of the session (for
/// Codex the thread). The owner is a holder of his own, taking and dropping
/// from the panel by hand; for the rules he is a holder like any other, except
/// that he is always alive, because nobody tracks him.
enum LeaseHolder: Hashable, Sendable, Codable {
    case session(vendor: AgentVendor, sessionID: String)
    case owner
}

enum DevicePlatform: String, Sendable, Codable {
    case android
    case ios
}

/// One phone held by one holder until a moment.
///
/// `device` is the phone itself (`ro.serialno`, UDID), not the transport it
/// happens to be reached over, so a cable, an address and an mDNS name are one
/// lease. Resolving the agent's spelling to that key is the caller's job.
struct DeviceLease: Equatable, Sendable {
    let device: String
    let platform: DevicePlatform
    let holder: LeaseHolder
    let until: Date
    /// Application ids the holder works with: Android packages and bundle ids.
    let apps: [String]
    let takenAt: Date
    /// A phone `DeviceLeaseBook.settle` handed to the first in its queue for
    /// `claim`, whose holder has not started on it yet. Stored with the lease,
    /// so a restart keeps it a claim, and the holder's first take still starts
    /// the term it asks for though others wait.
    var claim = false
    /// The root of the holder's process, nil when unknown — a thread on
    /// Codex's shared server, a lease from before task 179. Whose the lease
    /// is goes by `heldBy`.
    var process: ProcessIdentity? = nil
}

/// A holder standing in the queue for a phone.
///
/// `until` is the end of the holder's willingness to wait; past it the place is
/// worth nothing. `since` fixes the order of arrival.
struct LeaseWaiter: Equatable, Sendable {
    let holder: LeaseHolder
    let until: Date
    let since: Date
    /// The root of the waiter's process, as `DeviceLease.process`.
    var process: ProcessIdentity? = nil
}

/// What is kept of one phone between the helper's runs: its lease and the
/// queue for it, written together. A free phone may have a queue, while the
/// first in it is waited for after a start (`DeviceLeaseBook.unfound`).
struct DeviceLeaseRecord: Equatable, Sendable {
    let device: String
    var lease: DeviceLease?
    var queue: [LeaseWaiter] = []
    /// The phone's platform, for the lease a waiter is granted. Nil with an
    /// empty queue, whose phone has none to grant.
    var queuePlatform: DevicePlatform?

    /// Nothing to keep: the phone is free and nobody waits for it.
    var isEmpty: Bool { lease == nil && queue.isEmpty }
}

/// Whom a phone goes to when the owner has asked its holder to let it go.
enum HandoverTarget: String, Sendable, Codable {
    /// To the owner, past the queue: «забираю себе».
    case owner
    /// To the first live waiter, or nobody: «чтобы следующий в очереди забрал».
    case queue
}

/// The owner's request that a session let go of a phone: by `until`, the end
/// its lease was cut to, the phone goes `to` whom it names.
///
/// See `docs/records/2026-11-06-lease-handover-design.md`.
struct LeaseHandover: Equatable, Sendable {
    let to: HandoverTarget
    let until: Date
}

/// What the owner's request to hand a phone over came to.
enum HandOverOutcome: Equatable, Sendable {
    /// A live session has until the handover's end to finish calmly.
    case handingOver(DeviceLease, LeaseHandover)
    /// Nobody was left to finish: the phone is the owner's now.
    case seized(DeviceLease)
    /// Nobody was left to finish: the lease ended now, and `settle` hands the
    /// phone to the queue.
    case dropped(DeviceLease)
    /// Nobody held the phone.
    case free
}

/// What a `take` came to. None of these is an error: a held phone is an answer.
enum TakeOutcome: Equatable, Sendable {
    case taken(DeviceLease)
    case extended(DeviceLease)
    /// The holder asked for more while live waiters stand behind it: the end
    /// stays where it was (`DeviceLeaseBook.take`).
    case kept(DeviceLease, waiting: [LeaseWaiter])
    /// Someone else holds the phone; `nil` means it is free but live waiters
    /// stand ahead of the caller, and a plain take does not jump the queue.
    case held(DeviceLease?, waiting: [LeaseWaiter])
    /// `place` counts from 1.
    case queued(place: Int, waiting: [LeaseWaiter])
}

/// One install or uninstall the guard let through for an agent session that
/// held no lease on the phone: the phone free, or held by someone else who
/// declared other apps.
///
/// It says the guard let the command go, not that the app came or went: the
/// command may still fail, or the owner may refuse it. `what` is the bridge's
/// phrase from its closed vocabulary (`adb install`, `flutter install`, …);
/// the command line itself never leaves the bridge. `device` is the lease's
/// key for the phone, as the guard resolved it.
struct DeviceLeaseJournalRecord: Equatable, Sendable {
    let device: String
    let platform: DevicePlatform
    let at: Date
    let what: String
    /// The app id, when the bridge could read one.
    let app: String?
    let vendor: AgentVendor
    let sessionID: String

    var holder: LeaseHolder { .session(vendor: vendor, sessionID: sessionID) }

    /// `newestFirst` without what is before `since`, and with at most `keep`
    /// records of each phone, the newest ones. The order is kept.
    static func pruned(
        _ newestFirst: [DeviceLeaseJournalRecord], keep: Int, since: Date
    ) -> [DeviceLeaseJournalRecord] {
        var count: [String: Int] = [:]
        return newestFirst.filter { record in
            guard record.at >= since else { return false }
            count[record.device, default: 0] += 1
            return count[record.device, default: 0] <= keep
        }
    }
}

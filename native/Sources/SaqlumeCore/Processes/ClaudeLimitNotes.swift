import Foundation

/// A note Claude Code writes into a conversation once its usage limit is
/// reached (task 666).
struct ClaudeLimitNote: Equatable, Sendable {
    enum Kind: String, Sendable {
        /// The limit is reached and a small grace is left: wrap up.
        case wrapUp = "wrap_up"
        /// The notes before it no longer apply.
        case release
    }

    let kind: Kind
    let at: Date
}

protocol ClaudeLimitNoteReading: Sendable {
    /// The last note in the conversation at [url]; none when it has none.
    func last(in url: URL) -> ClaudeLimitNote?
}

/// The notes read from the conversations' files, each read on from where the
/// last reading stopped, a file seen for the first time from its last
/// [firstLook] bytes.
///
/// No hook tells of them, and the turn they end is one that simply ended:
/// its `Stop` comes, and no `StopFailure`. Claude Code 2.1.358 writes the
/// note as a line of its own, the field naming what it is:
///
/// ```json
/// {"type":"user","message":{"role":"user","content":"[Usage limit reached; …]"},
///  "isMeta":true,"turnCompanion":true,"usageLimitNote":"wrap_up",
///  "timestamp":"2027-01-01T20:17:31.647Z",…}
/// ```
///
/// and a `release` beside the first message the owner types after the reset.
/// Measured on the owner's machine 2027-01-02: 9 of the 40 newest
/// conversations had a note, and no turn of theirs ended on an error.
final class DarwinClaudeLimitNotes: ClaudeLimitNoteReading, @unchecked Sendable {
    /// Between a note and the turns that follow it there were 416 KB.
    static let firstLook = DarwinOwnerShellCommands.firstLook
    static let mostRead = DarwinOwnerShellCommands.mostRead
    static let mark = Array(#""usageLimitNote""#.utf8)

    private struct Place {
        var offset: UInt64?
        var last: ClaudeLimitNote?
    }

    private let lock = NSLock()
    private var places: [String: Place] = [:]

    func last(in url: URL) -> ClaudeLimitNote? {
        lock.withLock {
            var place = places[url.path] ?? Place()
            guard let read = ConversationTail.markedLines(
                url, from: place.offset, mark: Self.mark, firstLook: Self.firstLook, mostRead: Self.mostRead
            ) else {
                places[url.path] = nil
                return nil
            }
            place.offset = read.next
            place.last = read.lines.reversed().lazy.compactMap(Self.note).first ?? place.last
            if places.count >= DarwinAgentSessionMetadataReader.cacheCapacity, places[url.path] == nil { places = [:] }
            places[url.path] = place
            return place.last
        }
    }

    /// The note of a line, by its own field: a line that only quotes one, a
    /// command's output or a file read, is none.
    static func note(_ line: Data) -> ClaudeLimitNote? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["isMeta"] as? Bool == true, object["isSidechain"] as? Bool != true,
              let kind = (object["usageLimitNote"] as? String).flatMap(ClaudeLimitNote.Kind.init),
              let at = (object["timestamp"] as? String).flatMap(ProtocolCodec.moment(from:))
        else { return nil }
        return ClaudeLimitNote(kind: kind, at: at)
    }
}

import Foundation

/// How many messages a conversation of Claude Code loaded when it came up, as
/// the mark it sends its supervisor says: `content_paint` with three numbers.
///
/// The supervisor keeps the mark by the job and replays it to every viewer that
/// opens the conversation, and the viewer writes the same numbers into its own
/// trace. They are the only thing the two files share: the trace names no job.
/// See `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
struct ClaudePaint: Hashable, Sendable {
    let loaded: Int
    let inTranscript: Int
    let renderedAtFirstPaint: Int
}

/// The trace a viewer of Claude Code's supervisor leaves while it shows a
/// conversation: `~/.claude/daemon/attach-journal/<gesture>.json`.
///
/// A viewer is `claude agents`, `claude attach`, or a window that sent its own
/// conversation to the background. It writes the file when it opens a
/// conversation and deletes it when it goes back to its list, so a viewer with
/// no trace is in the list. Six fields are read and nothing else.
struct ClaudeViewerRecord: Equatable, Sendable {
    enum Surface: Equatable, Sendable {
        /// The list of `claude agents`, or of a window showing it.
        case fleet
        /// `claude attach`, which opens the conversation its command names.
        case attach
        case other
    }

    let pid: Int32

    /// When the viewer process started, to the second, as the viewer wrote it:
    /// a pid alone may be somebody else's by now.
    let processStart: Int64

    /// When the conversation was opened, in milliseconds. A viewer has one
    /// trace standing at a time; the latest is the one that counts.
    let openedAt: Int64

    let surface: Surface
    let paint: ClaudePaint?
}

/// What the supervisor's roster says of one conversation it runs:
/// `workers.<job>` in `~/.claude/daemon/roster.json`.
struct ClaudeWorker: Equatable, Sendable {
    let job: String
    let replPID: Int32?
    let replStart: Int64?
    let paint: ClaudePaint?
}

protocol ClaudeViewerReading: Sendable {
    /// Every trace that reads, whoever it is from: the reader cannot tell a
    /// live viewer from a dead one, and the tracker can.
    func records() -> [ClaudeViewerRecord]

    /// The conversations the supervisor runs, and none when its roster cannot
    /// be read or is of a shape this build does not know.
    func workers() -> [ClaudeWorker]
}

struct NoClaudeViewerReader: ClaudeViewerReading {
    func records() -> [ClaudeViewerRecord] { [] }
    func workers() -> [ClaudeWorker] { [] }
}

/// Reads the two files Claude Code 2.1.300 keeps under `~/.claude/daemon` for
/// its own telemetry and its own restarts.
///
/// Both are internal. When their shape changes this reads nothing, and the
/// panel goes back to what it showed before the reader: a conversation with no
/// tab and a viewer with no conversation. Nothing it reads leaves the parse
/// but the fields named here — the roster also carries the secrets each
/// conversation is reached with, and the journal what the viewer timed.
final class DarwinClaudeViewerReader: ClaudeViewerReading, @unchecked Sendable {
    typealias Stamp = DarwinAgentSessionMetadataReader.Stamp

    /// The cap Claude Code itself reads a trace with.
    static let maximumRecordByteCount = 8 * 1024

    /// A roster of 2.1.300 with eight conversations is 38 KB.
    static let maximumRosterByteCount = 1024 * 1024

    /// A viewer has one trace at a time and a machine has a handful of
    /// viewers; the rest is what Claude Code has not swept yet.
    static let maximumRecordCount = 64

    init(
        directory: URL = DarwinClaudeViewerReader.defaultDirectory(),
        list: @escaping @Sendable (URL) -> [String]? = DarwinClaudeJobReader.directoryNames,
        contents: @escaping @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) },
        stamp: @escaping @Sendable (URL) -> Stamp? = DarwinAgentSessionMetadataReader.currentStamp
    ) {
        self.directory = directory
        self.list = list
        self.contents = contents
        self.stamp = stamp
    }

    private let directory: URL
    private let list: @Sendable (URL) -> [String]?
    private let contents: @Sendable (URL) -> Data?
    private let stamp: @Sendable (URL) -> Stamp?
    private let lock = NSLock()
    private var cachedRecords: [String: (stamp: Stamp, record: ClaudeViewerRecord?)] = [:]
    private var cachedRoster: (stamp: Stamp, workers: [ClaudeWorker])?

    static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/daemon", isDirectory: true)
    }

    func records() -> [ClaudeViewerRecord] {
        let journal = directory.appendingPathComponent("attach-journal", isDirectory: true)
        let names = (list(journal) ?? []).filter(Self.isRecordName).sorted()
            .prefix(Self.maximumRecordCount)
        var read: [String: (stamp: Stamp, record: ClaudeViewerRecord?)] = [:]
        for name in names {
            let url = journal.appendingPathComponent(name)
            guard let current = stamp(url) else { continue }
            if let entry = lock.withLock({ cachedRecords[name] }), entry.stamp == current {
                read[name] = entry
                continue
            }
            let record = current.size <= Self.maximumRecordByteCount
                ? contents(url).flatMap(Self.record(in:))
                : nil
            read[name] = (current, record)
        }
        lock.withLock { cachedRecords = read }
        return names.compactMap { read[$0]?.record }
    }

    func workers() -> [ClaudeWorker] {
        let url = directory.appendingPathComponent("roster.json")
        guard let current = stamp(url) else {
            lock.withLock { cachedRoster = nil }
            return []
        }
        if let cached = lock.withLock({ cachedRoster }), cached.stamp == current {
            return cached.workers
        }
        let workers = current.size <= Self.maximumRosterByteCount
            ? contents(url).map(Self.workers(in:)) ?? []
            : []
        lock.withLock { cachedRoster = (current, workers) }
        return workers
    }

    /// A gesture is a UUID; Claude Code itself takes up to 64 letters, digits
    /// and dashes.
    static func isRecordName(_ name: String) -> Bool {
        guard name.hasSuffix(".json") else { return false }
        let stem = name.utf8.dropLast(5)
        return !stem.isEmpty && stem.count <= 64 && stem.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
                || $0 == UInt8(ascii: "-")
        }
    }

    static func record(in data: Data) -> ClaudeViewerRecord? {
        guard data.count <= maximumRecordByteCount,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = integer(object["pid"]), pid > 0, pid <= Int(Int32.max),
              let start = (object["procStart"] as? String).flatMap(processStart(from:)),
              let opened = integer(object["startedAtEpochMs"]), opened > 0 else { return nil }
        let surface: ClaudeViewerRecord.Surface = switch object["surface"] as? String {
        case "fleet": .fleet
        case "bg_cli": .attach
        default: .other
        }
        return ClaudeViewerRecord(
            pid: Int32(pid),
            processStart: start,
            openedAt: Int64(opened),
            surface: surface,
            paint: paint(object)
        )
    }

    /// Only a roster of the protocol this was measured on: another one may
    /// mean the same words differently.
    static func workers(in data: Data) -> [ClaudeWorker] {
        guard data.count <= maximumRosterByteCount,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              integer(object["proto"]) == 1,
              let workers = object["workers"] as? [String: Any] else { return [] }
        return workers.keys.sorted().compactMap { job -> ClaudeWorker? in
            guard DarwinClaudeJobReader.isJobID(job),
                  let worker = workers[job] as? [String: Any] else { return nil }
            let marks = (worker["firedInteractiveMarks"] as? [Any] ?? [])
                .prefix(8)
                .compactMap { $0 as? [String: Any] }
            return ClaudeWorker(
                job: job,
                replPID: integer(worker["replPid"]).flatMap {
                    $0 > 0 && $0 <= Int(Int32.max) ? Int32($0) : nil
                },
                replStart: (worker["replProcStart"] as? String).flatMap(processStart(from:)),
                paint: marks.first { $0["kind"] as? String == "content_paint" }.flatMap(paint)
            )
        }
    }

    /// The three numbers, all of them or none.
    static func paint(_ object: [String: Any]) -> ClaudePaint? {
        guard let loaded = integer(object["msgsLoaded"]), loaded >= 0,
              let inTranscript = integer(object["msgsInJsonl"]), inTranscript >= 0,
              let rendered = integer(object["msgsRenderedAtFirstPaint"]), rendered >= 0
        else { return nil }
        return ClaudePaint(loaded: loaded, inTranscript: inTranscript, renderedAtFirstPaint: rendered)
    }

    /// A whole number, which JSON hands over as a number of either kind.
    static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(), abs(double) < 9.0e15 else { return nil }
        return Int(double)
    }

    /// `Wed Oct 14 08:18:23 2026`, in UTC, as `ps -o lstart` writes it — the
    /// day of the month padded with a space below ten. The day of the week is
    /// not checked: the date says it already.
    static func processStart(from text: String) -> Int64? {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        guard text.utf8.count <= 40, words.count == 5,
              let month = months.firstIndex(of: String(words[1])),
              let day = Int32(words[2]), (1...31).contains(day),
              let year = Int32(words[4]), (1970...9999).contains(year) else { return nil }
        let clock = words[3].split(separator: ":")
        guard clock.count == 3,
              let hour = Int32(clock[0]), (0...23).contains(hour),
              let minute = Int32(clock[1]), (0...59).contains(minute),
              let second = Int32(clock[2]), (0...60).contains(second) else { return nil }
        var moment = tm()
        moment.tm_year = year - 1900
        moment.tm_mon = Int32(month)
        moment.tm_mday = day
        moment.tm_hour = hour
        moment.tm_min = minute
        moment.tm_sec = second
        let seconds = timegm(&moment)
        return seconds < 0 ? nil : Int64(seconds)
    }

    private static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]
}

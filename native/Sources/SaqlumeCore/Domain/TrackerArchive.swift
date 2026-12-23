#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// A row's kind. A routine's is written `task` with `"routine_task":true`
/// (task 84, `"periodic_task"` before task 393, read still): a build from
/// before it reads such a row as a task's rather than refusing the whole
/// index, which would bring back an older one and lose the rows archived
/// since.
enum TrackerArchiveKind: String, Sendable, Codable {
    case task, epic, release
    // The word of an archive's line until the format's step of task 393.
    case routine
}

enum TrackerArchiveStatus: String, Sendable, Codable { case done, dropped, closed }

/// A stage of the cycle an archived item went by, as its workflow had it
/// when it closed: what the window's strip of an archived task draws.
struct TrackerArchiveStage: Equatable, Sendable {
    let id: String
    let name: String
    let gate: Bool
    let optional: Bool
    /// `gate: entered` (task 121): kept as `gate_entered` only when true,
    /// so a row from before it reads as before.
    var gateOnEntry = false
}

/// One line of `.tracker/archive.jsonl`: a closed task or epic.
struct TrackerArchiveRow: Equatable, Sendable {
    let number: Int
    let kind: TrackerArchiveKind
    let status: TrackerArchiveStatus
    let title: String
    var epic: Int?
    /// The release a task was in when it closed; nil for others and for
    /// rows written before releases.
    var release: Int? = nil
    /// The other releases the task was in (`also_in`, task 420), in order;
    /// none for a row of one release or of none, which leaves the key out.
    var alsoIn: [Int] = []
    /// Every release the task was in: `release`, then `alsoIn`.
    var releases: [Int] { (release.map { [$0] } ?? []) + alsoIn }
    /// Path from `.tracker`, without a leading `/` or `..`.
    let path: String
    /// Header stamps as written, or nil when the header had none.
    let created: String?
    let closed: String?
    /// Full hash of the commit holding the folder: 40 hex digits, or 64 in
    /// a repository that keeps its objects in SHA-256.
    let commit: String
    /// The task's kind; none for an epic, a release and an old row (task
    /// 82, as the rest below).
    var type: TrackerTaskType? = nil
    var tags: [String] = []
    /// The task's field lines as its header had them at the close
    /// (`TrackerDocument.fields`, task 425), raw: the window and a
    /// session's search judge them by the type. Written after `tags`, its
    /// keys in the order of the alphabet, and left out when empty.
    var fields: [String: String] = [:]
    /// The stages of the cycle the item went by; empty for one that goes by
    /// none, nil for a row from before task 82 the fill has not reached, or
    /// one archived where no workflow was known (a folder closed by hand).
    var cycle: [TrackerArchiveStage]? = nil
    /// The stage the item stood at, and those it entered and skipped.
    var stage: String? = nil
    var entered: [String] = []
    var skipped: [String] = []
    /// The session that held the item when it closed, as the header's
    /// `session` named it (task 182): its Conversation lists the task among
    /// its own. Nil for one closed with nobody holding it, and for a row
    /// from before the key. `/clear` hands it on as it does a live holder
    /// (`rekeyHolder`).
    var heldBy: String? = nil
    /// The sessions that held the item before and let go of it, as its
    /// header's `held_before` named them at the close (task 182): their
    /// Conversations read a file named alone in its snapshot too, and the
    /// item opened again remembers them as the row has them. `/clear`
    /// hands them on as it does [heldBy]. Empty for none, and for a row
    /// from before the key, whose snapshot keeps its own (the first review
    /// of task 182, finding 2).
    var heldBefore: [String] = []
    /// The place of its close among the closes of the tracker held by a
    /// session (`TrackerDocument.closeOrder`): of two closed in one second
    /// the later has the greater. Nil with [heldBy] nil, and for a row from
    /// before the key (the first review of task 182, finding 6).
    var closeOrder: Int? = nil
    /// The routine whose run added the task (`routine` of its header, task
    /// 84): its key since task 426; nil for any other.
    var routine: RoutineKey? = nil
    /// That routine's number, as a build before task 426 wrote it (under
    /// `periodic` before task 393): kept as read until the move of routines
    /// apart writes the key instead ([routine]). Nil for any other.
    var formerOrigin: Int? = nil
    /// A routine's row: its rule ran once (task 393). Kept as
    /// `routine_once` only when true: every row from before it is of a
    /// rule that repeats.
    var once = false
}

/// The archive index: rows by number, read and written as JSON lines with
/// keys in a fixed order, so equal content is equal bytes.
struct TrackerArchive: Equatable, Sendable {
    static let fileName = "archive.jsonl"

    /// Sorted by number, each number once.
    let rows: [TrackerArchiveRow]
    /// The rows in `search` order, worked out once for this value: the
    /// window pages through the index and sessions search it far more
    /// often than it changes.
    private let newestFirst: [TrackerArchiveRow]
    /// The rows by number, for `row`: preparation asks it for every live
    /// item.
    private let byNumber: [Int: TrackerArchiveRow]
    /// The git blob hash of the rendered file, the same as
    /// `git hash-object`; computed in process, once for this value: every
    /// list answer and page carries it.
    let version: String

    init(rows: [TrackerArchiveRow]) {
        self.rows = rows.sorted { $0.number < $1.number }
        // A routine's row of a number, before task 426, is no task's: no
        // search or page of the archive of tasks finds it, and the move of
        // routines apart takes it to their own archive.
        newestFirst = Self.newestFirst(self.rows.filter { $0.kind != .routine })
        byNumber = Dictionary(self.rows.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        version = Self.blobHash(Self.render(self.rows))
    }

    static func blobHash(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Nil when the file is not a valid index.
    static func parse(_ data: Data) -> TrackerArchive? {
        if data.isEmpty { return TrackerArchive(rows: []) }
        guard data.last == 0x0A else { return nil }
        var rows: [TrackerArchiveRow] = []
        var seen = Set<Int>()
        for piece in data.dropLast().split(separator: 0x0A, omittingEmptySubsequences: false) {
            guard let row = parseLine(Data(piece)), seen.insert(row.number).inserted else {
                return nil
            }
            rows.append(row)
        }
        return TrackerArchive(rows: rows)
    }

    private static func parseLine(_ line: Data) -> TrackerArchiveRow? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let number = integer(object["number"]), number > 0,
            let written = (object["kind"] as? String).flatMap(TrackerArchiveKind.init(rawValue:)),
            written != .routine,
            let status = (object["status"] as? String).flatMap(TrackerArchiveStatus.init(rawValue:)),
            let title = object["title"] as? String,
            let path = object["path"] as? String,
            let commit = object["commit"] as? String
        else { return nil }
        let kind = written == .task && (object["routine_task"] ?? object["periodic_task"]) as? Bool == true
            ? .routine : written
        switch (kind, status) {
        case (.task, .done), (.task, .dropped), (.epic, .closed), (.release, .closed): break
        case (.routine, .done), (.routine, .dropped): break
        default: return nil
        }
        guard let epic = optional(object["epic"], integer),
            let created = optional(object["created"], { $0 as? String }),
            let closed = optional(object["closed"], { $0 as? String })
        else { return nil }
        if let epic, epic <= 0 { return nil }
        // Rows from before releases have no key: no release.
        var release: Int?
        if let value = object["release"] {
            guard let read = optional(value, integer) else { return nil }
            release = read
        }
        if let release, release <= 0 { return nil }
        guard !path.isEmpty, !path.hasPrefix("/"),
            !path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
        else { return nil }
        // SHA-1 or SHA-256, as the repository keeps its objects.
        guard commit.utf8.count == 40 || commit.utf8.count == 64,
            commit.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
        else { return nil }
        var row = TrackerArchiveRow(
            number: number, kind: kind, status: status, title: title, epic: epic, release: release, path: path,
            created: created, closed: closed, commit: commit)
        // The keys of task 82, each absent from an old row. One of another
        // shape — a newer build's, a hand's — makes the row an old one, all
        // six gone, and the fill writes them again from the snapshot
        // (important 1 of the final review of task 82): refusing the line
        // refused the whole index, and the helper restored an older one,
        // losing the rows archived since.
        if let filled = parseNewKeys(object, into: row) { row = filled }
        // Task 182's key: one of another shape reads as none, the row as it
        // was before the key.
        if let held = object["held_by"] as? String, !held.isEmpty { row.heldBy = held }
        // Task 84's: one of another shape reads as none. Each under its name
        // before task 393 too.
        if kind == .task {
            if let key = (object["routine"] as? String).flatMap(RoutineKey.init) {
                row.routine = key
            } else if let origin = integer(object["routine"] ?? object["periodic"]), origin > 0 {
                row.formerOrigin = origin
            }
        }
        // Task 393's: one of another shape reads as a rule that repeats.
        if kind == .routine, (object["routine_once"] ?? object["periodic_once"]) as? Bool == true { row.once = true }
        if let before = object["held_before"].flatMap(strings) {
            row.heldBefore = before.filter { !$0.isEmpty }
        }
        if let order = integer(object["close_order"]), order > 0 { row.closeOrder = order }
        // Task 420's: one of another shape reads as none, the row in its
        // first release alone; a number again or none positive is passed over.
        if kind == .task, let also = object["also_in"] as? [Any] {
            var seen: Set<Int> = release.map { [$0] } ?? []
            row.alsoIn = also.compactMap(integer).filter { $0 > 0 && seen.insert($0).inserted }
            if row.release == nil { row.alsoIn = [] }
        }
        return row
    }

    /// [row] with the keys of task 82 [object] carries; nil when one of them
    /// is not of its shape. A kind this build does not know reads as none.
    private static func parseNewKeys(_ object: [String: Any], into row: TrackerArchiveRow)
        -> TrackerArchiveRow?
    {
        var row = row
        if let value = object["type"] {
            guard let text = value as? String else { return nil }
            row.type = TrackerTaskType(rawValue: text)
        }
        if let value = object["stage"] {
            guard let text = value as? String else { return nil }
            row.stage = text
        }
        for (key, path) in [("tags", \TrackerArchiveRow.tags), ("entered", \.entered), ("skipped", \.skipped)] {
            guard let value = object[key] else { continue }
            guard let list = strings(value) else { return nil }
            row[keyPath: path] = list
        }
        // Task 425's: one of another shape reads as none, a value that is no
        // string is passed over.
        if let fields = object["fields"] as? [String: Any] {
            row.fields = fields.compactMapValues { $0 as? String }
        }
        if let value = object["cycle"] {
            guard let list = value as? [Any] else { return nil }
            var stages: [TrackerArchiveStage] = []
            for entry in list {
                guard let fields = entry as? [String: Any],
                    let id = fields["id"] as? String, !id.isEmpty,
                    let name = fields["name"] as? String,
                    let gate = boolean(fields["gate"]),
                    let optional = boolean(fields["optional"])
                else { return nil }
                var entered = false
                if let value = fields["gate_entered"] {
                    guard let flag = boolean(value) else { return nil }
                    entered = flag
                }
                stages.append(
                    TrackerArchiveStage(
                        id: id, name: name, gate: gate, optional: optional, gateOnEntry: gate && entered))
            }
            row.cycle = stages
        }
        return row
    }

    /// A JSON array of strings; nil for anything else.
    private static func strings(_ value: Any) -> [String]? {
        guard let list = value as? [Any] else { return nil }
        var read: [String] = []
        for entry in list {
            guard let text = entry as? String else { return nil }
            read.append(text)
        }
        return read
    }

    /// A JSON boolean; numbers are not.
    private static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// Present and null gives `.some(nil)`; absent or of the wrong type gives nil.
    private static func optional<T>(_ value: Any?, _ read: (Any?) -> T?) -> T?? {
        guard let value else { return nil }
        if value is NSNull { return .some(nil) }
        guard let parsed = read(value) else { return nil }
        return .some(parsed)
    }

    /// A whole JSON number; booleans and fractions are not.
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID(),
            !CFNumberIsFloatType(number)
        else { return nil }
        return number.intValue
    }

    func rendered() -> Data { Self.render(rows) }

    private static func render(_ rows: [TrackerArchiveRow]) -> Data {
        var text = ""
        for row in rows {
            let kind = row.kind == .routine ? TrackerArchiveKind.task : row.kind
            text += "{\"number\":\(row.number),\"kind\":\(Self.quoted(kind.rawValue))"
            if row.kind == .routine { text += ",\"routine_task\":true" }
            if row.kind == .routine, row.once { text += ",\"routine_once\":true" }
            text += ",\"status\":\(Self.quoted(row.status.rawValue)),\"title\":\(Self.quoted(row.title))"
            text += ",\"epic\":\(row.epic.map(String.init) ?? "null")"
            text += ",\"release\":\(row.release.map(String.init) ?? "null"),\"path\":\(Self.quoted(row.path))"
            if !row.alsoIn.isEmpty { text += ",\"also_in\":[\(row.alsoIn.map(String.init).joined(separator: ","))]" }
            text += ",\"created\":\(row.created.map(Self.quoted) ?? "null")"
            text += ",\"closed\":\(row.closed.map(Self.quoted) ?? "null")"
            text += ",\"commit\":\(Self.quoted(row.commit))"
            if let type = row.type { text += ",\"type\":\(Self.quoted(type.rawValue))" }
            if !row.tags.isEmpty { text += ",\"tags\":\(Self.list(row.tags))" }
            if !row.fields.isEmpty {
                let pairs = row.fields.keys.sorted().map { "\(Self.quoted($0)):\(Self.quoted(row.fields[$0]!))" }
                text += ",\"fields\":{\(pairs.joined(separator: ","))}"
            }
            if let cycle = row.cycle {
                let stages = cycle.map {
                    "{\"id\":\(Self.quoted($0.id)),\"name\":\(Self.quoted($0.name)),\"gate\":\($0.gate),"
                        + "\"optional\":\($0.optional)\($0.gateOnEntry ? ",\"gate_entered\":true" : "")}"
                }
                text += ",\"cycle\":[\(stages.joined(separator: ","))]"
            }
            if let stage = row.stage { text += ",\"stage\":\(Self.quoted(stage))" }
            if !row.entered.isEmpty { text += ",\"entered\":\(Self.list(row.entered))" }
            if !row.skipped.isEmpty { text += ",\"skipped\":\(Self.list(row.skipped))" }
            if let held = row.heldBy { text += ",\"held_by\":\(Self.quoted(held))" }
            if !row.heldBefore.isEmpty { text += ",\"held_before\":\(Self.list(row.heldBefore))" }
            if let order = row.closeOrder { text += ",\"close_order\":\(order)" }
            if let origin = row.routine {
                text += ",\"routine\":\(Self.quoted(origin.value))"
            } else if let origin = row.formerOrigin {
                text += ",\"routine\":\(origin)"
            }
            text += "}\n"
        }
        return Data(text.utf8)
    }

    private static func list(_ values: [String]) -> String {
        "[\(values.map(Self.quoted).joined(separator: ","))]"
    }

    private static func quoted(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }

    func row(_ number: Int) -> TrackerArchiveRow? { byNumber[number] }

    /// Adding a number already present is a programmer error.
    func adding(_ added: [TrackerArchiveRow]) -> TrackerArchive {
        var numbers = Set(rows.map(\.number))
        for row in added {
            precondition(numbers.insert(row.number).inserted, "archive number \(row.number) twice")
        }
        return TrackerArchive(rows: rows + added)
    }

    func removing(_ numbers: Set<Int>) -> TrackerArchive {
        TrackerArchive(rows: rows.filter { !numbers.contains($0.number) })
    }

    /// Row `number` in [releases], in that order, each once: the first its
    /// `release`, the others its `also_in`; the others rows as they are.
    func settingReleases(_ releases: [Int], of number: Int) -> TrackerArchive {
        var seen: Set<Int> = []
        let list = releases.filter { $0 > 0 && seen.insert($0).inserted }
        return TrackerArchive(
            rows: rows.map { row in
                guard row.number == number else { return row }
                var changed = row
                changed.release = list.first
                changed.alsoIn = Array(list.dropFirst())
                return changed
            })
    }

    /// The rows that name a key of [renamed], held by it when they closed or
    /// let go of by it before, naming its value instead, all at once, as
    /// `/clear` hands holders on (`TrackerDesk.rekeyHolders`, tasks 182 and
    /// 179); each session once in `held_before`. Nil when none named one.
    func handingHolders(_ renamed: [String: String]) -> TrackerArchive? {
        func names(_ row: TrackerArchiveRow) -> Bool {
            row.heldBy.map { renamed[$0] != nil } == true || row.heldBefore.contains { renamed[$0] != nil }
        }
        guard rows.contains(where: names) else { return nil }
        return TrackerArchive(
            rows: rows.map { row in
                guard names(row) else { return row }
                var changed = row
                if let held = row.heldBy, let to = renamed[held] { changed.heldBy = to }
                var before: [String] = []
                for held in row.heldBefore.map({ renamed[$0] ?? $0 }) where !before.contains(held) {
                    before.append(held)
                }
                changed.heldBefore = before
                return changed
            })
    }

    /// Rows of the epic lose their epic number.
    func detaching(epic: Int) -> TrackerArchive {
        TrackerArchive(
            rows: rows.map { row in
                guard row.epic == epic else { return row }
                var changed = row
                changed.epic = nil
                return changed
            })
    }

    /// Empty query: all rows. `12` or `#12`: the row with that number.
    /// Otherwise a case-insensitive substring of the title. Newest `closed`
    /// first (compared as dates), then by number descending; undated last.
    func search(_ query: String, limit: Int?) -> [TrackerArchiveRow] {
        let text = query.trimmingCharacters(in: .whitespaces)
        let found: [TrackerArchiveRow]
        if text.isEmpty {
            found = newestFirst
        } else if let number = Int(text.hasPrefix("#") ? String(text.dropFirst()) : text) {
            found = newestFirst.filter { $0.number == number }
        } else {
            let needle = text.lowercased()
            found = newestFirst.filter { $0.title.lowercased().contains(needle) }
        }
        if let limit { return Array(found.prefix(max(limit, 0))) }
        return found
    }

    /// `rows` in `search` order, each stamp read once and all by one
    /// formatter: `TrackerDesk.parseStamp` makes one per stamp, and making
    /// it is what costs.
    private static func newestFirst(_ rows: [TrackerArchiveRow]) -> [TrackerArchiveRow] {
        let reader = ISO8601DateFormatter()
        return rows.map { row in (row: row, closed: row.closed.flatMap { reader.date(from: $0) }) }
            .sorted { a, b in
                switch (a.closed, b.closed) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.row.number > b.row.number
                }
            }
            .map(\.row)
    }

    /// Per release number, how many archived tasks it has: the rows of
    /// tasks that name it.
    func releaseCounts() -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for row in rows where row.kind == .task {
            for release in row.releases { counts[release, default: 0] += 1 }
        }
        return counts
    }

    /// Per epic number, how many of its archived tasks are done and dropped.
    func epicCounts() -> [Int: (done: Int, dropped: Int)] {
        var counts: [Int: (done: Int, dropped: Int)] = [:]
        for row in rows where row.kind == .task {
            guard let epic = row.epic else { continue }
            var entry = counts[epic] ?? (done: 0, dropped: 0)
            if row.status == .done { entry.done += 1 } else { entry.dropped += 1 }
            counts[epic] = entry
        }
        return counts
    }
}

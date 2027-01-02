import Foundation

/// One line of `.saqlume/routines/archive.jsonl` (task 426): a closed
/// routine, by its key.
struct RoutineArchiveRow: Equatable, Sendable {
    let key: RoutineKey
    let title: String
    /// `done` or `dropped`, as its header closed.
    let status: TrackerArchiveStatus
    let created: String?
    let closed: String?
    /// The commit holding its folder: 40 hex digits, or 64.
    let commit: String
    /// Its folder in [commit], from `.saqlume/tracker`: `routines/<key>`, or the
    /// numbered folder of a routine closed before task 426
    /// (`315-periodic-stub`).
    let path: HistoryPath
    /// Its rule ran once (task 393).
    var once = false
    /// It ran only when started (task 522).
    var manual = false
    /// Its rule waited for events (task 383).
    var onEvent = false
}

/// The archive of closed routines (task 426): rows by key, read and written
/// as JSON lines with keys in a fixed order, so equal content is equal
/// bytes. Apart from `TrackerArchive`: no number, no search of the tasks'
/// finds it.
struct RoutineArchive: Equatable, Sendable {
    /// The file, relative to `.saqlume/tracker/`.
    static let path = RoutineScan.folderName + "/archive.jsonl"

    /// Sorted by key, each key once.
    let rows: [RoutineArchiveRow]
    private let byKey: [RoutineKey: RoutineArchiveRow]

    init(rows: [RoutineArchiveRow]) {
        self.rows = rows.sorted { $0.key < $1.key }
        byKey = Dictionary(self.rows.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static let empty = RoutineArchive(rows: [])

    func row(_ key: RoutineKey) -> RoutineArchiveRow? { byKey[key] }

    /// Adding a key already present is a programmer error.
    func adding(_ added: [RoutineArchiveRow]) -> RoutineArchive {
        var keys = Set(rows.map(\.key))
        for row in added { precondition(keys.insert(row.key).inserted, "routine @\(row.key) twice") }
        return RoutineArchive(rows: rows + added)
    }

    func removing(_ keys: Set<RoutineKey>) -> RoutineArchive {
        RoutineArchive(rows: rows.filter { !keys.contains($0.key) })
    }

    /// Empty query: every row. Otherwise a case-insensitive part of the key
    /// or the title, a leading `@` left out. Newest `closed` first, then by
    /// key.
    func search(_ query: String, limit: Int?) -> [RoutineArchiveRow] {
        var text = query.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("@") { text.removeFirst() }
        let found = rows
            .filter { text.isEmpty || $0.key.value.contains(text) || $0.title.lowercased().contains(text) }
            .sorted { a, b in
                if a.closed != b.closed { return (a.closed ?? "") > (b.closed ?? "") }
                return a.key < b.key
            }
        if let limit { return Array(found.prefix(max(limit, 0))) }
        return found
    }

    /// Nil when the bytes are no valid archive: a line that does not read,
    /// or a key twice.
    static func parse(_ data: Data) -> RoutineArchive? {
        if data.isEmpty { return .empty }
        guard data.last == 0x0A else { return nil }
        var rows: [RoutineArchiveRow] = []
        var seen = Set<RoutineKey>()
        for piece in data.dropLast().split(separator: 0x0A, omittingEmptySubsequences: false) {
            guard let row = parseLine(Data(piece)), seen.insert(row.key).inserted else { return nil }
            rows.append(row)
        }
        return RoutineArchive(rows: rows)
    }

    private static func parseLine(_ line: Data) -> RoutineArchiveRow? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let key = (object["key"] as? String).flatMap(RoutineKey.init),
            let status = (object["status"] as? String).flatMap(TrackerArchiveStatus.init(rawValue:)),
            status == .done || status == .dropped,
            let title = object["title"] as? String,
            let path = object["path"] as? String,
            let commit = object["commit"] as? String,
            !path.isEmpty, !path.hasPrefix("/"),
            !path.split(separator: "/", omittingEmptySubsequences: false).contains(".."),
            commit.utf8.count == 40 || commit.utf8.count == 64,
            commit.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) })
        else { return nil }
        var row = RoutineArchiveRow(
            key: key, title: title, status: status, created: object["created"] as? String,
            closed: object["closed"] as? String, commit: commit, path: HistoryPath(text: path))
        row.once = object["once"] as? Bool == true
        row.manual = object["manual"] as? Bool == true
        row.onEvent = object["event"] as? Bool == true
        return row
    }

    func rendered() -> Data {
        var text = ""
        for row in rows {
            text += "{\"key\":\(Self.quoted(row.key.value)),\"title\":\(Self.quoted(row.title))"
            text += ",\"status\":\(Self.quoted(row.status.rawValue))"
            text += ",\"created\":\(row.created.map(Self.quoted) ?? "null")"
            text += ",\"closed\":\(row.closed.map(Self.quoted) ?? "null")"
            text += ",\"commit\":\(Self.quoted(row.commit)),\"path\":\(Self.quoted(row.path.text))"
            if row.once { text += ",\"once\":true" }
            if row.manual { text += ",\"manual\":true" }
            if row.onEvent { text += ",\"event\":true" }
            text += "}\n"
        }
        return Data(text.utf8)
    }

    private static func quoted(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "\"\"" }
        return String(decoding: data, as: UTF8.self)
    }
}

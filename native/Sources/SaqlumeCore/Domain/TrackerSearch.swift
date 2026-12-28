import Foundation

/// What is typed into a search of the tracker, and what it finds, by one
/// rule for the archive (`TrackerArchive.search`) and the deferred tasks
/// (`TrackerIndex.deferredTasks`); the window's is `trackerFound`, held to
/// the same cases (`protocol/fixtures/tracker-field-search.json`, task 492).
///
/// Nothing typed finds all. `#12` finds the number alone; `12` the number,
/// and what has 12 as a whole number in a field of text; other words find
/// the title or the words of a field that hold them, in any case.
struct TrackerSearch: Sendable {
    private enum Asked: Sendable {
        case all
        /// [digits] nil for a number no field is searched by.
        case number(Int, digits: String?)
        case words(String)
    }

    private let asked: Asked

    init(_ query: String) {
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            asked = .all
        } else if text.hasPrefix("#"), let number = Int(text.dropFirst()) {
            asked = .number(number, digits: nil)
        } else if let number = Int(text) {
            asked = .number(number, digits: text.utf8.allSatisfy(Self.isDigit) ? text : nil)
        } else {
            asked = .words(text.lowercased())
        }
    }

    /// Whether it finds the item of [number] and [title] with [values], the
    /// lines of its header, of the fields [declared]: a value of a field not
    /// declared is not looked at, as nothing shows it.
    func finds(number: Int, title: String, values: [String: String], declared: () -> [TrackerTypeField]) -> Bool {
        switch asked {
        case .all: return true
        case .number(let asked, let digits):
            if number == asked { return true }
            guard let digits, !values.isEmpty else { return false }
            return declared().contains { field in
                field.kind == .text && values[field.key].map { Self.hasNumber(digits, in: $0) } == true
            }
        case .words(let needle):
            if title.lowercased().contains(needle) { return true }
            guard !values.isEmpty else { return false }
            return declared().contains { field in
                guard let value = values[field.key] else { return false }
                return Self.words(of: value, field).contains { $0.lowercased().contains(needle) }
            }
        }
    }

    /// The words of [value] of [field]: as written, and the names of the
    /// options it chose, which the window shows in place of their keys.
    private static func words(of value: String, _ field: TrackerTypeField) -> [String] {
        guard !field.options.isEmpty else { return [value] }
        let chosen: Set<String>
        switch field.reading(value) {
        case .value(.string(let key)): chosen = [key]
        case .value(.array(let keys)):
            chosen = Set(keys.compactMap { if case .string(let key) = $0 { key } else { nil } })
        default: chosen = []
        }
        return [value] + field.options.filter { chosen.contains($0.key) }.map(\.name)
    }

    /// Whether [digits] stand in [text] as a whole number: with no digit
    /// before or after them, nor one past a single `.`, `:`, `-` or `/`, so
    /// that 12 is not in `2026-12-28`, `12:30` or `1.12`.
    static func hasNumber(_ digits: String, in text: String) -> Bool {
        let text = Array(text.utf8)
        let wanted = Array(digits.utf8)
        func joined(_ next: Int, _ past: Int) -> Bool {
            guard text.indices.contains(next) else { return false }
            if isDigit(text[next]) { return true }
            return ".:-/".utf8.contains(text[next]) && text.indices.contains(past) && isDigit(text[past])
        }
        guard !wanted.isEmpty, text.count >= wanted.count else { return false }
        return (0...text.count - wanted.count).contains { at in
            let end = at + wanted.count
            return text[at..<end].elementsEqual(wanted) && !joined(at - 1, at - 2) && !joined(end, end + 1)
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
}

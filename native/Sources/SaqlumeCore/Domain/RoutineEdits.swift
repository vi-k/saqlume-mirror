#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

// A session's edit of a periodic task (task 334): it waits in the header's
// `offers` beside nothing else, a third kind after findings and questions,
// and its note in the feed says all of it. See
// `docs/records/2026-12-14-periodic-edit-design.md`.

/// What the owner decides on an edit, and what its judge recommends.
enum RoutineEditDecision: String, Equatable, Sendable, CaseIterable {
    case accept, reject

    /// The state the edit ends in.
    var state: TrackerOfferState { self == .accept ? .accepted : .rejected }
}

/// One value an edit changes, as the header writes it: the task's before
/// and the edit's; nil is none.
struct RoutineEditChange: Equatable, Sendable {
    let was: String?
    let now: String?
}

/// A session's edit of a periodic task, as its note in the feed says it:
/// `edit <number> by <by>: <reason>`, then `session:`, `recommend:`,
/// `verdict:`, `base:`, `title:`, a `set <key>:` line for each setting it
/// changes, `script:` and `text:` with the line diff of the text after it.
struct RoutineEdit: Equatable, Sendable {
    let number: Int
    /// The name of the session that made it, as the feed signs it.
    let by: String
    /// Its vendor and id, `claude <uuid>` (`TrackerAgent.holder`): whom
    /// its decision is told. A name changes, an id does not.
    var session: String? = nil
    let reason: String
    /// The decision the judge recommends, and why.
    var recommend: RoutineEditDecision? = nil
    var recommendReason: String? = nil
    /// What the judge found of it, one line.
    var verdict: String? = nil
    /// The print of the task it was written over (`RoutineEdits.base`).
    let base: String
    var title: RoutineEditChange? = nil
    /// The settings it changes, by header key, in [RoutineEdits.keys]'
    /// order.
    var settings: [String: RoutineEditChange] = [:]
    /// The file in the task's folder that holds the script it proposes.
    var script: String? = nil
    /// The task's text before and after.
    var text: RoutineEditChange? = nil

    /// Whether it changes what a run executes: the runner, the command, the
    /// script or where the command runs (task 522), which only the owner's press where they are shown
    /// accepts (the owner's answer to question 1 of task 334).
    var touchesCommand: Bool {
        settings["runner"] != nil || settings["command"] != nil || settings["place"] != nil || script != nil
    }

    /// Whether it changes nothing at all.
    var isEmpty: Bool { title == nil && settings.isEmpty && script == nil && text == nil }
}

/// How an edit ended, as its note in the feed says it.
enum RoutineEditEnd: Equatable, Sendable {
    case owner(RoutineEditDecision)
    /// A session closed it on the owner's words, [quote].
    case onWord(by: String, RoutineEditDecision, quote: String)
    /// A newer edit of the same task took its place.
    case replaced(by: Int)
    /// The task closed while it waited. A deleted note is the owner's
    /// rejection, as a deleted offer is their drop.
    case lapsed

    var state: TrackerOfferState {
        switch self {
        case let .owner(decision), let .onWord(_, decision, _): decision.state
        case .replaced: .replaced
        case .lapsed: .lapsed
        }
    }
}

struct RoutineEditOutcome: Equatable, Sendable {
    let edit: Int
    let end: RoutineEditEnd
}

enum RoutineEdits {
    /// The settings an edit may change, in the order its note says them:
    /// the keys of a periodic task's header.
    static let keys = [
        "rule", "zone", "runner", "command", "agent", "login", "model", "limit", "when", "on_return", "place",
    ]
    /// Those a build after the first edits added.
    private static let laterKeys = ["when", "on_return", "place"]

    /// The file in the task's folder that holds edit [number]'s script.
    static func scriptFile(_ number: Int) -> String { "edit-\(number).sh" }

    /// The print of periodic task [doc] as an edit is written over it: its
    /// title, text, settings and the print of its script, the first 16
    /// hex digits of their SHA-256. Its next run, state and history are no
    /// part of it: they change by themselves.
    static func base(_ doc: TrackerDocument, script: Data?) -> String {
        var parts = [doc.title ?? "", TrackerTextDiff.lines(of: doc.body).joined(separator: "\n")]
        parts += keys.filter { !laterKeys.contains($0) }.map { doc.nonEmpty($0) ?? "" }
        // The condition and the way of a return (task 152) and the command's
        // place (task 522) only when set: the print of every task without them
        // stays what it was, and an edit written before still applies.
        for key in laterKeys {
            if let value = doc.nonEmpty(key) { parts.append(key + " " + value) }
        }
        parts.append(script.map(RoutineSettings.scriptPrint) ?? "")
        let data = Data(parts.joined(separator: "\u{1F}").utf8)
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: The note

    static func note(_ edit: RoutineEdit) -> String {
        var lines = ["edit \(edit.number) by \(name(edit.by)): \(line(edit.reason))"]
        if let session = edit.session.map(line), !session.isEmpty { lines.append(sessionPrefix + session) }
        if let recommend = edit.recommend {
            let reason = edit.recommendReason.map(line) ?? ""
            lines.append(recommendPrefix + recommend.rawValue + (reason.isEmpty ? "" : ": \(reason)"))
        }
        if let verdict = edit.verdict.map(line), !verdict.isEmpty { lines.append(verdictPrefix + verdict) }
        lines.append(basePrefix + edit.base)
        if let title = edit.title { lines.append(titlePrefix + values(title)) }
        for key in keys {
            if let change = edit.settings[key] { lines.append("\(setPrefix)\(key): \(values(change))") }
        }
        if let script = edit.script { lines.append(scriptPrefix + script) }
        if let text = edit.text {
            lines.append(textLine)
            lines += TrackerTextDiff.written(from: text.was ?? "", to: text.now ?? "")
        }
        return lines.joined(separator: "\n")
    }

    /// The edit a note of the feed makes, nil for any other entry.
    static func edit(in entry: TrackerEntry) -> RoutineEdit? {
        guard entry.author == "note" else { return nil }
        var lines = entry.text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
        // The feed keeps an entry's last newline; the diff ends before it.
        while lines.last == "" { lines.removeLast() }
        guard let first = lines.first, let head = groups(editPattern, first), let number = Int(head[0]) else {
            return nil
        }
        lines.removeFirst()
        func take(_ prefix: String) -> String? {
            guard let next = lines.first, next.hasPrefix(prefix) else { return nil }
            lines.removeFirst()
            return String(next.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        let session = take(sessionPrefix)
        var recommend: RoutineEditDecision?
        var recommendReason: String?
        if let said = take(recommendPrefix) {
            let parts = said.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            recommend = RoutineEditDecision(rawValue: parts[0])
            if recommend != nil, parts.count > 1, !parts[1].isEmpty { recommendReason = parts[1] }
        }
        let verdict = take(verdictPrefix).flatMap { $0.isEmpty ? nil : $0 }
        guard let base = take(basePrefix), !base.isEmpty else { return nil }
        var title: RoutineEditChange?
        if let said = take(titlePrefix) {
            guard let change = change(said) else { return nil }
            title = change
        }
        var settings: [String: RoutineEditChange] = [:]
        while let next = lines.first, next.hasPrefix(setPrefix) {
            let rest = next.dropFirst(setPrefix.count)
            guard let colon = rest.range(of: ": "), let change = change(String(rest[colon.upperBound...])) else {
                return nil
            }
            let key = String(rest[..<colon.lowerBound])
            guard keys.contains(key) else { return nil }
            settings[key] = change
            lines.removeFirst()
        }
        let script = take(scriptPrefix).flatMap { $0.isEmpty ? nil : $0 }
        var text: RoutineEditChange?
        if lines.first == textLine {
            lines.removeFirst()
            guard let texts = TrackerTextDiff.texts(lines) else { return nil }
            text = RoutineEditChange(was: texts.was, now: texts.now)
            lines = []
        }
        guard lines.isEmpty else { return nil }
        return RoutineEdit(
            number: number, by: head[1], session: session.flatMap { $0.isEmpty ? nil : $0 }, reason: head[2],
            recommend: recommend, recommendReason: recommendReason, verdict: verdict, base: base, title: title,
            settings: settings, script: script, text: text)
    }

    /// The item's edits in the order their notes stand in the feed, each
    /// number once, by its first note.
    static func edits(in doc: TrackerDocument) -> [RoutineEdit] {
        var seen: Set<Int> = []
        return doc.entries.compactMap(edit(in:)).filter { seen.insert($0.number).inserted }
    }

    static func endNote(_ outcome: RoutineEditOutcome) -> String {
        let edit = "edit \(outcome.edit)"
        switch outcome.end {
        case let .owner(decision): return "\(edit) decided by the owner: \(word(decision))"
        case let .onWord(by, decision, quote):
            return "\(edit) decided by \(name(by)) on the owner's word: \(word(decision))\n"
                + quote.trimmingCharacters(in: .whitespacesAndNewlines)
        case let .replaced(newer): return "\(edit) replaced by edit \(newer)"
        case .lapsed: return "\(edit) lapsed: closed"
        }
    }

    /// How an edit ended as a note of the feed says it, nil for any other
    /// entry.
    static func end(in entry: TrackerEntry) -> RoutineEditOutcome? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cut = text.firstIndex(of: "\n")
        let first = cut.map { String(text[..<$0]) } ?? text
        let rest = cut.map { text[text.index(after: $0)...].trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard let head = groups(endPattern, first), let number = Int(head[0]) else { return nil }
        let said = head[1]
        let end: RoutineEditEnd
        if let owner = groups(ownerPattern, said), let decision = decision(owner[0]) {
            end = .owner(decision)
        } else if let word = groups(wordPattern, said), let decision = decision(word[1]) {
            end = .onWord(by: word[0], decision, quote: rest)
        } else if let newer = groups(replacedPattern, said), let by = Int(newer[0]) {
            end = .replaced(by: by)
        } else if said == "lapsed: closed" {
            end = .lapsed
        } else {
            return nil
        }
        return RoutineEditOutcome(edit: number, end: end)
    }

    // MARK: Values

    /// [change] as the note writes it: two JSON strings, or `null`, with
    /// ` → ` between. A JSON string ends at its first unescaped quote, so
    /// an arrow or a dash inside a command reads back whole.
    static func values(_ change: RoutineEditChange) -> String {
        json(change.was) + arrow + json(change.now)
    }

    /// The change [said] writes, nil when it is not two values with an
    /// arrow between.
    static func change(_ said: String) -> RoutineEditChange? {
        guard let (was, rest) = value(said[...]), rest.hasPrefix(arrow),
            let (now, tail) = value(rest.dropFirst(arrow.count)), tail.isEmpty
        else { return nil }
        return RoutineEditChange(was: was, now: now)
    }

    private static func json(_ value: String?) -> String {
        guard let value,
            let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
            let written = String(data: data, encoding: .utf8)
        else { return "null" }
        return written
    }

    /// The value at the head of [text] and what follows it.
    private static func value(_ text: Substring) -> (String?, Substring)? {
        if text.hasPrefix("null") { return (nil, text.dropFirst(4)) }
        guard text.first == "\"" else { return nil }
        var index = text.index(after: text.startIndex)
        var escaped = false
        while index < text.endIndex {
            let character = text[index]
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                let end = text.index(after: index)
                guard
                    let value = try? JSONSerialization.jsonObject(
                        with: Data(text[..<end].utf8), options: [.fragmentsAllowed]) as? String
                else { return nil }
                return (value, text[end...])
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func word(_ decision: RoutineEditDecision) -> String {
        decision == .accept ? "accepted" : "rejected"
    }

    private static func decision(_ word: String) -> RoutineEditDecision? {
        switch word {
        case "accepted": .accept
        case "rejected": .reject
        default: nil
        }
    }

    // The name ends at the first `: `, as an offer's does.
    private static func name(_ by: String) -> String { line(by).replacingOccurrences(of: ": ", with: " - ") }

    private static func line(_ text: String) -> String {
        TrackerFormat.singleLine(text).trimmingCharacters(in: .whitespaces)
    }

    private static func groups(_ pattern: NSRegularExpression, _ text: String) -> [String]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static let arrow = " → "
    private static let sessionPrefix = "session: "
    private static let recommendPrefix = "recommend: "
    private static let verdictPrefix = "verdict: "
    private static let basePrefix = "base: "
    private static let titlePrefix = "title: "
    private static let setPrefix = "set "
    private static let scriptPrefix = "script: "
    private static let textLine = "text:"
    private static let editPattern = try! NSRegularExpression(pattern: #"^edit ([1-9][0-9]{0,8}) by (.+?): (.*)$"#)
    private static let endPattern = try! NSRegularExpression(
        pattern: #"^edit ([1-9][0-9]{0,8}) ((?:decided by|replaced by|lapsed:) ?.+)$"#)
    private static let ownerPattern = try! NSRegularExpression(pattern: #"^decided by the owner: (accepted|rejected)$"#)
    private static let wordPattern = try! NSRegularExpression(
        pattern: #"^decided by (.+?) on the owner's word: (accepted|rejected)$"#)
    private static let replacedPattern = try! NSRegularExpression(pattern: #"^replaced by edit ([1-9][0-9]{0,8})$"#)
}

extension TrackerDocument {
    /// The number of the edit that waits for the owner, nil when none
    /// does: a periodic task holds one at a time.
    var openEdit: Int? { offers.filter { $0.value == .edit }.keys.min() }
}

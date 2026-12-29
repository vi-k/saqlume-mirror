#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// What is wrong in the settings file, as the window tells the owner of it
/// (task 558): the first mistake and how many there are. Never the whole
/// list: a snapshot past a megabyte does not reach the window.
struct SettingsProblems: Codable, Equatable, Sendable {
    /// What the setting may be, for the window to say in its language.
    struct Allowed: Codable, Equatable, Sendable {
        let kind: String
        var from: Double?
        var to: Double?
        var options: [String]?
        var longest: Int?
        var step: Int?

        init(_ allowed: SettingKind) {
            switch allowed {
            case let .integer(range):
                kind = "integer"
                (from, to) = (Double(range.lowerBound), Double(range.upperBound))
            case let .number(range):
                kind = "number"
                (from, to) = (range.lowerBound, range.upperBound)
            case .flag: kind = "flag"
            case let .choice(options):
                kind = "choice"
                self.options = options
            case let .text(longest):
                kind = "text"
                self.longest = longest
            case let .steps(range, step):
                kind = "steps"
                (from, to) = (Double(range.lowerBound), Double(range.upperBound))
                self.step = step
            case let .parts(names):
                kind = "parts"
                options = names
            case let .chartRows(charts, rows):
                kind = "chart_rows"
                options = charts
                to = Double(rows.count)
            case .logins: kind = "logins"
            case .colours: kind = "colours"
            case .shortcut: kind = "shortcut"
            }
        }
    }

    static let longestShown = 80

    /// The same for the same mistakes wherever they stand in the file: an edit
    /// of another line calls nobody again.
    let id: String
    let count: Int
    let kind: String
    var line: Int?
    var key: String?
    var found: String?
    /// The value that stays in force.
    var kept: String?
    var allowed: Allowed?
    /// What the setting waits for (`SettingNeed`).
    var needs: String?
    /// The setting this one does not go with, the value it has in the file and
    /// the one in force, and which side of it this one has to be on
    /// (`SettingPair.Side`).
    var other: String?
    var otherFound: String?
    var otherKept: String?
    var side: String?
    /// Whether a window has shown the banner.
    var announced = false

    /// Nil when the file is in order.
    init?(_ settled: SettingsReading.Settled, values: SettingValues, announced: String?) {
        if let trouble = settled.trouble {
            id = Self.digest([trouble.words])
            count = 1
            kind = "file"
        } else {
            let problems = settled.reading.problems
            guard let first = problems.first else { return nil }
            id = Self.digest(problems.map { "\($0.kind.name) \($0.key ?? "") \($0.found ?? "")" })
            count = problems.count
            kind = first.kind.name
            line = first.line
            key = first.key.map(Self.short)
            found = first.found.map(Self.short)
            if let key = first.key {
                switch first.kind {
                case .notAllowed:
                    kept = values.value(of: key).map { Self.short($0.literal) }
                    allowed = values.catalog[key].map { Allowed($0.kind(values.catalog.host)) }
                case .malformed: kept = values.value(of: key).map { Self.short($0.literal) }
                case .needs(let need): needs = need.rawValue
                case let .against(other, value, side):
                    kept = values.value(of: key).map { Self.short($0.literal) }
                    self.other = other
                    otherFound = Self.short(value.literal)
                    otherKept = values.value(of: other).map { Self.short($0.literal) }
                    self.side = side.rawValue
                case let .taken(other):
                    kept = values.value(of: key).map { Self.short($0.literal) }
                    self.other = other
                case .unknown, .repeated, .ownerOnly: break
                }
            }
        }
        self.announced = id == announced
    }

    private static func short(_ text: String) -> String {
        text.count <= longestShown ? text : text.prefix(longestShown - 1) + "…"
    }

    static func digest(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\n").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

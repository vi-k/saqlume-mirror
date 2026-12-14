import Foundation

/// When a periodic task of the tracker runs again (task 84, «Формат» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): an interval after
/// a run ended, or a time of day on some days of the week in a zone.
///
/// Written in a task's header as `rule`, the zone of a time of day as
/// `zone`: `every 30m`, `every 2h`, `every 1d`; `at 03:00 daily`,
/// `at 09:30 mon,wed,fri`.
enum PeriodicRule: Equatable, Sendable {
    /// So many seconds after a run ended; never under [minimumInterval].
    case every(seconds: Int)
    /// The first [hour]:[minute] after a run ended, on one of [days], in
    /// [zone] (an IANA identifier).
    case at(hour: Int, minute: Int, days: Set<PeriodicWeekday>, zone: String)

    /// The shortest interval: a check more often than this is no cheaper,
    /// and mail every minute is watching.
    static let minimumInterval = 5 * 60

    /// The nearest a run may put the next run off to, from now.
    static let shortestShift: TimeInterval = 60
    /// The furthest.
    static let longestShift: TimeInterval = 30 * 24 * 3600

    /// [text] read as a rule, [zone] the zone of a time of day; an [every]
    /// rule needs none and keeps none.
    static func parse(_ text: String, zone: String?) -> Result<PeriodicRule, PeriodicRuleError> {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let kind = words.first else { return .failure(.unreadable) }
        switch kind {
        case "every":
            guard words.count == 2, let seconds = interval(words[1]) else {
                return .failure(.unreadable)
            }
            guard seconds >= minimumInterval else { return .failure(.tooOften) }
            return .success(.every(seconds: seconds))
        case "at":
            guard words.count == 3, let (hour, minute) = clock(words[1]) else {
                return .failure(.unreadable)
            }
            guard let days = weekdays(words[2]) else { return .failure(.unknownDay) }
            guard let zone, !zone.isEmpty else { return .failure(.noZone) }
            guard TimeZone(identifier: zone) != nil else { return .failure(.unknownZone) }
            return .success(.at(hour: hour, minute: minute, days: days, zone: zone))
        default:
            return .failure(.unreadable)
        }
    }

    /// The rule as its header writes it, without the zone.
    var text: String {
        switch self {
        case .every(let seconds):
            if seconds % 86_400 == 0 { return "every \(seconds / 86_400)d" }
            if seconds % 3600 == 0 { return "every \(seconds / 3600)h" }
            return "every \(seconds / 60)m"
        case .at(let hour, let minute, let days, _):
            let time = String(format: "%02d:%02d", hour, minute)
            let said = days.count == PeriodicWeekday.allCases.count
                ? "daily"
                : PeriodicWeekday.allCases.filter(days.contains).map(\.rawValue)
                    .joined(separator: ",")
            return "at \(time) \(said)"
        }
    }

    /// The zone the header writes beside the rule: a time of day's, none
    /// for an interval.
    var zone: String? {
        if case .at(_, _, _, let zone) = self { return zone }
        return nil
    }

    /// When the task runs next, a run having ended at [end]. An interval
    /// counts from the end; a time of day is the first such moment after
    /// it on one of its days, by the calendar of its zone: an hour said
    /// twice in autumn is taken the first time, an hour the spring skips
    /// is the first moment after the gap (`Calendar.nextDate`,
    /// `.nextTime`, `.first`).
    func next(after end: Date) -> Date {
        switch self {
        case .every(let seconds):
            return end.addingTimeInterval(TimeInterval(seconds))
        case .at(let hour, let minute, let days, let zone):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
            var after = end
            // Eight tries reach every weekday at least once.
            for _ in 0..<8 {
                guard let moment = calendar.nextDate(
                    after: after,
                    matching: DateComponents(hour: hour, minute: minute),
                    matchingPolicy: .nextTime,
                    repeatedTimePolicy: .first,
                    direction: .forward)
                else { break }
                let weekday = calendar.component(.weekday, from: moment)
                if let day = PeriodicWeekday(calendarWeekday: weekday), days.contains(day) {
                    return moment
                }
                after = moment
            }
            // Unreachable for a rule [parse] gave: it has a day.
            return end.addingTimeInterval(86_400)
        }
    }

    /// Whether a run may put the next run off to [proposed], it being
    /// [now]: no sooner than a minute, no later than thirty days.
    static func shiftAllowed(_ proposed: Date, now: Date) -> Bool {
        let ahead = proposed.timeIntervalSince(now)
        return ahead >= shortestShift && ahead <= longestShift
    }

    private static func interval(_ word: String) -> Int? {
        guard let unit = word.last, let count = Int(word.dropLast()), count > 0 else {
            return nil
        }
        switch unit {
        case "m": return count * 60
        case "h": return count * 3600
        case "d": return count * 86_400
        default: return nil
        }
    }

    private static func clock(_ word: String) -> (Int, Int)? {
        let parts = word.split(separator: ":")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
            let hour = Int(parts[0]), let minute = Int(parts[1]),
            (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return (hour, minute)
    }

    private static func weekdays(_ word: String) -> Set<PeriodicWeekday>? {
        if word == "daily" { return Set(PeriodicWeekday.allCases) }
        var days: Set<PeriodicWeekday> = []
        for name in word.split(separator: ",") {
            guard let day = PeriodicWeekday(rawValue: String(name)) else { return nil }
            days.insert(day)
        }
        return days.isEmpty ? nil : days
    }
}

/// A day of the week a time-of-day rule runs on.
enum PeriodicWeekday: String, CaseIterable, Sendable {
    case mon, tue, wed, thu, fri, sat, sun

    /// The day `Calendar` numbers [weekday], Sunday being 1.
    init?(calendarWeekday weekday: Int) {
        switch weekday {
        case 1: self = .sun
        case 2: self = .mon
        case 3: self = .tue
        case 4: self = .wed
        case 5: self = .thu
        case 6: self = .fri
        case 7: self = .sat
        default: return nil
        }
    }
}

/// Why a rule was refused: the words the owner sees come from the window,
/// by these codes.
enum PeriodicRuleError: String, Error, Equatable, Sendable {
    /// Neither `every N(m|h|d)` nor `at HH:MM days`.
    case unreadable = "periodic_rule_unreadable"
    /// An interval under five minutes.
    case tooOften = "periodic_rule_too_often"
    /// A day that is not `mon`…`sun` or `daily`.
    case unknownDay = "periodic_rule_unknown_day"
    /// A time of day without its zone.
    case noZone = "periodic_rule_no_zone"
    /// A zone the system does not know.
    case unknownZone = "periodic_rule_unknown_zone"
}

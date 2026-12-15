import Foundation

/// When a periodic task of the tracker runs again (task 84, «Формат» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): an interval after
/// a run ended, or a time of day in a zone, on some days of the week or on
/// a day of every month (task 335).
///
/// Written in a task's header as `rule`, the zone of a time of day as
/// `zone`: `every 30m`, `every 2h`, `every 1d`; `at 03:00 daily`,
/// `at 09:30 mon,wed,fri`; `at 09:00 monthly 15`.
enum PeriodicRule: Equatable, Sendable {
    /// So many seconds after a run ended; never under [minimumInterval].
    case every(seconds: Int)
    /// The first [hour]:[minute] after a run ended, on one of [days], in
    /// [zone] (an IANA identifier).
    case at(hour: Int, minute: Int, days: PeriodicDays, zone: String)

    /// The shortest interval: a check more often than this is no cheaper,
    /// and mail every minute is watching.
    static let minimumInterval = 5 * 60

    /// The nearest a run may put the next run off to, from now.
    static let shortestShift: TimeInterval = 60
    /// The furthest: past the next run of a rule once a month (task 335).
    static let longestShift: TimeInterval = 90 * 24 * 3600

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
            guard words.count >= 3, let (hour, minute) = clock(words[1]) else {
                return .failure(.unreadable)
            }
            let days: PeriodicDays
            switch PeriodicDays.parse(Array(words[2...])) {
            case .success(let read): days = read
            case .failure(let error): return .failure(error)
            }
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
            return "at \(String(format: "%02d:%02d", hour, minute)) \(days.text)"
        }
    }

    /// The zone the header writes beside the rule: a time of day's, none
    /// for an interval.
    var zone: String? {
        if case .at(_, _, _, let zone) = self { return zone }
        return nil
    }

    /// When the task runs next, a run having ended at [end]. An interval
    /// counts from the end; a time of day is the first such moment after it
    /// on one of its days, by the calendar of its zone: an hour said twice in
    /// autumn is taken the first time, an hour the spring skips is the first
    /// moment after the gap, which may be the next day's first.
    func next(after end: Date) -> Date {
        switch self {
        case .every(let seconds):
            return end.addingTimeInterval(TimeInterval(seconds))
        case .at(let hour, let minute, let days, let zone):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
            let today = calendar.startOfDay(for: end)
            // The longest wait is a month of 31 days.
            for ahead in 0...31 {
                guard let later = calendar.date(byAdding: .day, value: ahead, to: today),
                    let morrow = calendar.date(byAdding: .day, value: ahead + 1, to: today)
                else { break }
                let day = calendar.startOfDay(for: later)
                guard days.contain(day, in: calendar),
                    let found = calendar.nextDate(
                        after: day.addingTimeInterval(-1),
                        matching: DateComponents(hour: hour, minute: minute),
                        matchingPolicy: .nextTime,
                        repeatedTimePolicy: .first,
                        direction: .forward)
                else { continue }
                // Over a gap that ends the day `nextDate` finds the time of
                // the day after it.
                let moment = min(found, calendar.startOfDay(for: morrow))
                if moment > end { return moment }
            }
            // Unreachable for a rule [parse] gave: it has a day.
            return end.addingTimeInterval(86_400)
        }
    }

    /// Whether a run may put the next run off to [proposed], it being
    /// [now]: no sooner than a minute, no later than ninety days.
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
}

/// The days a time-of-day rule runs on.
enum PeriodicDays: Equatable, Sendable {
    case week(Set<PeriodicWeekday>)
    /// One day of every month, 1 to 31; a month without it has its last day
    /// instead, so that no month is passed over (task 335).
    case month(Int)

    /// The word before the day of a month.
    private static let monthly = "monthly"

    /// The [words] of a rule after its time, at least one: `daily`, days of
    /// the week joined with commas, or `monthly` and a day.
    static func parse(_ words: [String]) -> Result<PeriodicDays, PeriodicRuleError> {
        if words[0] == monthly {
            guard words.count == 2, let day = monthDay(words[1]) else { return .failure(.badMonthDay) }
            return .success(.month(day))
        }
        guard words.count == 1 else { return .failure(.unreadable) }
        if words[0] == "daily" { return .success(.week(Set(PeriodicWeekday.allCases))) }
        var days: Set<PeriodicWeekday> = []
        for name in words[0].split(separator: ",") {
            guard let day = PeriodicWeekday(rawValue: String(name)) else { return .failure(.unknownDay) }
            days.insert(day)
        }
        return days.isEmpty ? .failure(.unknownDay) : .success(.week(days))
    }

    /// The days as the rule writes them.
    var text: String {
        switch self {
        case .week(let days) where days.count == PeriodicWeekday.allCases.count: "daily"
        case .week(let days):
            PeriodicWeekday.allCases.filter(days.contains).map(\.rawValue).joined(separator: ",")
        case .month(let day): "\(Self.monthly) \(day)"
        }
    }

    /// Whether the rule runs on the day [moment] is in by [calendar].
    func contain(_ moment: Date, in calendar: Calendar) -> Bool {
        switch self {
        case .week(let days):
            let day = PeriodicWeekday(calendarWeekday: calendar.component(.weekday, from: moment))
            return day.map(days.contains) ?? false
        case .month(let day):
            let last = calendar.range(of: .day, in: .month, for: moment)?.count ?? 31
            return calendar.component(.day, from: moment) == min(day, last)
        }
    }

    /// One or two digits, 1 to 31: `Int` alone takes `+5` too.
    private static func monthDay(_ word: String) -> Int? {
        guard word.count <= 2, word.allSatisfy({ $0.isASCII && $0.isNumber }), let day = Int(word),
            (1...31).contains(day)
        else { return nil }
        return day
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
    /// Neither `every N(m|h|d)` nor `at HH:MM days`, the days those of the
    /// week or `monthly N`.
    case unreadable = "periodic_rule_unreadable"
    /// An interval under five minutes.
    case tooOften = "periodic_rule_too_often"
    /// A day that is not `mon`…`sun` or `daily`.
    case unknownDay = "periodic_rule_unknown_day"
    /// What follows `monthly` is not one day from 1 to 31 (task 335).
    case badMonthDay = "periodic_rule_bad_month_day"
    /// A time of day without its zone.
    case noZone = "periodic_rule_no_zone"
    /// A zone the system does not know.
    case unknownZone = "periodic_rule_unknown_zone"
}

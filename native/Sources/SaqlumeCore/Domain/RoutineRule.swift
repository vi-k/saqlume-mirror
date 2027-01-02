import Foundation

/// When a periodic task of the tracker runs again (task 84, «Формат» of
/// `docs/records/2026-12-13-periodic-tasks-design.md`): an interval after
/// a run ended, or a time of day in a zone, on some days of the week or on
/// a day of every month (task 335); or once, at a moment of a day (task
/// 393, `docs/records/2026-12-16-routines-design.md`); or never by itself,
/// only when started (task 522,
/// `docs/records/2026-12-26-manual-routine-design.md`); or when something
/// happens (task 383, `docs/records/2027-01-02-routine-events-design.md`).
///
/// Written in a task's header as `rule`, the zone of a time of day as
/// `zone`: `every 30m`, `every 2h`, `every 1d`; `at 03:00 daily`,
/// `at 09:30 mon,wed,fri`; `at 09:00 monthly 15`; `once 2026-12-20 09:00`;
/// `manual`; `on low_power_mode:began,ended apart 1h`.
enum RoutineRule: Equatable, Sendable {
    /// So many seconds after a run ended; never under [minimumInterval].
    case every(seconds: Int)
    /// The first [hour]:[minute] after a run ended, on one of [days], in
    /// [zone] (an IANA identifier).
    case at(hour: Int, minute: Int, days: RoutineDays, zone: String)
    /// Once, at [moment] by the wall clock of [zone].
    case once(RoutineWallTime, zone: String)
    /// Only by the owner's press, a session or an outer trigger: no moment
    /// of its own.
    case manual
    /// When one of these happens, no sooner after a run than they say.
    case on(RoutineEvents)

    /// The shortest interval a rule can be read with: the schedule is looked
    /// at once a minute.
    static let minimumInterval = 60
    /// The longest text of a rule the window or a tool may send, in bytes:
    /// one on every event with every moment is under a third of it, and more
    /// kinds of events are to come (task 383).
    static let longest = 2_048
    /// The shortest a new rule may have unless the owner sets another
    /// (`routines.min_interval`): a check more often than this is no cheaper,
    /// and mail every minute is watching.
    static let leastInterval = 5 * 60

    /// Whether the rule runs more often than every `least` seconds.
    func isMoreOften(than least: Int) -> Bool {
        switch self {
        case let .every(seconds): seconds < least
        case let .on(events): events.apart.map { $0 < least } ?? false
        case .at, .once, .manual: false
        }
    }

    /// The nearest a run may put the next run off to, from now.
    static let shortestShift: TimeInterval = 60
    /// The furthest: past the next run of a rule once a month (task 335).
    static let longestShift: TimeInterval = 90 * 24 * 3600

    /// [text] read as a rule, [zone] the zone of a time of day; an [every]
    /// rule needs none and keeps none.
    static func parse(_ text: String, zone: String?) -> Result<RoutineRule, RoutineRuleError> {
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
            let days: RoutineDays
            switch RoutineDays.parse(Array(words[2...])) {
            case .success(let read): days = read
            case .failure(let error): return .failure(error)
            }
            guard let zone, !zone.isEmpty else { return .failure(.noZone) }
            guard TimeZone(identifier: zone) != nil else { return .failure(.unknownZone) }
            return .success(.at(hour: hour, minute: minute, days: days, zone: zone))
        case "once":
            guard words.count == 3, let day = RoutineWallTime.day(words[1]),
                let (hour, minute) = clock(words[2])
            else { return .failure(.unreadable) }
            guard let zone, !zone.isEmpty else { return .failure(.noZone) }
            guard TimeZone(identifier: zone) != nil else { return .failure(.unknownZone) }
            return .success(
                .once(
                    RoutineWallTime(
                        year: day.year, month: day.month, day: day.day, hour: hour, minute: minute),
                    zone: zone))
        case Self.manualWord:
            return words.count == 1 ? .success(.manual) : .failure(.unreadable)
        case Self.eventWord:
            return RoutineEvents.parse(Array(words[1...])).map(RoutineRule.on)
        default:
            return .failure(.unreadable)
        }
    }

    /// What a rule on events begins with.
    static let eventWord = "on"

    /// The whole rule of a routine started by hand, as its header writes it.
    static let manualWord = "manual"

    /// The rule as its header writes it, without the zone.
    var text: String {
        switch self {
        case .every(let seconds):
            return "every \(Self.intervalText(seconds))"
        case .at(let hour, let minute, let days, _):
            return "at \(String(format: "%02d:%02d", hour, minute)) \(days.text)"
        case .once(let moment, _):
            return "once \(moment.text)"
        case .manual:
            return Self.manualWord
        case .on(let events):
            return "\(Self.eventWord) \(events.text)"
        }
    }

    /// [seconds] as a rule writes an interval: `2h`.
    static func intervalText(_ seconds: Int) -> String {
        if seconds % 86_400 == 0 { return "\(seconds / 86_400)d" }
        if seconds % 3600 == 0 { return "\(seconds / 3600)h" }
        return "\(seconds / 60)m"
    }

    /// Whether the rule never runs by itself.
    var isManual: Bool { self == .manual }

    /// The events the rule waits for; none for any other.
    var events: RoutineEvents? {
        if case .on(let events) = self { events } else { nil }
    }

    /// Whether the rule runs once only.
    var isOnce: Bool {
        if case .once = self { return true }
        return false
    }

    /// The moment a rule of one run runs at; none for the others.
    var onceMoment: Date? {
        guard case .once(let moment, let zone) = self else { return nil }
        return moment.date(in: zone)
    }

    /// Whether [self] is a rule of one run whose moment is not after [now]:
    /// such a rule is not taken when set (`routine_rule_past`).
    func isPast(now: Date) -> Bool {
        guard let moment = onceMoment else { return false }
        return moment <= now
    }

    /// The zone the header writes beside the rule: a time of day's, none
    /// for an interval or a rule with no moment.
    var zone: String? {
        switch self {
        case .every, .manual, .on: nil
        case .at(_, _, _, let zone), .once(_, let zone): zone
        }
    }

    /// When the task runs next, a run having ended at [end]. An interval
    /// counts from the end; a time of day is the first such moment after it
    /// on one of its days, by the calendar of its zone: an hour said twice in
    /// autumn is taken the first time, an hour the spring skips is the first
    /// moment after the gap, which may be the next day's first. A rule of
    /// one run has its moment while it is after [end], and none after it; a
    /// manual one and one on events have none ever.
    func next(after end: Date) -> Date? {
        switch self {
        case .manual, .on:
            return nil
        case .once:
            guard let moment = onceMoment, moment > end else { return nil }
            return moment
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

    static func interval(_ word: String) -> Int? {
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

    fileprivate static func clock(_ word: String) -> (Int, Int)? {
        let parts = word.split(separator: ":")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
            let hour = Int(parts[0]), let minute = Int(parts[1]),
            (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return (hour, minute)
    }
}

/// A moment by the wall clock of a zone, as a rule of one run writes it:
/// `2026-12-20 09:00`.
struct RoutineWallTime: Equatable, Sendable {
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int

    /// The moment as the rule writes it.
    var text: String {
        String(format: "%04d-%02d-%02d %02d:%02d", year, month, day, hour, minute)
    }

    /// The moment in [zone]: an hour said twice in autumn is taken the first
    /// time, an hour the spring skips is the first moment after the gap, as
    /// a time of day of [RoutineRule.at] is.
    func date(in zone: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        guard
            let dayStart = calendar.date(
                from: DateComponents(year: year, month: month, day: day)),
            let morrow = calendar.date(byAdding: .day, value: 1, to: dayStart),
            let found = calendar.nextDate(
                after: dayStart.addingTimeInterval(-1),
                matching: DateComponents(hour: hour, minute: minute),
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first,
                direction: .forward)
        else { return nil }
        return min(found, calendar.startOfDay(for: morrow))
    }

    /// A day written `YYYY-MM-DD`, one the calendar has: no 31st of April.
    static func day(_ word: String) -> (year: Int, month: Int, day: Int)? {
        let parts = word.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
            (1...12).contains(month), day >= 1
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
            let length = calendar.range(of: .day, in: .month, for: first)?.count,
            day <= length
        else { return nil }
        return (year, month, day)
    }
}

/// The days a time-of-day rule runs on.
enum RoutineDays: Equatable, Sendable {
    case week(Set<RoutineWeekday>)
    /// One day of every month, 1 to 31; a month without it has its last day
    /// instead, so that no month is passed over (task 335).
    case month(Int)

    /// The word before the day of a month.
    private static let monthly = "monthly"

    /// The [words] of a rule after its time, at least one: `daily`, days of
    /// the week joined with commas, or `monthly` and a day.
    static func parse(_ words: [String]) -> Result<RoutineDays, RoutineRuleError> {
        if words[0] == monthly {
            guard words.count == 2, let day = monthDay(words[1]) else { return .failure(.badMonthDay) }
            return .success(.month(day))
        }
        guard words.count == 1 else { return .failure(.unreadable) }
        if words[0] == "daily" { return .success(.week(Set(RoutineWeekday.allCases))) }
        var days: Set<RoutineWeekday> = []
        for name in words[0].split(separator: ",") {
            guard let day = RoutineWeekday(rawValue: String(name)) else { return .failure(.unknownDay) }
            days.insert(day)
        }
        return days.isEmpty ? .failure(.unknownDay) : .success(.week(days))
    }

    /// The days as the rule writes them.
    var text: String {
        switch self {
        case .week(let days) where days.count == RoutineWeekday.allCases.count: "daily"
        case .week(let days):
            RoutineWeekday.allCases.filter(days.contains).map(\.rawValue).joined(separator: ",")
        case .month(let day): "\(Self.monthly) \(day)"
        }
    }

    /// Whether the rule runs on the day [moment] is in by [calendar].
    func contain(_ moment: Date, in calendar: Calendar) -> Bool {
        switch self {
        case .week(let days):
            let day = RoutineWeekday(calendarWeekday: calendar.component(.weekday, from: moment))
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
enum RoutineWeekday: String, CaseIterable, Sendable {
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
enum RoutineRuleError: String, Error, Equatable, Sendable {
    /// Neither `every N(m|h|d)`, `at HH:MM days`, the days those of the
    /// week or `monthly N`, nor `once YYYY-MM-DD HH:MM`, nor `manual`, nor
    /// `on <event>:<moments>`.
    case unreadable = "routine_rule_unreadable"
    /// An interval under five minutes.
    case tooOften = "routine_rule_too_often"
    /// A day that is not `mon`…`sun` or `daily`.
    case unknownDay = "routine_rule_unknown_day"
    /// What follows `monthly` is not one day from 1 to 31 (task 335).
    case badMonthDay = "routine_rule_bad_month_day"
    /// A time of day without its zone.
    case noZone = "routine_rule_no_zone"
    /// A zone the system does not know.
    case unknownZone = "routine_rule_unknown_zone"
    /// A rule of one run set to a moment not after now (task 393).
    case past = "routine_rule_past"
    /// `on` with no event after it (task 383).
    case noEvent = "routine_rule_no_event"
    /// An event that is not of `RoutineEventKind.all`.
    case unknownEvent = "routine_rule_unknown_event"
    /// A moment the event does not have, or none said.
    case badMoment = "routine_rule_bad_moment"
}

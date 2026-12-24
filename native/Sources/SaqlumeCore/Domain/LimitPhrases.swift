import Foundation

/// The sentences about the limits of Claude and codex (task 446): whose limit,
/// which, how much of it is used and when it resets.
///
/// Apart from `RulePhrasebook`, which calls it, for the one thing these have
/// and no other sentence does: a moment ahead, said by the reader's clock.
enum LimitPhrases {
    /// The day of the reset is left out when it is the day the sentence is
    /// read. With no such day it is always said: the sentence of the record
    /// must not change at midnight.
    static func sentence(
        _ reason: RuleReason,
        measurements: [RuleMeasurement],
        language: AppLanguage.Resolved,
        read: RulePhrasebook.ReadingMoment
    ) -> String {
        let limit = reason.limit.flatMap(LimitKind.init(wire:))
        let used = measurements.first { $0.subject == .limitUsed }?.text(in: language)
        let resets = reason.until.map {
            moment(Date(timeIntervalSince1970: $0), language: language, read: read)
        }
        switch language {
        case .en:
            return "\(reason.program ?? "Claude (shared login)"): "
                + english(reason.code, limit, used: used ?? "unknown", resets: resets)
        case .ru:
            return "\(reason.program ?? "Claude (общий вход)"): "
                + russian(reason.code, limit, used: used ?? "неизвестно", resets: resets)
        }
    }

    /// What a call is headed with, in the banner and in Telegram.
    static func title(_ call: LimitCall, language: AppLanguage.Resolved) -> String {
        let used = call.facts.first?.measurements.first?.number ?? 0
        switch language {
        case .en:
            return switch call.kind {
            case .low: "Limit running out"
            case .critical: used < 100 ? "Limit almost used up" : "Limit used up"
            case .reset: "Limit reset"
            }
        case .ru:
            return switch call.kind {
            case .low: "Лимит на исходе"
            case .critical: used < 100 ? "Лимит почти кончился" : "Лимит кончился"
            case .reset: "Лимит сброшен"
            }
        }
    }

    private static func english(
        _ code: RuleReasonCode, _ limit: LimitKind?, used: String, resets: String?
    ) -> String {
        let name = switch limit {
        case .fiveHour: "the five-hour limit"
        case .sevenDay: "the weekly limit"
        case let .model(model): "the weekly limit of \(model)"
        case nil: "the limit"
        }
        return switch code {
        case .limitReset: "\(name) has reset, it was \(used) used"
        case .limitEased: "\(name) is no longer near its end"
        default: "\(name) is \(used) used" + (resets.map { ", resets \($0)" } ?? "")
        }
    }

    private static func russian(
        _ code: RuleReasonCode, _ limit: LimitKind?, used: String, resets: String?
    ) -> String {
        // The noun, and the ending its participles take.
        let (name, ending) = switch limit {
        case .fiveHour: ("пять часов", "ы")
        case .sevenDay: ("неделя", "а")
        case let .model(model): ("недельный лимит \(model)", "")
        case nil: ("лимит", "")
        }
        return switch code {
        case .limitReset:
            "\(name) сброшен\(ending), было занято \(used)"
        case .limitEased: "\(name) больше не на исходе"
        default: "\(name) занят\(ending) на \(used)" + (resets.map { ", сброс \($0)" } ?? "")
        }
    }

    /// «24 декабря в 14:00», «в 14:00» today; «Dec 24 at 14:00».
    private static func moment(
        _ date: Date, language: AppLanguage.Resolved, read: RulePhrasebook.ReadingMoment
    ) -> String {
        // The names of the months are the Gregorian ones, whatever calendar
        // the owner's Mac counts by: another has thirteen of them.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = read.calendar.timeZone
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        let clock = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let isToday = read.now.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        let month = (parts.month ?? 1) - 1
        switch language {
        case .en:
            return isToday ? "at \(clock)" : "\(englishMonths[month]) \(parts.day ?? 0) at \(clock)"
        case .ru:
            return isToday ? "в \(clock)" : "\(parts.day ?? 0) \(russianMonths[month]) в \(clock)"
        }
    }

    private static let englishMonths = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]
    private static let russianMonths = [
        "января", "февраля", "марта", "апреля", "мая", "июня",
        "июля", "августа", "сентября", "октября", "ноября", "декабря",
    ]
}

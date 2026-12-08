import Foundation

/// A length of time said in words, in the language the owner reads.
///
/// One place rather than two. The rule phrasebook and the Telegram phrasebook
/// each carried their own copy of these three functions, identical to the line,
/// and a closed vocabulary held in two places is the shape this project has
/// already been bitten by: nothing falls over when the copies drift, the owner
/// simply reads two different sentences about the same thing. Here they read the
/// same one.
///
/// The panel is the third reader and it is not a copy either: it says the same
/// thing from `durationUnderMinute` in `lib/l10n/*.arb`, which is where the
/// wording below came from.
enum SpokenSpan {
    /// Anything shorter than a minute, said rather than rounded away.
    ///
    /// Zero minutes is a real reading, not a missing one: a rule opens once its
    /// window is crossed and the engine measures the hold back from the moment
    /// the crossing began, so an outage barely longer than the window has held
    /// for less than a minute by the time it clears. Written as a whole number
    /// that came out «0 минут», which says nothing happened — and the owner had
    /// just watched it happen.
    /// A stretch of seconds said in whole minutes.
    ///
    /// The entry point for everything that has a length rather than a count of
    /// minutes to begin with, so that dividing by sixty happens here and not at
    /// six call sites that did it differently. Two of them floored and one
    /// rounded, and the floor is what said «длилось 2 минуты» under an incident
    /// that ran two minutes fifty-eight.
    static func said(seconds: TimeInterval, language: AppLanguage.Resolved) -> String {
        // Asked before rounding, because rounding is what would swallow it: fifty
        // nine seconds is a minute to the nearest one and no minute at all to the
        // owner, who watched it happen.
        guard seconds >= 60 else { return underAMinute(language) }
        return said(minutes: minutes(seconds: seconds), language: language)
    }

    /// The same arithmetic for a number that travels rather than a phrase that is
    /// read — the minutes a reason carries to the panel and to the other
    /// phrasebook.
    ///
    /// The nearest minute, not the one already finished: a minute that is 58
    /// seconds old is nearer the next than the last, and throwing its seconds away
    /// took almost a whole minute off a three-minute incident.
    static func minutes(seconds: TimeInterval) -> Int {
        max(Int((seconds / 60).rounded()), 0)
    }

    static func said(minutes: Int, language: AppLanguage.Resolved) -> String {
        guard minutes >= 1 else { return underAMinute(language) }
        switch language {
        case .en: return english(minutes)
        case .ru: return russian(minutes)
        }
    }

    private static func underAMinute(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "less than a minute"
        case .ru: "меньше минуты"
        }
    }

    private static func english(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    private static func russian(_ minutes: Int) -> String {
        guard minutes >= 60 else { return RussianGrammar.minutes(minutes) }
        let hours = minutes / 60
        let rest = minutes % 60
        let said = RussianGrammar.hours(hours)
        return rest == 0 ? said : said + " " + RussianGrammar.minutes(rest)
    }
}

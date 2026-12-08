import Foundation

/// Which form a Russian noun takes after a number.
///
/// Written out rather than taken from the platform's plural rules: the helper
/// picks its language from a setting, not from the locale the process started in,
/// so `NSLocalizedString` would decline for the wrong reader — and `launchd`
/// starts the helper with whatever locale it happens to have.
///
/// Whole words with their endings rather than `6178 с`. The abbreviation would
/// save these twenty lines at the cost of the text the owner reads on his phone
/// every day, and the table is written once and checked end to end by a case.
enum RussianGrammar {
    /// The four shapes a number puts a noun into. `fractional` is not a plural
    /// form at all — it is the genitive singular, which is what a fraction takes
    /// whatever its digits: «0,05 ядра» and «1,5 ядра», never «1,5 ядро».
    enum Form {
        case one
        case few
        case many
        case fractional
    }

    static func form(for value: Double) -> Form {
        guard value == value.rounded() else { return .fractional }
        let whole = Int(value.magnitude)
        // The second ten is the exception the last digit cannot see: eleven takes
        // the plural where one takes the singular, and so do twelve to fourteen.
        if whole % 100 >= 11, whole % 100 <= 14 { return .many }
        switch whole % 10 {
        case 1: return .one
        case 2...4: return .few
        default: return .many
        }
    }

    static func seconds(_ value: Double) -> String {
        say(value, "секунда", "секунды", "секунд", "секунды")
    }

    static func processes(_ value: Double) -> String {
        say(value, "процесс", "процесса", "процессов", "процесса")
    }

    /// The prepositional, after «в»: «в 1 процессе», «в 3 процессах».
    static func inProcesses(_ value: Double) -> String {
        "в " + say(value, "процессе", "процессах", "процессах", "процесса")
    }

    /// Adjective and noun move together, so they are chosen together rather than
    /// glued from two calls that could disagree.
    static func identicalDescendants(_ value: Double) -> String {
        say(
            value,
            "одинаковый потомок",
            "одинаковых потомка",
            "одинаковых потомков",
            "одинаковых потомка"
        )
    }

    static func activeAgents(_ value: Double) -> String {
        say(value, "активный агент", "активных агента", "активных агентов", "активных агента")
    }

    static func incidents(_ value: Double) -> String {
        say(value, "инцидент", "инцидента", "инцидентов", "инцидента")
    }

    static func hours(_ value: Int) -> String {
        say(Double(value), "час", "часа", "часов", "часа")
    }

    /// The accusative, because a duration takes it: «держит уже минуту», «уже две
    /// минуты», «уже сорок пять минут».
    static func minutes(_ value: Int) -> String {
        say(Double(value), "минуту", "минуты", "минут", "минуты")
    }

    private static func say(
        _ value: Double,
        _ one: String,
        _ few: String,
        _ many: String,
        _ fractional: String
    ) -> String {
        let word: String
        switch form(for: value) {
        case .one: word = one
        case .few: word = few
        case .many: word = many
        case .fractional: word = fractional
        }
        return "\(number(value)) \(word)"
    }

    /// A whole number is written without a fraction, and a fraction with two
    /// decimals and a comma — the same shape `RuleMeasurement` gives cores, so a
    /// sentence and the fact behind it print the same digits.
    private static func number(_ value: Double) -> String {
        guard value != value.rounded() else { return String(format: "%.0f", value) }
        return String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",")
    }
}

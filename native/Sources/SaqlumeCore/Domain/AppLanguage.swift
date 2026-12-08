import Foundation

/// What language Saqlume writes in, as the setting holds it.
///
/// `system` is a value the setting may hold and the composer may never see. The
/// same shape as `RuleSensitivity.Active`, and for the same reason recorded
/// there: handing a case that cannot occur down to the code that phrases
/// sentences would put a branch in it that no test could reach.
///
/// The language belongs to the reader, not to the process. A helper started by
/// `launchd` has whatever locale `launchd` had; the owner chose his in the panel.
enum AppLanguage: String, Codable, Equatable, Sendable, CaseIterable {
    case system
    case en
    case ru

    /// The languages a sentence may actually be written in.
    enum Resolved: String, Codable, Equatable, Sendable, CaseIterable {
        case en
        case ru
    }

    /// The language this setting names on its own, and `nil` for the one that
    /// names the machine instead of a language.
    var resolved: Resolved? {
        switch self {
        case .system: nil
        case .en: .en
        case .ru: .ru
        }
    }

    /// The language to write in, given what the machine says its owner reads.
    ///
    /// A list rather than one tag, because that is what the machine offers: an
    /// owner whose first language we have no words for and whose second we do
    /// should be read in his second, not in the English we fall back to when
    /// nothing matches at all.
    ///
    /// Matched on the language subtag alone. `ru-RU`, `ru-KZ` and `ru` are one
    /// language here, and a region we have no words for is not a reason to
    /// answer in English.
    func resolved(preferring preferredLanguages: [String]) -> Resolved {
        if let chosen = resolved { return chosen }
        for tag in preferredLanguages {
            let subtag = tag.split(separator: "-").first?.lowercased()
            if let subtag, let known = Resolved(rawValue: subtag) { return known }
        }
        return .en
    }
}

/// What the machine says its owner reads, behind a seam.
///
/// Named in the dependencies rather than read where it is needed, for the reason
/// the clock and the signal sender are: a suite that read the real preference
/// would go one language on the owner's machine and another on the runner, and
/// that is the one class of failure this project has already been caught by
/// twice.
protocol PreferredLanguageProviding: Sendable {
    var preferredLanguages: [String] { get }
}

struct DarwinPreferredLanguages: PreferredLanguageProviding {
    var preferredLanguages: [String] { Locale.preferredLanguages }
}

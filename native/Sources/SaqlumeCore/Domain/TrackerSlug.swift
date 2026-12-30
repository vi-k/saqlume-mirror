import Foundation

/// Folder-name slugs of tracker tasks: a transliterated, lowercase, dashed form
/// of the title.
enum TrackerSlug {
    static let longest = 40

    private static let table: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "e",
        "ж": "zh", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
        "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
        "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    /// Latin letters and digits stay, Cyrillic is transliterated, everything
    /// else becomes a dash; dashes collapse and the ends are trimmed. The result
    /// is at most `longest` characters, cut at a word boundary (a single longer
    /// word is cut hard). A title with nothing to keep gives "".
    static func make(_ title: String) -> String {
        var raw = ""
        for character in title.lowercased() {
            if let mapped = table[character] {
                raw += mapped
            } else if character.isASCII, character.isLetter || character.isNumber {
                raw.append(character)
            } else {
                raw.append("-")
            }
        }
        let words = raw.split(separator: "-").map(String.init)
        var slug = ""
        for word in words {
            let candidate = slug.isEmpty ? word : slug + "-" + word
            if candidate.count > longest {
                if slug.isEmpty { slug = String(word.prefix(longest)) }
                break
            }
            slug = candidate
        }
        return slug
    }
}

/// A tracker folder name: `<number>-<slug>` or `<number>`. The number has no
/// leading zeros; anything else in `.saqlume/tracker/` is not a task or an epic.
struct TrackerFolderName: Equatable, Sendable {
    let number: Int
    let slug: String?

    var name: String {
        guard let slug else { return String(number) }
        return "\(number)-\(slug)"
    }
}

extension TrackerFolderName {
    init?(_ name: String) {
        let digits = name.prefix { $0.isASCII && $0.isNumber }
        guard let first = digits.first, first != "0", let number = Int(digits) else {
            return nil
        }
        let rest = name.dropFirst(digits.count)
        if rest.isEmpty {
            self.init(number: number, slug: nil)
        } else if rest.first == "-", rest.count > 1 {
            self.init(number: number, slug: String(rest.dropFirst()))
        } else {
            return nil
        }
    }
}

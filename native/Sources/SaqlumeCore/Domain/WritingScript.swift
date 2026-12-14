import Foundation

/// The writing system a text's own words are in: Latin, Cyrillic, Greek,
/// Arabic and the rest, told apart by the blocks of Unicode their letters
/// stand in. What the stop guard compares an agent's last message with the
/// owner's by (`SummaryStopGuard`): a session that answered a message in
/// Cyrillic with one in Latin has drifted out of the owner's language
/// (2026-11-20, eight lines in English to an owner who writes in Russian).
///
/// Writing systems rather than languages: no list of languages to keep, and
/// nobody's language favoured — an owner who writes in Greek is held to
/// Greek as one who writes in Russian is held to Russian. Two languages of
/// one writing system are one here: that drift goes unseen.
///
/// Only prose is counted ([prose]): code, paths and addresses are in Latin
/// in every language, and an answer full of them is not in English for it.
/// Nor are quotes: an answer in Russian that quotes a rule in English is
/// still in Russian (the owner's task 57, 2026-12-01).
enum WritingScript {
    /// The fewest letters of prose a message must have to say what writing
    /// system it is in.
    static let fewestLetters = 12

    /// How much of a message's prose must be in one writing system for it
    /// to be that system's.
    static let mostOf = 0.7

    /// The writing system most of [text]'s prose is in, when it has enough
    /// of it and most of it is in one; nil otherwise.
    static func dominant(in text: String) -> String? {
        let counts = letters(in: text)
        let total = counts.values.reduce(0, +)
        guard total >= fewestLetters,
              let (script, count) = counts.max(by: { $0.value < $1.value }),
              Double(count) >= Double(total) * mostOf
        else { return nil }
        return script
    }

    /// The writing system the owner wrote [text] in, for the stop guard to
    /// hold the answer to, given the one the guard holds already ([held]).
    /// Its [dominant] one, unless that is Latin and the message has letters
    /// of another system too: Latin is what errors, logs and code are in
    /// whatever the language, and a few words in Russian before an error
    /// pasted in English said Latin, so the session's answer in Russian went
    /// back to be written again (task 154). Such a message keeps [held] when
    /// it has letters of it, Latin too; otherwise it says none, and in doubt
    /// the guard holds nothing. Names in Latin among words in another system
    /// are no doubt: that system is the owner's.
    static func owners(in text: String, held: String?) -> String? {
        guard let script = dominant(in: text) else { return nil }
        guard script == "Latin" else { return script }
        let others = letters(in: text).keys.filter { $0 != "Latin" }
        guard !others.isEmpty else { return script }
        if let held, others.contains(held) { return held }
        return held == "Latin" ? script : nil
    }

    /// How much of [text]'s prose is in [script], and how many letters of
    /// prose it has.
    static func share(of script: String, in text: String) -> (share: Double, letters: Int) {
        let counts = letters(in: text)
        let total = counts.values.reduce(0, +)
        guard total > 0 else { return (0, 0) }
        return (Double(counts[script] ?? 0) / Double(total), total)
    }

    /// The letters of [text]'s prose by writing system.
    static func letters(in text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for scalar in prose(text).unicodeScalars where scalar.properties.isAlphabetic {
            counts[of(scalar), default: 0] += 1
        }
        return counts
    }

    /// [text] without what is in Latin whatever the language: fenced and
    /// inline code, and every word with a slash, a colon, an underscore, a
    /// dot, a hyphen or a digit inside it, or a capital past its first
    /// letter — a path, an address, a branch, a name in code, a version. A
    /// word of prose with a hyphen goes with them: a few letters lost.
    /// Quotes go too, someone else's words: a line of a blockquote (`>`) and
    /// what stands between quotes on one line ([withoutQuotes]). Letters of
    /// a writing system with no spaces between words stay whatever stands
    /// beside them in a word ([pieces]).
    static func prose(_ text: String) -> String {
        var out = ""
        var inFence = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence || trimmed.hasPrefix(">") { continue }
            var inCode = false
            var kept = ""
            for character in line {
                if character == "`" {
                    inCode.toggle()
                    kept.append(" ")
                } else if !inCode {
                    kept.append(character)
                }
            }
            kept = withoutQuotes(kept)
            for word in kept.split(whereSeparator: { $0.isWhitespace }) {
                for (piece, spaceless) in pieces(of: word) {
                    if spaceless {
                        out += piece + " "
                        continue
                    }
                    let inner = piece.trimmingCharacters(in: .punctuationCharacters)
                    if inner.contains(where: { "/:_.\\-=<>".contains($0) || $0.isNumber }) { continue }
                    // A capital inside a word: a name in code, `MdRich`.
                    if inner.dropFirst().contains(where: { $0.isUppercase }),
                       inner.contains(where: { $0.isLowercase }) { continue }
                    out += inner + " "
                }
            }
        }
        return out
    }

    /// [word] cut where a writing system with no spaces between its words
    /// ([isSpaceless]) starts or ends: Chinese, Japanese and Thai write a
    /// phrase as one word, and a digit, a name in Latin or 一 and 什, which
    /// are numbers to Swift, took all of it (task 312). Their letters are
    /// prose whatever stands beside them, as no code is written in them; the
    /// rest of the word is judged by itself. A word with none of them is one
    /// piece.
    static func pieces(of word: Substring) -> [(piece: Substring, spaceless: Bool)] {
        guard word.unicodeScalars.contains(where: isSpaceless) else { return [(word, false)] }
        var pieces: [(piece: Substring, spaceless: Bool)] = []
        var start = word.startIndex
        var spaceless = false
        for index in word.indices {
            let here = word[index].unicodeScalars.first.map(isSpaceless) ?? false
            if index != start, here != spaceless {
                pieces.append((word[start ..< index], spaceless))
                start = index
            }
            if index == start { spaceless = here }
        }
        pieces.append((word[start...], spaceless))
        return pieces
    }

    /// Whether [scalar] is of a writing system that puts no spaces between
    /// its words: Han and the Japanese kana, Thai, Lao, Khmer and Myanmar.
    static func isSpaceless(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3040 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF: true
        case 0x0E00 ... 0x0EFF, 0x1000 ... 0x109F, 0x1780 ... 0x17FF: true
        default: false
        }
    }

    /// [line] without what stands between quotes: «…», with any quotes
    /// nested in it, „…“, “…” and straight "…". A mark without its pair
    /// keeps what follows it: an answer is not lost to a stray one. A
    /// straight mark right after a letter or a digit, or right before one,
    /// is no quote: `24"` is inches, and `24" … 27"` is not a quote.
    static func withoutQuotes(_ line: String) -> String {
        guard line.contains(where: { "«„“\"".contains($0) }) else { return line }
        var out = line
        // Innermost first, so that «a «b» c» goes whole.
        while true {
            let next = out.replacingOccurrences(of: "«[^«»]*»", with: " ", options: .regularExpression)
            if next == out { break }
            out = next
        }
        for pattern in ["„[^„“”]*[“”]", "“[^“”]*”", "(?<![\\p{L}\\p{N}])\"[^\"]*\"(?![\\p{L}\\p{N}])"] {
            out = out.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return out
    }

    /// The writing system of a letter: a name for the common ones, the
    /// number of its block of 128 for the rest.
    static func of(_ scalar: Unicode.Scalar) -> String {
        switch scalar.value {
        case 0x0041 ... 0x024F, 0x1E00 ... 0x1EFF, 0xFF21 ... 0xFF5A: "Latin"
        case 0x0370 ... 0x03FF, 0x1F00 ... 0x1FFF: "Greek"
        case 0x0400 ... 0x052F, 0x1C80 ... 0x1C8F, 0x2DE0 ... 0x2DFF, 0xA640 ... 0xA69F: "Cyrillic"
        case 0x0530 ... 0x058F: "Armenian"
        case 0x0590 ... 0x05FF: "Hebrew"
        case 0x0600 ... 0x06FF, 0x0750 ... 0x077F, 0x08A0 ... 0x08FF: "Arabic"
        case 0x0900 ... 0x097F: "Devanagari"
        case 0x0E00 ... 0x0E7F: "Thai"
        case 0x10A0 ... 0x10FF: "Georgian"
        case 0x1100 ... 0x11FF, 0x3130 ... 0x318F, 0xAC00 ... 0xD7AF: "Hangul"
        // Japanese writes its words in both kana and Han: one system here,
        // so that a message in Japanese is not taken for half of one.
        case 0x3040 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF: "Han"
        default: "block-\(scalar.value >> 7)"
        }
    }
}

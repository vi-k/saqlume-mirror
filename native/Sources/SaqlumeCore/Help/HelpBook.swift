import Foundation

/// The help on saqlume an agent answers the owner's questions by (task 624):
/// `README.md` and `README.ru.md`, which travel inside the app, cut into
/// topics. There is no second text that could fall behind the first.
///
/// A topic begins at a heading `##` or `###` outside a code block, at a
/// paragraph whose first words are bold and end in a full stop, a question
/// mark or a colon («**Explorer.** …»), and, in the section «What it does»
/// alone, at a point of its list whose first words are bold. It ends where the
/// next begins. Its key is made of its English name; the Russian topic takes
/// the key of the English one in the same place, so the two files keep the
/// same topics in the same order (`HelpBookTests`).
struct HelpBook: Equatable, Sendable {
    struct Topic: Equatable, Sendable {
        let key: String
        let title: String
        let text: String
    }

    /// The section every answer to «what can you do» is told by.
    static let overviewTitle = "In short"
    /// The section whose list is topics too.
    static let listTitle = "What it does"
    /// What the keys of the Linux files' topics begin with.
    static let linuxPrefix = "linux-"

    /// The short account, without its heading.
    let overview: String
    /// Every topic but the overview, in the files' order.
    let topics: [Topic]

    /// The book of [english] with, for a reader of Russian, [translated] in
    /// its place. A translation whose topics do not match the original's in
    /// number is not used: its keys would lead to other topics.
    init(english: String, translated: String? = nil, linux: (english: String, translated: String?)? = nil) {
        let main = Self.topics(english: english, translated: translated, prefix: "")
        overview = main.first { $0.original == Self.overviewTitle }?.topic.text ?? ""
        var all = main.filter { $0.original != Self.overviewTitle }.map(\.topic)
        if let linux {
            all += Self.topics(english: linux.english, translated: linux.translated, prefix: Self.linuxPrefix)
                .map(\.topic)
        }
        topics = all
    }

    /// The book in [directory], in [language]; nil where a file of it is not
    /// there. [linux]: with the topics of the Linux files.
    init?(directory: URL, language: AppLanguage.Resolved, linux: Bool) {
        func read(_ name: String) -> String? {
            try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
        }
        guard let english = read("README.md") else { return nil }
        var translated: String?
        if language == .ru {
            guard let russian = read("README.ru.md") else { return nil }
            translated = russian
        }
        var ofLinux: (String, String?)?
        if linux {
            guard let english = read("README.linux.md") else { return nil }
            ofLinux = (english, language == .ru ? read("README.linux.ru.md") : nil)
        }
        self.init(english: english, translated: translated, linux: ofLinux)
        guard !overview.isEmpty else { return nil }
    }

    func topic(_ key: String) -> Topic? { topics.first { $0.key == key } }

    // MARK: - Cutting

    private struct Piece {
        let title: String
        var lines: [Substring]
    }

    private static func topics(
        english: String, translated: String?, prefix: String
    ) -> [(original: String, topic: Topic)] {
        let originals = pieces(of: english, list: listTitle)
        // The list's section has its own name in the translation: the piece in
        // the place of the original's.
        let place = originals.firstIndex { $0.title == listTitle }
        let shown = translated.map { text -> [Piece] in
            let headings = pieces(of: text, list: nil)
            return pieces(of: text, list: place.flatMap { headings.indices.contains($0) ? headings[$0].title : nil })
        }
        let told = shown.flatMap { $0.count == originals.count ? $0 : nil } ?? originals
        var seen: [String: Int] = [:]
        var found: [(String, Topic)] = []
        for (original, piece) in zip(originals, told) {
            let slug = prefix + key(of: original.title)
            let times = seen[slug, default: 0] + 1
            seen[slug] = times
            let text = piece.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            // A heading with nothing of its own under it only names those that
            // follow.
            guard !text.isEmpty else { continue }
            found.append((original.title, Topic(
                key: times == 1 ? slug : "\(slug)-\(times)", title: piece.title, text: text)))
        }
        return found
    }

    /// [text] cut at its topics; what stands before the first is not one.
    private static func pieces(of text: String, list: String?) -> [Piece] {
        var found: [Piece] = []
        var fence: Substring?
        var opensParagraph = true
        var inList = false
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
            let bare = line.drop { $0 == " " }
            if let open = fence {
                if bare.hasPrefix(open) { fence = nil }
                if !found.isEmpty { found[found.count - 1].lines.append(line) }
                opensParagraph = false
                continue
            }
            if bare.hasPrefix("```") || bare.hasPrefix("~~~") { fence = bare.prefix(3) }
            if let title = heading(line) {
                if line.hasPrefix("## ") { inList = false }
                if title == list { inList = true }
                found.append(Piece(title: title, lines: []))
            } else if opensParagraph, line.hasPrefix("**"), let title = lead(lines[index...], ends: ".?!:") {
                found.append(Piece(title: title, lines: [line]))
            } else if inList, line.hasPrefix("- **"),
                      let title = lead(lines[index...], dropping: 2, ends: nil) {
                found.append(Piece(title: title, lines: [line]))
            } else if !found.isEmpty {
                found[found.count - 1].lines.append(line)
            }
            opensParagraph = bare.isEmpty
        }
        return found
    }

    private static func heading(_ line: Substring) -> String? {
        for mark in ["## ", "### "] where line.hasPrefix(mark) {
            return line.dropFirst(mark.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// The bold words [lines] begin with, without the stop at their end; nil
    /// when there are none or they end in none of [ends]. They may run on into
    /// the next line.
    private static func lead(_ lines: ArraySlice<Substring>, dropping: Int = 0, ends: String?) -> String? {
        let paragraph = lines.prefix { !$0.allSatisfy { $0 == " " } }.prefix(3)
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        let words = paragraph.dropFirst(dropping + 2)
        guard let close = words.range(of: "**"), let last = words[..<close.lowerBound].last else { return nil }
        if let ends, !ends.contains(last) { return nil }
        let title = words[..<close.lowerBound]
        return String(".?!:,;".contains(last) && last != "?" ? title.dropLast() : title)
    }

    /// `keeps-the-mac-awake` of «Keeps the Mac awake».
    static func key(of title: String) -> String {
        title.lowercased().filter { $0 != "'" && $0 != "’" && $0 != "`" }
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
    }
}

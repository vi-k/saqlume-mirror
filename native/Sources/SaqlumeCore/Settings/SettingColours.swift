import Foundation

/// What a list of colours may hold (task 565): `blue processes`, the colour
/// first and all after the space what wears it. One not in the list has no
/// colour of the owner's.
struct SettingColours: Equatable, Sendable {
    /// What can wear one, in the order the list has them; nil where they come
    /// and go, and the list goes by the alphabet.
    let names: [String]?
    /// Those of `names` that may wear the machine's state.
    var machine: [String] = []
    /// Whether one may wear the colour of the session in the centre.
    var session = false
    /// The word that takes the owner's colour off, kept by no list.
    let none: String
    /// The names are of sections of the Agents block (`SectionColours`): a
    /// folder may be told by its path or by its hash, and is one section.
    var sections = false
    /// What the names are, for one who reads what is allowed.
    let called: String

    typealias Word = (colour: String, name: String)

    /// The palette, as the window names it (`SectionHue`).
    static let hues = plain + plain.map { "muted_" + $0 }
    static let hue = "grey"
    private static let plain = [
        "red", "orange", "yellow", "lime", "green", "teal", "sky", "blue", "indigo", "violet", "magenta", "pink",
    ]
    private static let longestName = 1_200
    private static let most = 500

    /// The words of `list`, those that take a colour off among them; nil when
    /// one is no colour of its name, or a name is told twice.
    func words(_ list: [String]) -> [Word]? {
        guard list.count <= Self.most else { return nil }
        var found: [Word] = []
        for said in list {
            let parts = said.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, isName(parts[1]), wears(parts[0], parts[1]),
                  !found.contains(where: { isOne($0.name, parts[1]) }) else { return nil }
            found.append((parts[0], parts[1]))
        }
        return found
    }

    private func isOne(_ a: String, _ b: String) -> Bool {
        a == b || sections && SectionColours.fold(a) == SectionColours.fold(b)
    }

    private func isName(_ name: String) -> Bool {
        if let names { return names.contains(name) }
        if sections, !SectionColours.isName(name) { return false }
        return !name.isEmpty && name == name.trimmingCharacters(in: .whitespaces)
            && name.utf8.count <= Self.longestName
            && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private func wears(_ colour: String, _ name: String) -> Bool {
        colour == none || colour == Self.hue || Self.hues.contains(colour) || session && colour == "session"
            || colour == "machine" && machine.contains(name)
    }

    /// `list` as the setting keeps it.
    func kept(_ list: [String]) -> [String]? {
        words(list).map { ordered($0.filter { $0.colour != none }) }
    }

    /// `standing` with the colours of `changes` alone changed: a session that
    /// paints one names no other, and takes nobody's choice off by leaving it
    /// out.
    func merged(_ changes: [String], over standing: [String]) -> [String]? {
        guard let changes = words(changes), let standing = words(standing) else { return nil }
        let left = standing.filter { word in !changes.contains { isOne($0.name, word.name) } }
        return ordered((left + changes).filter { $0.colour != none })
    }

    /// Of `list`, what `named` wear, with the word for none where it is so.
    func only(_ named: [String], of list: [String]) -> [String] {
        let words = words(list) ?? []
        return named.map { name in "\(words.first { isOne($0.name, name) }?.colour ?? none) \(name)" }
    }

    private func ordered(_ words: [Word]) -> [String] {
        let sorted = if let names {
            words.sorted { (names.firstIndex(of: $0.name) ?? 0) < (names.firstIndex(of: $1.name) ?? 0) }
        } else {
            words.sorted { Array($0.name.utf16).lexicographicallyPrecedes(Array($1.name.utf16)) }
        }
        return sorted.map { "\($0.colour) \($0.name)" }
    }

    var allowed: String {
        var colours = "\(Self.hue), \(Self.plain.joined(separator: ", ")), each but \(Self.hue) also muted, as muted_red"
        if none != Self.hue { colours += "; \(none) for no colour of its own" }
        if session { colours += "; session, that of the session in the centre" }
        if !machine.isEmpty { colours += "; machine, that of the computer's state, for \(machine.joined(separator: ", ")) alone" }
        return "a list of strings \"colour name\". The colours: \(colours). The names: "
            + (names.map { $0.joined(separator: ", ") } ?? called)
    }
}

extension SettingKind {
    var colours: SettingColours? { if case let .colours(colours) = self { colours } else { nil } }
}

import Foundation

/// The names a setting may be told by that are not in its description: they
/// come and go, and the helper alone knows which there are now.
extension LiveHelperDaemon {
    private static let namesShown = 60

    /// Nil for a setting whose values the description says whole.
    func knownNames(for key: String) -> [String]? {
        switch key {
        case "status_bar.hidden_accounts": claudeLogins
        case "queues.colours": knownQueues
        case SectionColours.key: knownSections
        default: nil
        }
    }

    /// Those with limits kept and those a session is signed in with, the
    /// shared one first, as the status bar has them.
    private var claudeLogins: [String] {
        let found = rateLimitBook.entries.map(\.accountSlot)
            + (shared.snapshot()?.agents ?? []).filter { $0.vendor == .claude }.map(\.accountSlot)
        let named = Set(found.compactMap { $0 }).sorted()
        return (found.contains(nil) ? [SettingKind.sharedLogin] : []) + named
    }

    private var knownQueues: [String] {
        (queuesShown ?? []).map { "\(Self.homeRelative($0.project, home: Self.home))#\($0.name)" }.sorted()
    }

    private static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// `value` with each name as Saqlume has it: a folder from the root as one
    /// from the home, and the end of a name, `app#deploy`, as the only one that
    /// ends so. Refused with a name nobody has: a session that misheard one
    /// would tell the owner it is done, and nothing would change. A name that
    /// already stands in the setting may stay, whoever had it.
    func knownNames(
        in value: SettingValue?, of spec: SettingSpec, standing: SettingValue?
    ) throws(SettingRefusal) -> SettingValue? {
        guard case let .list(words)? = value, let known = knownNames(for: spec.key) else { return value }
        let isPainted = spec.kind(.current).colours != nil
        func split(_ word: String) -> (before: String, name: String) {
            guard isPainted, let space = word.firstIndex(of: " ") else { return ("", word) }
            return (String(word[...space]), String(word[word.index(after: space)...]))
        }
        let kept: [String] = if case let .list(words)? = standing { words.map { split($0).name } } else { [] }
        var strange: [String] = []
        let named = words.map { word in
            let (before, said) = split(word)
            // No colour: what it may be is told of it.
            if isPainted, before.isEmpty { return word }
            let name = Self.homeRelative(said, home: Self.home)
            if spec.key == SectionColours.key, let section = sectionNamed(name, standing: kept) { return before + section }
            if known.contains(name) || kept.contains(name) { return before + name }
            let ending = isPainted ? known.filter { $0.hasSuffix("/" + name) } : []
            if ending.count == 1 { return before + ending[0] }
            strange.append(said)
            return word
        }
        guard strange.isEmpty else { throw .noSuch(spec.key, strange, known: Array(known.prefix(Self.namesShown))) }
        return .list(named)
    }
}

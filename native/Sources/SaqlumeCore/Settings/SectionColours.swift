import Foundation

/// The colours of the sections of the Agents block, as the settings file has
/// them (task 565). The panel calls a folder's section by a hash of its path
/// (`agentsFolderFold`), which nobody can read or type: here it is the path,
/// and the name the panel knows it by is counted from it.
enum SectionColours {
    static let key = "agents.section_colours"
    /// The sections that are no folder and no section of the owner's.
    static let own = ["agents_terminals", "agents_by_program"]
    private static let folder = "agents_folder:"
    private static let made = "agents_section:"

    static let spec = SettingSpec(
        key: key,
        brief: "the colours of the sections of the Agents block",
        what: "The colours the owner chose for the sections of the Agents block in Saqlume's window. One not here "
            + "goes by the section it stands in, and is grey at the top; grey is a colour of its own. set_setting "
            + "changes the sections it names and leaves the rest; parent takes a colour off, reset takes off all.",
        unit: nil, applies: .atOnce,
        kind: { _ in
            .colours(SettingColours(
                names: nil, none: "parent", sections: true,
                called: "sections: a folder by its path, ~/work/app; one the owner made in it, ~/work/app#its name; "
                    + "agents_terminals; agents_by_program, the sessions programs started; those there are now are "
                    + "in known"))
        },
        byDefault: { _ in .list([]) })

    static func isName(_ name: String) -> Bool {
        name == "~" || name.hasPrefix("~/") || name.hasPrefix("/") || own.contains(name)
            || name.hasPrefix(made) && name.count > made.count || isHash(name)
    }

    /// Whether `name` is a folder's of which only the hash is known.
    static func isHash(_ name: String) -> Bool {
        let hash = name.dropFirst(folder.count)
        return name.hasPrefix(folder) && hash.count == 16 && hash.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// What the panel calls the section `name`.
    static func fold(_ name: String) -> String {
        guard name.hasPrefix("~") || name.hasPrefix("/") else { return name }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return folder + fnv1a64(LiveHelperDaemon.homeRelative(name, home: home))
    }

    /// The palette's name of `colour` and the panel's: `muted_red`, `mutedRed`.
    static func word(_ colour: String) -> String {
        colour.hasPrefix("muted") ? "muted_" + colour.dropFirst(5).lowercased() : colour
    }
    private static func shown(_ word: String) -> String {
        word.hasPrefix("muted_") ? "muted" + word.dropFirst(6).capitalized : word
    }

    /// The list `value` as the panel reads it.
    static func entries(_ value: SettingValue?) -> [SectionColourEntry] {
        guard case let .list(words)? = value, let read = spec.kind(.current).colours?.words(words) else { return [] }
        return read.map { SectionColourEntry(name: fold($0.name), colour: shown($0.colour)) }
    }

    /// The colours kept with the helper's state before the settings file took
    /// them, but for those of a palette of before, which nothing draws.
    static func value(_ entries: [SectionColourEntry]) -> SettingValue {
        let kind = spec.kind(.current)
        return kind.taking(.list(entries.map { "\(word($0.colour)) \($0.name)" }.filter {
            kind.taking(.list([$0])) != nil
        })) ?? .list([])
    }

    /// FNV-1a, 64 bits, of the UTF-8 of `text`: `fnv1a64` of `lib/shared/fnv.dart`,
    /// held to one fixture with it.
    static func fnv1a64(_ text: String) -> String {
        let hash = text.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        let digits = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }
}

/// Which folders the Agents block may have a heading for now, by the rules of
/// `AgentSectionTree` of the window, which draws them. The window alone knows
/// the rows it draws: a folder is ruled out only where whatever it hides would
/// change nothing.
struct SectionHeadings {
    /// Folders with a heading whatever works there: pinned, or with a section
    /// of the owner's.
    let held: Set<String>
    /// The folder of each session that may be a row of the block, and those
    /// pinned.
    let rows: [String]
    /// Of `rows`, those surely counted there.
    let sure: [String]

    func mayHead(_ folder: String) -> Bool {
        if held.contains(folder) { return true }
        let inside = folder.hasSuffix("/") ? folder : folder + "/"
        let under = rows.filter { $0 == folder || $0.hasPrefix(inside) }
        guard under.contains(folder) else {
            // With all it holds in one folder, that one or one inside it has
            // the heading.
            return Set(under.map { $0.dropFirst(inside.count).prefix { $0 != "/" } }).count > 1
        }
        if under.count > 1 { return true }
        // Alone in its folder, a session stands in the section above, which
        // there is once another works anywhere else beside it.
        let root = folder.prefix { $0 != "/" }
        return !sure.contains { $0 != folder && $0.prefix { $0 != "/" } == root }
    }
}

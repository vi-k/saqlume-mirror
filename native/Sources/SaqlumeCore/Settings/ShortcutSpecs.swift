/// Keys pressed together that do something in Saqlume's menu (task 564), as
/// the settings file writes them: `cmd+n`, `ctrl+shift+f1`.
struct Shortcut: Equatable, Sendable {
    var control = false
    var option = false
    var shift = false
    var command = false
    /// A letter, a digit or `f1` to `f12`: the rest are of typing, of what is
    /// looked at and of the system.
    var key: String

    /// Read however its words are ordered and whatever their case.
    init?(_ text: String) {
        var words = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let last = words.popLast(), Self.isKey(last), Set(words).count == words.count else { return nil }
        key = last
        for word in words {
            switch word {
            case "ctrl": control = true
            case "alt": option = true
            case "shift": shift = true
            case "cmd": command = true
            default: return nil
            }
        }
    }

    /// The one way it is written.
    var text: String {
        ([control ? "ctrl" : nil, option ? "alt" : nil, shift ? "shift" : nil, command ? "cmd" : nil, key]
            as [String?]).compactMap { $0 }.joined(separator: "+")
    }

    private static func isKey(_ word: String) -> Bool {
        if word.hasPrefix("f"), let number = Int(word.dropFirst()) {
            return (1...12).contains(number) && word == "f\(number)"
        }
        guard word.utf8.count == 1, let byte = word.utf8.first else { return false }
        return (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    /// What `text` has not to be, and why, in words that go on from it; nil
    /// when it may be.
    static func refusal(of text: String, linux: Bool) -> String? {
        guard let shortcut = Shortcut(text) else { return nil }
        if linux {
            guard shortcut.control, shortcut.shift else { return "which without ctrl and shift is the terminal's" }
            guard !shortcut.command else { return "which with cmd is the desktop's" }
        } else if !shortcut.command {
            return "which without cmd is the terminal's or a letter typed"
        }
        return (linux ? takenOnLinux : takenOnMac)[shortcut.text].map { "which \($0)" }
    }

    /// `text` as a setting keeps it; nil when it may not be that.
    static func taking(_ text: String, linux: Bool) -> String? {
        if text.isEmpty { return text }
        return refusal(of: text, linux: linux) == nil ? Shortcut(text)?.text : nil
    }

    static func allowed(linux: Bool) -> String {
        (linux ? "a string: ctrl and shift, alt as well or not," : "a string: cmd, ctrl, alt and shift as well or not,")
            + " and a letter, a digit or f1 to f12, as \"\(linux ? "ctrl+shift+f1" : "ctrl+cmd+h")\"; \"\" for none. "
            + "Not one of these, which do something already: "
            + (linux ? takenOnLinux : takenOnMac).keys.sorted().joined(separator: ", ")
    }

    /// What the rest of the menu, the views and the system hold, each with
    /// what it does: `shortcuts.json` of the fixtures, which the menus of both
    /// systems are held to.
    static let takenOnMac: [String: String] = [
        "cmd+c": "copies", "cmd+v": "pastes", "cmd+x": "cuts", "cmd+a": "selects all", "cmd+z": "undoes",
        "shift+cmd+z": "redoes", "cmd+f": "finds", "cmd+g": "finds the next",
        "shift+cmd+g": "finds the one before", "cmd+q": "quits", "cmd+w": "closes the window",
        "cmd+m": "minimizes the window", "cmd+h": "hides the window", "alt+cmd+h": "hides the others",
        "shift+cmd+c": "copies in a console", "alt+cmd+c": "copies in a console",
        "cmd+0": "sets a picture to its size", "cmd+9": "fits a picture",
        "shift+cmd+3": "takes a picture of the screen", "shift+cmd+4": "takes a picture of the screen",
        "shift+cmd+5": "takes a picture of the screen", "shift+cmd+6": "takes a picture of the screen",
        "shift+cmd+q": "logs out", "ctrl+cmd+q": "locks the screen", "ctrl+cmd+f": "goes full screen",
        "ctrl+cmd+d": "looks a word up", "alt+cmd+d": "hides the Dock",
    ]
    static let takenOnLinux: [String: String] = [
        "ctrl+shift+c": "copies in a console", "ctrl+shift+v": "pastes in a console",
        "ctrl+shift+x": "cuts", "ctrl+shift+a": "selects all in a console", "ctrl+shift+z": "redoes",
        "ctrl+shift+q": "quits", "ctrl+shift+f": "finds", "ctrl+shift+g": "finds the next",
        "ctrl+shift+u": "types a character by its number",
    ]
}

extension SettingCatalog {
    static let shortcuts: [SettingSpec] = [
        shortcut("new_session", mac: "cmd+n", linux: "ctrl+shift+n", "starts a session"),
        shortcut("new_terminal", mac: "cmd+t", linux: "ctrl+shift+t", "opens a terminal in the centre"),
        shortcut(
            "open_in_editor", mac: "cmd+o", linux: "ctrl+shift+o", "opens the project in the code editor"),
        shortcut(
            "reveal_folder", mac: "alt+cmd+r", linux: "ctrl+alt+shift+r", "shows the folder in the file manager"),
        shortcut("overview", mac: "cmd+1", linux: "ctrl+shift+1", "opens the Overview page"),
        shortcut("alerts", mac: "cmd+2", linux: "ctrl+shift+2", "opens the Alerts page"),
        shortcut("terminal", mac: "cmd+j", linux: "ctrl+shift+j", "shows or hides the terminal below"),
        shortcut("history", mac: "cmd+y", linux: "ctrl+shift+y", "goes between Console and Conversation"),
        shortcut("tab_health", mac: "ctrl+cmd+h", linux: "ctrl+shift+f1", "opens or folds the Health tab"),
        shortcut("tab_explorer", mac: "ctrl+cmd+e", linux: "ctrl+shift+f2", "opens or folds the Explorer tab"),
        shortcut("tab_source", mac: "ctrl+cmd+g", linux: "ctrl+shift+f3", "opens or folds the Source Control tab"),
        shortcut("tab_tracker", mac: "ctrl+cmd+t", linux: "ctrl+shift+f4", "opens or folds the Tracker tab"),
        shortcut("tab_routines", mac: "ctrl+cmd+s", linux: "ctrl+shift+f5", "opens or folds the Routines tab"),
        shortcut("tab_queues", mac: "ctrl+cmd+u", linux: "ctrl+shift+f6", "opens or folds the Queues tab"),
        shortcut("tab_changes", mac: "ctrl+cmd+c", linux: "ctrl+shift+f7", "opens or folds the Changes tab"),
    ]

    private static func shortcut(_ name: String, mac: String, linux: String, _ does: String) -> SettingSpec {
        SettingSpec(
            key: "keys.\(name)", brief: "the shortcut that \(does)",
            what: "The keyboard shortcut that \(does), in Saqlume's window. One another action has is taken from it "
                + "only with swap, which gives that one the shortcut this one had.",
            unit: nil, applies: .atOnce, kind: { .shortcut(linux: $0.linux) },
            byDefault: { .text($0.linux ? linux : mac) }, folded: true)
    }
}

extension SettingValues {
    /// The shortcut `text` is in force of this setting; nil when it is free,
    /// or of `key` alone. One the owner named comes before a default.
    func holder(of text: String, besides key: String) -> String? {
        guard !text.isEmpty else { return nil }
        return namer(of: text, besides: key) ?? catalog.shortcuts.first {
            $0 != key && changed[$0] == nil && catalog[$0]?.byDefault(catalog.host) == .text(text)
        }
    }

    /// The setting whose line names `text`.
    private func namer(of text: String, besides key: String) -> String? {
        catalog.shortcuts.first { $0 != key && changed[$0] == .text(text) }
    }

    /// The setting that holds the default of the shortcut `key`, which nobody
    /// named: it is left with none.
    func displacing(_ key: String) -> String? {
        guard changed[key] == nil, catalog.isShortcut(key),
              case let .text(text)? = catalog[key]?.byDefault(catalog.host) else { return nil }
        return namer(of: text, besides: key)
    }

    /// Of settings that name one shortcut the first keeps it: the others count
    /// as not named. Says which those are, each with the one that has it.
    mutating func settleShortcuts() -> [(key: String, holder: String)] {
        var held: [String: String] = [:]
        var late: [(String, String)] = []
        for key in catalog.shortcuts {
            guard case let .text(text)? = changed[key], !text.isEmpty else { continue }
            if let holder = held[text] {
                changed[key] = nil
                late.append((key, holder))
            } else {
                held[text] = key
            }
        }
        return late
    }
}

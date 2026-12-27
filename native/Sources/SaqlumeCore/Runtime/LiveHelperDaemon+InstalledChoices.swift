import Foundation

// The fonts and the code editors this computer has (task 561). Only the
// window knows them, so the helper asks it when a session looks at a setting
// that names one, or changes it.

/// What a setting names one of.
enum InstalledKind: String, Sendable {
    case fonts, editors

    static func of(_ key: String) -> InstalledKind? {
        switch key {
        case "console.font", "console.weight", "console.bold_weight": .fonts
        case "code.editor": .editors
        default: nil
        }
    }
}

/// A font family of the window's answer; the one with no name is the standard.
private struct InstalledFont {
    let family: String
    let faces: [(weight: Int, name: String)]

    init?(_ json: JSONValue) {
        guard case let .object(fields) = json, case let .string(family)? = fields["family"],
              case let .array(faces)? = fields["faces"] else { return nil }
        self.family = family
        self.faces = faces.compactMap { face in
            guard case let .object(face) = face, case let .number(weight)? = face["weight"],
                  let whole = Int(exactly: weight) else { return nil }
            let name: String = if case let .string(name)? = face["name"] { name } else { "" }
            return (whole, name)
        }
    }

    /// Regular is there for every family: the console falls back to it.
    func has(_ weight: Int) -> Bool { weight == 400 || faces.contains { $0.weight == weight } }

    var weights: String {
        faces.map { $0.name.isEmpty ? "\($0.weight)" : "\($0.weight) (\($0.name))" }.joined(separator: ", ")
    }
}

extension LiveHelperDaemon {
    static let installedShown = 60
    private static let unknown = "Saqlume's window is not open or did not answer, so nobody knows"

    /// The window's lists for [keys], by kind; a kind it did not answer for
    /// says so in words. Nil when none of them needs one.
    func installed(for keys: [String]) async -> [String: JSONValue]? {
        let kinds = Set(keys.compactMap(InstalledKind.of))
        guard !kinds.isEmpty else { return nil }
        var found: [String: JSONValue] = [:]
        for kind in kinds { found[kind.rawValue] = await installed(kind).map(JSONValue.array) ?? .string(Self.unknown) }
        return found
    }

    /// Nil when no window answered.
    private func installed(_ kind: InstalledKind) async -> [JSONValue]? {
        let found = try? await callWindow("installed", arguments: ["kind": .string(kind.rawValue)])
        guard case let .array(items)? = found?[kind.rawValue] else { return nil }
        return items
    }

    /// [value] as this computer names it, and what the session has to tell of
    /// it besides; refused when it has no such one. With no window to ask the
    /// value is taken as given: a font that is not there is drawn as the
    /// standard one, as one removed since is.
    func installedValue(
        _ value: SettingValue?, of spec: SettingSpec, in values: SettingValues
    ) async throws -> (value: SettingValue?, note: String?) {
        let standard = spec.byDefault(values.catalog.host)
        // Back to the default there is nothing to look for, but the standard
        // font may lack the weight in force as any other.
        let isDefault = value == nil || value == standard
        guard let kind = InstalledKind.of(spec.key), !isDefault || spec.key == "console.font" else {
            return (value, nil)
        }
        guard let items = await installed(kind) else {
            if isDefault { return (value, nil) }
            return (value, "\(Self.unknown) whether this computer has it: tell the owner that too.")
        }
        func refusal(_ has: [String]) -> SettingRefusal {
            let more = has.count - Self.installedShown
            return .notInstalled(
                spec.key, has.prefix(Self.installedShown).joined(separator: ", ") + (more > 0 ? " and \(more) more" : ""))
        }

        if kind == .editors, case let .text(wanted) = value {
            let ids = items.compactMap { item -> String? in
                if case let .object(fields) = item, case let .string(id)? = fields["id"] { id } else { nil }
            }
            guard let id = ids.first(where: { $0.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                throw refusal(ids)
            }
            return (.text(id), nil)
        }

        let fonts = items.compactMap(InstalledFont.init)
        func font(_ family: String) -> InstalledFont? {
            fonts.first { $0.family.caseInsensitiveCompare(family) == .orderedSame }
        }
        switch value ?? standard {
        case let .text(wanted):
            guard let font = font(wanted) else {
                if isDefault { return (value, nil) }
                throw refusal(fonts.map(\.family).filter { !$0.isEmpty })
            }
            let taken = value == nil ? nil : SettingValue.text(font.family)
            let lost = ["console.weight", "console.bold_weight"].filter { key in
                if case let .integer(weight)? = values.value(of: key) { weight != 0 && !font.has(weight) } else { false }
            }
            guard !lost.isEmpty else { return (taken, nil) }
            return (taken, "It has no face of the weight in \(lost.joined(separator: " and ")): it has "
                + "\(font.weights). If the owner's words cover that, set one it has or reset it.")
        case let .integer(weight):
            guard case let .text(family)? = values.value(of: "console.font") else { return (value, nil) }
            let font = font(family)
            guard weight == 400 || font?.has(weight) == true else {
                let faces = font?.weights ?? ""
                throw SettingRefusal.notInstalled(spec.key, faces.isEmpty ? "400" : faces)
            }
            return (value, nil)
        default: return (value, nil)
        }
    }
}

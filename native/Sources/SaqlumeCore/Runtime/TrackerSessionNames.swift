import Foundation

/// The names Saqlume gives the sessions of [project], or offers them, by its
/// workflow [choice] (task 496): the one place that makes them, for ▶ of the
/// window, `offer_rename` and the runs of the periodic tasks. With no
/// `# Sessions` in the project's workflow they are the folder's name and the
/// number: «сессиям, работающим над задачей и эпиком давай название
/// имя_проекта#n» (the owner, 2026-11-29).
struct TrackerSessionNames {
    /// The project's short name, or its folder's.
    let base: String
    private let choice: TrackerWorkflowChoice?

    init(project: String, choice: TrackerWorkflowChoice?) {
        base = choice?.sessions?.name ?? (project as NSString).lastPathComponent
        self.choice = choice
    }

    /// The name of the session of [item]: the first part of the first of the
    /// project's fields that has one, else the base and the number, as an
    /// epic and a release have.
    func name(of item: TrackerItem) -> String { parts(of: item).first ?? numbered(item.number) }

    /// Whether [item] is named by a field, not by its number.
    func isByField(_ item: TrackerItem) -> Bool { !parts(of: item).isEmpty }

    /// Whether a session called [title] is named after [item], with more
    /// words after or none: by its name, or by any part of any of the
    /// project's fields.
    func fits(_ title: String, _ item: TrackerItem) -> Bool {
        let parts = parts(of: item)
        if parts.contains(where: { Self.begins(title, $0) { !$0.isNumber && !$0.isLetter } }) { return true }
        return parts.isEmpty && Self.begins(title, numbered(item.number)) { !$0.isNumber }
    }

    /// The name of the session of run [run] of a periodic task:
    /// `<base>@<key>·<count>`.
    func run(_ run: String) -> String { base + RoutineLaunch.sessionTail(run: run) }

    private func numbered(_ number: Int) -> String { "\(base)#\(number)" }

    /// Every part that does as a name, of the fields in their order; none
    /// for an item of no fields.
    private func parts(of item: TrackerItem) -> [String] {
        guard item.kind == .task, let choice, let keys = choice.sessions?.fields, !keys.isEmpty, !item.fields.isEmpty,
            let type = TrackerDesk.typeChoice(of: item.type, in: choice)
        else { return [] }
        return keys.flatMap { key -> [String] in
            guard let field = type.fields.first(where: { $0.key == key }), let raw = item.fields[key],
                case .value(.string(let value)) = field.reading(raw)
            else { return [] }
            return TrackerSessionNaming.parts(of: field.numbered(value))
        }
    }

    /// `saqlume#49 design` begins with `saqlume#49`, `saqlume#493` does not:
    /// [ends] says whether the character after ends the name.
    /// Both are read as the feed signs a session, the only form its name
    /// comes in: there `API · 2432` is `API 2432`.
    private static func begins(_ title: String, _ name: String, ends: (Character) -> Bool) -> Bool {
        let title = LiveHelperDaemon.signedName(title)
        let name = LiveHelperDaemon.signedName(name)
        guard !name.isEmpty, title.hasPrefix(name) else { return false }
        return title.dropFirst(name.count).first.map(ends) ?? true
    }
}

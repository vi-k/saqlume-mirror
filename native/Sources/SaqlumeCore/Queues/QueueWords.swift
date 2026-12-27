import Foundation

/// What a session is told of the queues of its project (task 543): beside the
/// owner's message (`HookBridgeRunner`), and in the instructions of its server
/// of MCP. Of a project with no queues, nothing.
enum QueueWords {
    /// The longest it may be: it comes with every message of the owner's.
    static let maximumLength = 400

    /// The longest of the words about landings, over that.
    static let maximumLanding = 250

    /// All a session is told of `project`.
    static func told(
        of project: String, in store: QueueStore, _ language: AppLanguage.Resolved = .en
    ) -> String? {
        var said = [paragraph(store.queues(of: project), in: language)]
        if case let .rule(rule) = store.landing(of: project) { said.append(landing(into: rule.into, in: language)) }
        let words = said.compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// How the project's branches are landed (task 545). Whether one may be is
    /// the project's rules' to say, and the queues of the branches are not
    /// named: which there are changes every minute.
    static func landing(into: String, in language: AppLanguage.Resolved = .en) -> String {
        func words(_ into: String) -> String {
            switch language {
            case .en:
                "Land a branch, once the project's rules let you, as \(landCommand)\(into): it waits its turn, takes "
                    + "in the target, checks and merges."
            case .ru:
                "Ветку, когда правила проекта разрешают, вливай так: \(landCommand)\(into). Команда сама дождётся "
                    + "очереди, подтянет целевую, проверит и вольёт."
            }
        }
        let whole = words(language == .en ? " (into \(into))" : " (в \(into))")
        return whole.count <= maximumLanding ? whole : words("")
    }

    /// The command that lands a branch.
    static var landCommand: String { "\(wrapper) --land" }

    /// The queues in one paragraph. What does not fit goes from the end, the
    /// purposes before the names; how to stand in a queue always stays.
    static func paragraph(_ queues: [QueueDescription], in language: AppLanguage.Resolved = .en) -> String? {
        guard !queues.isEmpty else { return nil }
        let ways = (0...queues.count).reversed().map { (queues.count, $0) }
            + (0..<queues.count).reversed().map { ($0, 0) }
        for (named, explained) in ways {
            let text = paragraph(queues, named: named, explained: explained, in: language)
            if text.count <= maximumLength { return text }
        }
        return paragraph(queues, named: 0, explained: 0, in: language)
    }

    private static func paragraph(
        _ queues: [QueueDescription], named: Int, explained: Int, in language: AppLanguage.Resolved
    ) -> String {
        var list = queues.prefix(named).enumerated().map { index, queue -> String in
            let places = "\(queue.places)"
            guard index < explained else { return "\(queue.name) (\(places))" }
            // The sentence has a full stop of its own.
            let purpose = queue.purpose.hasSuffix(".") ? String(queue.purpose.dropLast()) : queue.purpose
            return "\(queue.name) (\(places)): \(purpose)"
        }
        let left = queues.count - named
        switch language {
        case .en:
            if left > 0 { list.append(named > 0 ? "and \(left) more" : "\(left)") }
            return "Saqlume: this project's queues, with their places: \(list.joined(separator: "; ")). "
                + "Run a command meant for one as \(command("<name>")); who stands there: describe_queues."
        case .ru:
            if left > 0 { list.append(named > 0 ? "и ещё \(left)" : "\(left)") }
            return "Saqlume: очереди этого проекта, в скобках число мест: \(list.joined(separator: "; ")). "
                + "Команду для очереди запускай так: \(command("<имя>", "<команда>")); кто в ней стоит: describe_queues."
        }
    }

    /// The command line that takes a place in queue `name`. The variable is
    /// set in the window's own consoles; elsewhere the wrapper is found where
    /// this helper published it.
    static func command(_ name: String, _ command: String = "<command>") -> String {
        "\(wrapper) --queue \(name) -- \(command)"
    }

    private static var wrapper: String {
        let path = HostWords.current.runPath
        // `~` in quotes is no home.
        return "\"${SAQLUME_RUN_BIN:-\(path.hasPrefix("~") ? "$HOME" + path.dropFirst() : path)}\""
    }
}

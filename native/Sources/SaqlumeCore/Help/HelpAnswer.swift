import Foundation

/// What `describe_help` asks: a topic of the help on saqlume, or none.
struct HelpQuestion: Equatable, Sendable {
    /// The short account and the list of topics.
    static let overview = "overview"
    /// What to do when asked «what can you do»; so is no topic at all.
    static let start = "start"

    var topic: String?
}

/// The texts of `describe_help` (task 624), over a book already read.
struct HelpAnswer {
    /// How the agent reads the next topic: Claude Code by the server's
    /// resource, a thread of Codex by its tool.
    enum Door: Equatable, Sendable {
        case resource
        case tool

        func opens(_ topic: String) -> String {
            switch self {
            case .resource: "saqlume://help/\(topic)"
            case .tool: "describe_help {topic: \(topic)}"
            }
        }
    }

    let book: HelpBook
    let door: Door
    let linux: Bool

    /// What the agent whose session is not the owner's own is told when asked
    /// what it can do: nobody asked it of saqlume.
    static func foreignStart(_ door: Door) -> String {
        "Answer of yourself alone, and leave saqlume and its tools out: this session is not one of "
            + "saqlume's. Asked of saqlume itself, read "
            + "\(door.opens(HelpQuestion.overview))."
    }

    /// The answer of an own session begins with this, the overview after it.
    static let ownStart = """
        Tell in one answer, without asking which is meant, what you can do yourself and what saqlume, the app \
        this session runs in, can do: a few lines on each. The user may be new to saqlume: call each part \
        of it by the name it has below, the task tracker too, and say in a word what it is for. End with two or \
        three topics of saqlume's the user may ask about next. There and in the suggestions you pass to \
        set_summary name only what this answer has told of.
        """

    var overview: String {
        var parts = [
            """
            Help on saqlume. Answer in the user's language and in your own words, short; keep the names of \
            buttons, menus and settings as they are written here. For more than the lines below, read the topic \
            by its key first: \(door.opens("<key>")). What no topic says, say you do not know.
            """
        ]
        if linux {
            parts.append("""
                This computer runs Linux. Where a topic differs from \(HelpBook.linuxPrefix)how-it-differs-from-the-mac \
                or another topic that begins with \(HelpBook.linuxPrefix), the \(HelpBook.linuxPrefix) one is right.
                """)
        }
        parts.append(book.overview)
        parts.append("Topics:\n" + book.topics.map { "- \($0.key): \($0.title)" }.joined(separator: "\n"))
        return parts.joined(separator: "\n\n")
    }

    /// The text of [key], nil when the book has no such topic.
    func topic(_ key: String) -> String? {
        if key == HelpQuestion.overview { return overview }
        guard let topic = book.topic(key) else { return nil }
        return "# \(topic.title)\n\n\(topic.text)"
    }
}

/// Why `describe_help` has no text. Its words are the helper's own; the key
/// asked for is cut to what a key may be.
enum HelpRefusal: HelperRouteFailure, DiagnosticallyNameable, Equatable {
    case noTopic(keys: [String])
    case missing

    var routeFailureCode: String {
        switch self {
        case .noTopic: "help_no_topic"
        case .missing: "help_missing"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case let .noTopic(keys): "The help has no such topic. Its topics: \(keys.joined(separator: ", "))."
        case .missing: "This build of saqlume carries no help. Say that you cannot look it up here."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

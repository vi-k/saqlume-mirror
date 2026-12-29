import Foundation

/// What a session asks to be done with a queue of its project, as it is put to
/// the owner: other places or another purpose is another thing to ask.
struct QueueProposal: Codable, Equatable, Sendable {
    /// Nil to take the queue away.
    struct Shape: Codable, Equatable, Sendable {
        let places: Int
        let purpose: String
        /// How the branches are landed (task 545), of the name
        /// `LandingRule.askName`: the rest says nothing then.
        var landing: LandingShape?
        /// The command of a queue shown and not kept (task 604), of no project:
        /// the rest says nothing then.
        var outside: String?
    }

    let project: String
    let name: String
    let shape: Shape?
}

extension QueueDescription {
    var shape: QueueProposal.Shape { QueueProposal.Shape(places: places, purpose: purpose) }
}

/// Which of the owner's words let a session make, change or take away a queue
/// (task 543, the owner: «очередь заводить только с моего разрешения»).
enum QueuePermission {
    /// The owner's message `quote` stands in, the latest one, if it speaks of
    /// queue `name`: it names the queue, or was said after the session
    /// proposed this very thing (`since`). An old «make it» of another queue
    /// makes none. With no name only what was said since counts: a line to be
    /// run on every landing the owner is to have seen.
    static func words(
        _ quote: String?, of name: String?, since proposed: Date?, among heard: [TrackerHeardWords]
    ) -> TrackerHeardWords? {
        heard
            .filter { said in name.map { names($0, in: said.words) } == true || proposed.map { said.at > $0 } == true }
            .sorted { $0.at < $1.at }
            .last { TrackerDesk.quoted(quote, in: [$0.words]) != nil }
    }

    /// Whether `name` stands in `text` as a word of its own: not within
    /// `landing-2`, `scripts/landing` or `landing.sh`.
    static func names(_ name: String, in text: String) -> Bool {
        var from = text.startIndex
        while let found = text.range(of: name, options: .caseInsensitive, range: from..<text.endIndex) {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let rest = text[found.upperBound...]
            if !joinsBefore(before), !joinsAfter(rest) { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func joinsBefore(_ character: Character?) -> Bool {
        guard let character else { return false }
        return isWord(character) || "-/.".contains(character)
    }

    /// A hyphen or a dot joins only what goes on in the name's own letters:
    /// «landing.» ends a sentence, «landing-очередь» speaks of the queue.
    private static func joinsAfter(_ rest: Substring) -> Bool {
        guard let first = rest.first else { return false }
        if isWord(first) || first == "/" { return true }
        guard "-.".contains(first), let next = rest.dropFirst().first else { return false }
        return next.isASCII && isWord(next)
    }
}

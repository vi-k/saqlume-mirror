import Foundation

/// What every request for a place says, whichever queue it is for: what is
/// run, where, by which Codex thread, and since when it stands in the queue
/// when the helper it stood at is gone.
enum PlaceRequestFields {
    static func common(
        label: String, command: [String], since: Date?, cwd: String, environment: [String: String]
    ) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "label": .string(String(label.prefix(LoadPlaceRequest.wordCharacters))),
            "command": .array(cut(command).map { .string($0) }),
            "cwd": .string(String(cwd.prefix(4_096))),
        ]
        if let thread = environment["CODEX_THREAD_ID"], thread.count == 36, UUID(uuidString: thread) != nil {
            fields["thread"] = .string(thread)
        }
        if let since { fields["since"] = .string(ProtocolCodec.wireMoment(since)) }
        return fields
    }

    /// The words of a command as they are sent.
    static func cut(_ command: [String]) -> [String] {
        command.prefix(LoadPlaceRequest.commandWords).map { String($0.prefix(LoadPlaceRequest.wordCharacters)) }
    }
}

import Foundation

// `describe_help` (task 624): the help on Saqlume, read by any session, the
// owner's own or not, and by a caller in none: it is the README's text.
extension LiveHelperDaemon {
    /// The files are read at each call: a question comes a few times a day,
    /// and an app replaced under a running helper brings its own text.
    func describeHelp(_ asked: HelpQuestion, context: RequestContext) async throws -> HelperRouteResponse {
        let topic = asked.topic ?? HelpQuestion.start
        // One the helper cannot place yet is answered as one not the owner's:
        // it is told where the help is, and tells nothing nobody asked for.
        let (standing, _, _, underCodex) = (try? await standingWithJob(of: context)) ?? (.foreign, nil, nil, false)
        let door: HelpAnswer.Door = underCodex || context.thread != nil ? .tool : .resource
        if topic == HelpQuestion.start, standing != .own { return Self.help(HelpAnswer.foreignStart(door)) }
        #if os(Linux)
        let linux = true
        #else
        let linux = false
        #endif
        guard let folder = dependencies.helpFolder(),
              let book = HelpBook(directory: folder, language: resolvedLanguage(), linux: linux)
        else { throw HelpRefusal.missing }
        let answer = HelpAnswer(book: book, door: door, linux: linux)
        if topic == HelpQuestion.start { return Self.help(HelpAnswer.ownStart + "\n\n" + answer.overview) }
        guard let text = answer.topic(topic) else {
            throw HelpRefusal.noTopic(keys: [HelpQuestion.overview] + book.topics.map(\.key))
        }
        return Self.help(text)
    }

    private static func help(_ text: String) -> HelperRouteResponse {
        HelperRouteResponse(type: "help", payload: ["text": .string(text)])
    }
}

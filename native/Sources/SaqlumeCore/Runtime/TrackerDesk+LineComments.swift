import Foundation

// MARK: - The owner's comments on the lines a task changed (task 382)

extension TrackerDesk {
    /// The comments kept in item folder [folder], none when there is no file.
    /// One that cannot be read refuses: writing would lose what it has.
    func lineComments(in folder: String, number: Int) throws -> TrackerLineComments {
        do {
            return try TrackerLineComments.read(in: absolute(folder)) ?? TrackerLineComments()
        } catch { throw TrackerRefusal.lineCommentsUnread(number) }
    }

    private func commit(_ comments: TrackerLineComments, folder: String) throws {
        try commit(
            String(decoding: comments.data(), as: UTF8.self), file: folder + "/" + TrackerLineComments.file,
            folder: folder)
    }

    /// The task [number] the owner comments on: not one closed or put off.
    private func commented(_ number: Int) throws -> TrackerItem {
        // One closed is in the archive.
        if current.item(number) == nil, current.archive?.row(number)?.kind == .task {
            throw TrackerRefusal.closed(number)
        }
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.notATask(number) }
        if item.status == .done || item.status == .dropped { throw TrackerRefusal.closed(number) }
        if item.status == .deferred { throw TrackerRefusal.deferred(number) }
        return item
    }

    /// The owner's [packet] of comments on task [number]: into the task's
    /// file of them and, as one entry of the owner's, into its feed, sent to
    /// the session at work on it as a comment is. With [returning], a stage's
    /// key, the task is returned to it by the same change.
    ///
    /// The packet the desk has already, by its `id`, is a send again of one
    /// whose answer was lost: nothing is written. One the file has and the
    /// feed does not, written halfway, gets its entry.
    func sendLineComments(
        number: Int, packet: TrackerLinePacket, returning: String?, starts: [Int: String],
        workflow: TrackerWorkflowChoice?, to: TrackerSentTo?
    ) throws -> Bool {
        let item = try commented(number)
        let (file, text, doc) = try readHeader(of: item)
        let before = try lineComments(in: item.folder, number: number)
        var comments = before
        let taken: TrackerLineComments.Packet
        if let known = before.packet(packet.id) {
            guard !doc.packets.values.contains(known.number) else { return false }
            taken = known
        } else {
            guard let added = comments.add(
                packet, at: Int(clock().timeIntervalSince1970), stage: doc.stage, returned: returning != nil)
            else { throw TrackerRefusal.noSuchLineComment(number) }
            taken = added
        }
        let said = comments.entry(of: taken.number, starts: starts)
        guard said.utf8.count <= TrackerLineComments.longestEntry else {
            throw TrackerRefusal.tooManyLineComments(number, fits: Self.fitting(packet, over: before, starts: starts))
        }
        let sent = isSent(to, of: item)
        /// [text] with the packet's entry at the end of its feed.
        func adding(_ text: String) -> String {
            let place = TrackerFormat.parse(text).entries.count
            let written = TrackerFormat.appending(entry(author: "owner", text: said), to: text)
            var after = TrackerFormat.parse(written)
            after.setCommented(after.commented + [place])
            after.setPackets(after.packets.merging([place: taken.number]) { $1 })
            if sent { after.setSent(after.sent + [place]) }
            return TrackerFormat.replacingHeader(in: written, with: after)
        }
        let kept = absolute(item.folder + "/" + TrackerLineComments.file)
        try writing(into: item.folder) {
            if comments != before { try commit(comments, folder: item.folder) }
            do {
                if let returning {
                    try returnToStage(number: number, stage: returning, text: nil, workflow: workflow, adding: adding)
                } else {
                    try commit(adding(text), file: file, folder: item.folder)
                }
            } catch {
                // Nothing was sent, so nothing of it is kept.
                if comments != before {
                    if before.packets.isEmpty { unlink(kept) } else { try? commit(before, folder: item.folder) }
                }
                throw error
            }
        }
        return true
    }

    /// `answer_comments`: [by], the session at work on task [number] or the
    /// lead of its epic, answers the owner's comments: into the task's file
    /// of them, and as one note into its feed. A packet with no comment
    /// waiting any more is no longer `sent`. False when all of it was said
    /// before.
    func answerLineComments(
        number: Int, by: TrackerAgent, answers: [TrackerCommentAnswer], expecting: TrackerHeld?
    ) throws -> Bool {
        let item = try commented(number)
        let (file, text, doc) = try readHeader(of: item)
        let held = doc.held
        if let held, !isHeld(held, by: by), held != expecting { throw TrackerRefusal.taken(number) }
        // As a step of its stages (`agentStage`): the lead answers for a task
        // nobody living holds.
        guard isHeld(held, by: by) || (isHeld(epicDoc(of: item)?.held, by: by) && (held == nil || held == expecting))
        else { throw TrackerRefusal.notHeld(number) }
        if let unsaid = answers.first(where: { !$0.fixed && $0.text.isEmpty }) {
            throw TrackerRefusal.commentAnswerUnsaid(number, comment: unsaid.comment)
        }
        let before = try lineComments(in: item.folder, number: number)
        var comments = before
        if let unknown = comments.answer(answers, at: Int(clock().timeIntervalSince1970), by: by.name) {
            throw TrackerRefusal.noSuchLineComment(number, comment: unknown)
        }
        guard comments != before else { return false }
        var written = TrackerFormat.appending(entry(note: .commentsAnswered(answers, by: by.name)), to: text)
        var after = TrackerFormat.parse(written)
        after.settle(after.packets.filter { comments.due(in: $0.value).isEmpty }.map(\.key))
        written = TrackerFormat.replacingHeader(in: written, with: after)
        try writing(into: item.folder) {
            try commit(comments, folder: item.folder)
            do {
                try commit(written, file: file, folder: item.folder)
            } catch {
                try? commit(before, folder: item.folder)
                throw error
            }
        }
        return true
    }

    /// How many of the first comments of [packet] make an entry that fits.
    private static func fitting(
        _ packet: TrackerLinePacket, over before: TrackerLineComments, starts: [Int: String]
    ) -> Int {
        var low = 0, high = packet.comments.count
        while low < high {
            let middle = (low + high + 1) / 2
            var comments = before
            let part = TrackerLinePacket(
                id: packet.id, words: packet.words, comments: Array(packet.comments.prefix(middle)))
            let taken = comments.add(part, at: 0, stage: nil, returned: false)
            let fits = taken.map {
                comments.entry(of: $0.number, starts: starts).utf8.count <= TrackerLineComments.longestEntry
            } ?? false
            if fits { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// The owner closes comment [comment] of task [number], or opens it
    /// again: said in no feed and to no session.
    func closeLineComment(number: Int, comment: Int, closed: Bool) throws -> Bool {
        let item = try commented(number)
        var comments = try lineComments(in: item.folder, number: number)
        guard let place = comments.comments.firstIndex(where: { $0.number == comment }) else {
            throw TrackerRefusal.noSuchLineComment(number)
        }
        guard comments.comments[place].closed != closed else { return false }
        comments.comments[place].closed = closed
        try commit(comments, folder: item.folder)
        return true
    }
}

import Foundation

// The owner's comments on the lines a session changed (task 453): the window
// types a packet of them into the session's console, and the helper holds a
// notice of it that goes when the window says so and is left for the session
// when it does not. See `docs/records/2026-12-24-session-changes-design.md`.

/// A packet on its way to its session.
struct WaitingPacket: Sendable {
    let place: SessionCommentPlace
    let number: Int
    let holder: LeaseHolder
    let process: ProcessIdentity?
    /// What the notice says.
    let words: String
    /// The notice left in the box; none while the window types.
    var notice: String?
    /// Till when the window is waited for.
    var until: ContinuousClock.Instant?

    var id: String { "changes-\(place.record)-\(number)" }
}

extension LiveHelperDaemon {
    /// The box of the notices of comments; nil before the helper has its
    /// folders.
    var commentNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.commentFolder) }
    }

    /// The session named [key] in the store.
    private nonisolated static func holder(ofSession key: String) -> LeaseHolder? {
        let parts = key.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2, let vendor = AgentVendor(rawValue: parts[0]) else { return nil }
        return .session(vendor: vendor, sessionID: parts[1])
    }

    private func commentPlaces(_ key: String) async -> [SessionCommentPlace] {
        let base = baseDirectory.path
        return await Task.detached {
            SessionChangeDesk.kept(base: base, session: key).compactMap { SessionCommentPlace(key, $0) }
        }.value
    }

    private func commentPlace(_ key: String, _ record: String) async throws -> SessionCommentPlace {
        guard let place = await commentPlaces(key).first(where: { $0.record == record }) else {
            throw SessionCommentRefusal.gone
        }
        return place
    }

    private nonisolated static func commentsPayload(_ comments: TrackerLineComments, _ place: SessionCommentPlace)
        -> [String: JSONValue]
    {
        ["session": .string(place.session), "record": .string(place.record), "line_comments": comments.json]
    }

    // MARK: The window's

    /// `session_comments`: the comments sent on the changes [record] of
    /// session [key].
    func sessionComments(_ key: String, record: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let place = try await commentPlace(key, record)
        let comments = try sessionChanges.comments.read(place)
        return try Self.fittingALine(type: "session_comments", payload: Self.commentsPayload(comments, place), number: 0)
    }

    /// `session_comments_send`: takes the owner's [packet] in, which parts
    /// the session's work. With [isTyped] the window is to type it into the
    /// session's console, and is given the text and the word it says it by;
    /// otherwise the session is left a notice at once.
    func sendSessionComments(
        _ key: String, record: String, packet: TrackerLinePacket, process: ProcessIdentity?, isTyped: Bool,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let place = try await commentPlace(key, record)
        guard let holder = Self.holder(ofSession: key) else { throw SessionCommentRefusal.gone }
        let process = process.map { Self.rowProcess($0, among: sessionRegistry.sessions()) }
        let sent = try await sessionChanges.comments.send(
            packet, to: place, process: process, at: Int(dependencies.clock().timeIntervalSince1970))
        partSessionWork(key, by: SessionPacket(record: record, number: sent.packet.number), process: process)
        var payload: [String: JSONValue] = [
            "record": .string(record), "packet": .number(Double(sent.packet.number)),
        ]
        guard sent.packet.delivered == nil else { return HelperRouteResponse(type: "session_comments_sent", payload: payload) }

        var waiting = WaitingPacket(
            place: place, number: sent.packet.number, holder: holder, process: process ?? sent.packet.process,
            words: SessionCommentDesk.note(of: sent.packet.number, count: sent.count, record: record))
        let id = waiting.id
        if let notice = sessionChanges.waiting[id]?.notice ?? sent.packet.notice,
            commentNoticeBox?.remove(named: notice) != true
        {
            // The answer of the first sending was lost, and the session has
            // read the notice since.
            await noteDelivered(waiting)
            return HelperRouteResponse(type: "session_comments_sent", payload: payload)
        }
        if isTyped {
            waiting.until = .now + dependencies.trackerEventPatience
            sessionChanges.waiting[id] = waiting
            leaveNoticeInTime(id)
            payload["word"] = .object(["id": .string(id), "session": .string("\(Self.sessionWord(holder))")])
            payload["text"] = .string(sent.text)
        } else {
            sessionChanges.waiting[id] = waiting
            await leaveNotice(id)
        }
        return HelperRouteResponse(type: "session_comments_sent", payload: payload)
    }

    /// [holder] as a tracker names it.
    private nonisolated static func sessionWord(_ holder: LeaseHolder) -> String {
        guard case let .session(vendor, id) = holder else { return "" }
        return trackerSession(vendor: vendor, id: id)
    }

    /// `session_comment_closed`: the owner closes a comment, or opens it
    /// again: said to no session.
    func closeSessionComment(
        _ key: String, record: String, comment: Int, closed: Bool, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let place = try await commentPlace(key, record)
        let comments = try await sessionChanges.comments.close(comment, closed: closed, in: place)
        // Nothing is left of them to tell.
        for (id, waiting) in sessionChanges.waiting
        where waiting.place == place && waiting.notice != nil && comments.due(in: waiting.number).isEmpty {
            waiting.notice.map { _ = commentNoticeBox?.remove(named: $0) }
            sessionChanges.waiting[id] = nil
        }
        if comments.due().isEmpty, let holder = Self.holder(ofSession: key) {
            paidTheFeed(.comments(record), holder: holder)
        }
        await touchSessionChanges(key)
        return try Self.fittingALine(type: "session_comments", payload: Self.commentsPayload(comments, place), number: 0)
    }

    // MARK: On the way

    /// The window typed the packets [ids] name.
    func sessionPacketsSeen(_ ids: [String]) async {
        for waiting in ids.compactMap({ sessionChanges.waiting[$0] }) {
            if let notice = waiting.notice { commentNoticeBox?.remove(named: notice) }
            await noteDelivered(waiting)
        }
    }

    /// It could not type them.
    func sessionPacketsMissed(_ ids: [String]) async {
        for id in ids { await leaveNotice(id) }
    }

    /// It is still to: whether the helper holds packet [id] for it yet.
    func holdSessionPacket(_ id: String) -> Bool {
        guard let waiting = sessionChanges.waiting[id], waiting.notice == nil else { return false }
        sessionChanges.waiting[id]?.until = .now + dependencies.trackerEventPatience
        return true
    }

    /// Leaves the notice of packet [id] once the window was waited for long
    /// enough.
    private func leaveNoticeInTime(_ id: String) {
        guard dependencies.trackerEventPatience > .zero else { return }
        Task { [weak self] in
            while let until = await self?.sessionChanges.waiting[id]?.until, until > .now {
                try? await Task.sleep(until: until, clock: .continuous)
            }
            await self?.leaveNotice(id)
        }
    }

    private func leaveNotice(_ id: String) async {
        guard let waiting = sessionChanges.waiting[id], waiting.notice == nil,
            case let .session(vendor, sessionID) = waiting.holder
        else { return }
        guard FileManager.default.fileExists(atPath: waiting.place.folder + "/changes.json") else {
            sessionChanges.waiting[id] = nil
            return
        }
        guard
            let name = try? commentNoticeBox?.post(
                waiting.words, vendor: vendor, sessionID: sessionID, process: waiting.process)
        else {
            // Tried again, as an event no box took is.
            sessionChanges.waiting[id]?.until = .now + dependencies.trackerEventPatience
            leaveNoticeInTime(id)
            return
        }
        sessionChanges.waiting[id]?.notice = name
        sessionChanges.waiting[id]?.until = nil
        await sessionChanges.comments.change(waiting.number, in: waiting.place) { $0.notice = name }
        await touchSessionChanges(waiting.place.session)
    }

    /// The session has the packet: it owes answers now.
    private func noteDelivered(_ waiting: WaitingPacket) async {
        sessionChanges.waiting[waiting.id] = nil
        let at = Int(dependencies.clock().timeIntervalSince1970)
        await sessionChanges.comments.change(waiting.number, in: waiting.place) {
            $0.delivered = at
            $0.notice = nil
        }
        if (try? sessionChanges.comments.read(waiting.place))?.due(in: waiting.number).isEmpty == false {
            owesTheFeed(.comments(waiting.place.record), holder: waiting.holder)
        }
        await touchSessionChanges(waiting.place.session)
    }

    /// Finds the notices the sessions took since the last cycle.
    func noteTakenNotices() {
        let left = sessionChanges.waiting.values.filter { $0.notice != nil }
        guard !left.isEmpty, let there = commentNoticeBox.map({ Set($0.names()) }) else { return }
        let taken = left.filter { !there.contains($0.notice ?? "") }
        for waiting in taken { sessionChanges.waiting[waiting.id] = nil }
        guard !taken.isEmpty else { return }
        Task { for waiting in taken { await noteDelivered(waiting) } }
    }

    /// Takes up the packets of session [key] a helper before this one left
    /// on their way.
    func takeUpPackets(_ key: String, at desks: [SessionChangeDesk]) async {
        guard let holder = Self.holder(ofSession: key) else { return }
        for place in await Task.detached(operation: { desks.compactMap { SessionCommentPlace(key, $0) } }).value {
            guard let comments = try? sessionChanges.comments.read(place) else { continue }
            for packet in comments.packets where packet.delivered == nil && !comments.due(in: packet.number).isEmpty {
                var waiting = WaitingPacket(
                    place: place, number: packet.number, holder: holder, process: packet.process,
                    words: SessionCommentDesk.note(
                        of: packet.number, count: comments.said(in: packet.number).count, record: place.record),
                    notice: packet.notice)
                guard sessionChanges.waiting[waiting.id] == nil else { continue }
                // The window may be typing it yet.
                if packet.notice == nil { waiting.until = .now + dependencies.trackerEventPatience }
                sessionChanges.waiting[waiting.id] = waiting
                if packet.notice == nil { leaveNoticeInTime(waiting.id) }
            }
        }
    }

    /// The changes of session [key] are gone, and what it was to hear of
    /// them with them.
    func forgetPackets(_ key: String) {
        for (id, waiting) in sessionChanges.waiting where waiting.place.session == key {
            sessionChanges.waiting[id] = nil
        }
        guard let holder = Self.holder(ofSession: key), case let .session(vendor, sessionID) = holder else { return }
        commentNoticeBox?.remove(vendor: vendor, sessionID: sessionID)
        for case let due in FeedDue.read(feedDueBox?.read(vendor: vendor, sessionID: sessionID) ?? "") {
            if case .comments = due { paidTheFeed(due, holder: holder) }
        }
    }

    // MARK: The session's

    /// `answer_comments` of a session's own changes: its answers to the
    /// comments on the changes [record], or, with none, what waits for one.
    func answerSessionComments(
        _ record: String?, answers: [TrackerCommentAnswer], context: RequestContext
    ) async throws -> HelperRouteResponse {
        let agent = try await trackerAgent(context)
        guard let holder = Self.trackerHolder(agent.holder), case let .session(vendor, id) = holder,
            let key = ChangeOwner.session(vendor: vendor, id: id)?.folder
        else { throw TrackerAgentRefusal.notInASession }
        if record == nil, !answers.isEmpty { throw SessionCommentRefusal.unnamed }
        let all = await commentPlaces(key)
        let places = all.filter { record == nil || $0.record == record }
        if let record, places.isEmpty { throw SessionCommentRefusal.notYours(record: record) }
        guard !answers.isEmpty, let place = places.first else { return try await openSessionComments(places, holder) }

        let comments = try await sessionChanges.comments.answer(
            answers, in: place, by: agent.title, at: Int(dependencies.clock().timeIntervalSince1970))
        for waiting in sessionChanges.waiting.values
        where waiting.place == place && comments.isAnswered(packet: waiting.number, by: answers) {
            waiting.notice.map { _ = commentNoticeBox?.remove(named: $0) }
            await noteDelivered(waiting)
        }
        let due = comments.due()
        if due.isEmpty { paidTheFeed(.comments(place.record), holder: holder) }
        var payload: [String: JSONValue] = [
            "changes": .string(place.record), "answered": .array(answers.map { .number(Double($0.comment)) }),
        ]
        if !due.isEmpty { payload["open_comments"] = .array(due.map { .number(Double($0.number)) }) }
        let added = Self.addedWords(to: answers, in: comments)
        if !added.isEmpty { payload["owner_added"] = .array(added) }
        await touchSessionChanges(key)
        return HelperRouteResponse(type: "tracker_comments_answered", payload: payload)
    }

    /// The comments at [places] that wait for an answer, each with the name
    /// of its changes, and what the owner said of their packets as a whole.
    /// The session has read the packets then.
    private func openSessionComments(_ places: [SessionCommentPlace], _ holder: LeaseHolder) async throws
        -> HelperRouteResponse
    {
        var room = TrackerLineComments.longestEntry
        var said: [JSONValue] = []
        var packets: [JSONValue] = []
        var left = 0
        for place in places {
            var toldPackets: Set<Int> = []
            let comments = try sessionChanges.comments.read(place)
            let due = comments.due()
            for comment in due {
                var fields: [String: JSONValue] = [
                    "changes": .string(place.record), "comment": .number(Double(comment.number)),
                    "packet": .number(Double(comment.asked)), "file": .string(comment.place.file),
                    "lines": .string(comment.place.linesSaid), "words": .string(comment.words()),
                ]
                if !comment.place.code.isEmpty { fields["code"] = .array(comment.place.code.map(JSONValue.string)) }
                // A packet goes with the first comment of it, or waits with it.
                let theirs = comments.packets.filter { packet in
                    !packet.words.isEmpty && !toldPackets.contains(packet.number)
                        && comment.thread.contains { $0.answer == nil && $0.packet == packet.number }
                }
                let whole = theirs.map { packet in
                    JSONValue.object([
                        "changes": .string(place.record), "packet": .number(Double(packet.number)),
                        "words": .string(packet.words),
                    ])
                }
                let size = (try? JSONEncoder().encode(JSONValue.array(whole + [.object(fields)])).count) ?? 0
                guard left == 0, said.isEmpty || size <= room else {
                    left += 1
                    continue
                }
                room -= size
                said.append(.object(fields))
                packets += whole
                toldPackets.formUnion(theirs.map(\.number))
            }
            if !due.isEmpty { owesTheFeed(.comments(place.record), holder: holder) }
            for waiting in sessionChanges.waiting.values where waiting.place == place {
                guard let notice = waiting.notice else { continue }
                commentNoticeBox?.remove(named: notice)
                await noteDelivered(waiting)
            }
        }
        var payload: [String: JSONValue] = ["comments": .array(said)]
        if !packets.isEmpty { payload["packets"] = .array(packets) }
        if left > 0 { payload["more"] = .number(Double(left)) }
        return HelperRouteResponse(type: "session_open_comments", payload: payload)
    }
}

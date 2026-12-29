import Foundation

// The queues saqlume shows and does not keep (task 604): `show_queue`, and the
// owner's hand on them. Only a press allows one. Words would not say which of
// two asks they answer, nor whether the owner saw the command, and the window
// will run it by itself for as long as it is shown.

extension LiveHelperDaemon {
    /// Puts a queue's command to the owner, or its removal, and is refused till
    /// they press; the same again after the press says it is so.
    func showQueue(_ asked: OutsideQueueRequest, context: RequestContext) async throws -> HelperRouteResponse {
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        guard QueueDescription.isName(asked.name) else { throw QueueRefusal.badName }
        let agent: TrackerAgent
        do {
            agent = try await trackerAgent(context)
        } catch TrackerAgentRefusal.notInASession {
            throw QueueRefusal.notInASession
        }
        let was = outsideQueue(asked.name)
        var command: String?
        if asked.remove {
            guard was != nil else { throw QueueRefusal.notShown(asked.name) }
        } else {
            guard let line = OutsideQueue.command(asked.command) else { throw QueueRefusal.badCommand }
            if let was, was.command == line {
                return HelperRouteResponse(type: "queue_shown", payload: [
                    "queue": .string(was.name), "command": .string(was.command), "allowed": .bool(true),
                ])
            }
            guard was != nil || outsideQueues.count < OutsideQueue.most else { throw QueueRefusal.tooManyShown }
            command = line
        }
        let proposal = QueueProposal(
            project: QueueProposal.noProject, name: asked.name, shape: command.map(QueueProposal.Shape.outside))
        let session = await queueAsker(agent, context: context)
        _ = try await heardSinceDeclined(proposal, by: agent, context: context)
        settleQueueAsks(hall)
        queueAsks.propose(proposal, was: was?.shape, by: session, at: dependencies.clock())
        await publishIncidentSnapshot()
        throw QueueRefusal.ownerPress(asked.name, command: command, own: session.own)
    }

    /// `remove_outside_queue`: the owner wants it shown no more.
    func removeOutsideQueue(_ name: String, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        guard let hall = loadDeskWiring.hall else { throw LiveHelperDaemonError.stageUnavailable }
        guard outsideQueue(name) != nil else { throw QueueRefusal.notShown(name) }
        if case let .failed(reason) = changeOutside(name, to: nil) { throw QueueRefusal.failed(name, reason) }
        settleQueueAsks(hall)
        await publishIncidentSnapshot()
        return HelperRouteResponse(type: "outside_queue_removed", payload: ["queue": .string(name)])
    }

    func outsideQueue(_ name: String) -> OutsideQueue? { outsideQueues.first { $0.name == name } }

    /// Writes the queue `name` as `queue`, nil to show it no more; with `was`,
    /// only while it is still that one.
    func changeOutside(
        _ name: String, to queue: OutsideQueue?, was: QueueProposal.Shape?? = nil
    ) -> QueueHall.Changed {
        if case let .some(expected) = was, outsideQueue(name)?.shape != expected { return .moved }
        var all = outsideQueues
        let place = all.firstIndex { $0.name == name }
        switch (place, queue) {
        case let (place?, queue?): all[place] = queue
        case let (place?, nil): all.remove(at: place)
        case let (nil, queue?):
            guard all.count < OutsideQueue.most else { return .failed("\(OutsideQueue.most) are shown already") }
            all.append(queue)
        case (nil, nil): return .done
        }
        do {
            guard let file = outsideQueuesFile else { return .failed("the helper is starting") }
            try file.write(all)
        } catch {
            return .failed(error.localizedDescription)
        }
        outsideQueues = all
        return .done
    }

    /// Before the asks are read: an ask is dropped when its queue is another.
    func readOutsideQueues(from folder: URL) {
        let file = OutsideQueuesFile(folder: folder)
        do {
            outsideQueues = try file.read()
        } catch {
            logFailure(component: "outside_queues", operation: "read", error: error)
        }
        outsideQueuesFile = file
    }
}

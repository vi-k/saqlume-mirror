import Foundation

actor RequestRouter {
    private static let maximumFramedMessageByteCount = 1_048_576

    /// Routes the helper had once, by the one that took each one's place. A
    /// saqlume-mcp keeps the tool list it started with for the whole of its
    /// session, and after an update it may still call one of these: the
    /// answer then names the new tool. The code stays `unknown_request`,
    /// which the window reads as a helper older than its request.
    private static let retiredRoutes = ["capture_window": "capture_screen"]
    private var snapshot: Snapshot?
    /// The number the helper gave `snapshot` when it published it; 0 for
    /// none. See `updateSnapshot(_:generation:)`.
    private var snapshotGeneration: UInt64 = 0
    private let runtimeHandler: (any HelperRequestHandling)?
    private var nextSubscriberID = 0
    private var subscribers: [Int: AsyncStream<ServerEventEnvelope>.Continuation] = [:]
    /// The same subscribers again, for calls to the window. Kept apart from the
    /// snapshots because the two streams buffer differently: see
    /// `appCallEvents()`.
    private var appCallSubscribers: [Int: AsyncStream<ServerEventEnvelope>.Continuation] = [:]

    /// When the running helper was built, when it could tell.
    ///
    /// The helper is not raised by a rebuild but by a registration cycle the owner
    /// runs by hand, so it falls behind the code on disk regularly. Nothing on the
    /// wire said so, and the file in the bundle cannot: that is the helper he
    /// would get, not the one he has.
    private let builtAt: Date?

    /// Which release this helper is.
    ///
    /// The moment above answers «is this the helper the last build made», which
    /// is the owner's question while he builds. This answers «is this the helper
    /// that shipped with the application in front of me», which is everyone
    /// else's: a reinstall leaves the old one registered against a bundle that
    /// is gone. One number for both, because they travel in one bundle.
    private let version: String?

    init(
        snapshot: Snapshot? = nil,
        runtimeHandler: (any HelperRequestHandling)? = nil,
        builtAt: Date? = nil,
        version: String? = nil
    ) {
        self.snapshot = snapshot
        self.runtimeHandler = runtimeHandler
        self.builtAt = builtAt
        self.version = version
    }

    /// Passed on to the runtime; nonisolated, so a connection's start and end
    /// never wait behind the router.
    nonisolated func connectionOpened(_ connection: UInt64) {
        runtimeHandler?.connectionOpened(connection)
    }

    nonisolated func connectionClosed(_ connection: UInt64) async {
        await runtimeHandler?.connectionClosed(connection)
    }

    nonisolated func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        runtimeHandler?.loadEvents(connection: connection)
    }

    /// Passed on to whoever keeps the journal; a router without one keeps none.
    func noteSlowRoute(_ route: SlowRoute) async {
        await runtimeHandler?.noteSlowRoute(route)
    }

    /// `context` defaults to `.unknown` so that the many tests that drive the
    /// router without a socket stay as they are; the socket server, the only
    /// production caller, always passes what it read from the peer. A caller
    /// that forgets it is refused the owner's locks, not let through.
    func handle(
        _ request: RequestEnvelope,
        context: RequestContext = .unknown
    ) async -> ResponseEnvelope {
        if request.protocolVersion != SaqlumeCore.protocolVersion {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "incompatible_protocol",
                message: """
                The Saqlume helper speaks protocol version \
                \(SaqlumeCore.protocolVersion), the caller speaks version \
                \(request.protocolVersion)
                """
            )
        }

        switch request.type {
        case "hello":
            var payload: [String: JSONValue] = [
                "protocol_version": .number(Double(SaqlumeCore.protocolVersion)),
            ]
            // Absent rather than null when unknown: a helper too old to know its
            // own moment and one that cannot read its own file are the same thing
            // to the panel — nothing to show.
            if let builtAt {
                payload["built_at"] = .string(ProtocolCodec.wireMoment(builtAt))
            }
            if let version {
                payload["version"] = .string(version)
            }
            return successResponse(
                requestID: request.requestID,
                type: "hello",
                payload: payload
            )
        case "get_snapshot":
            guard let snapshot, let payload = try? ProtocolCodec.encodeDomain(snapshot) else {
                return errorResponse(
                    requestID: request.requestID,
                    type: request.type,
                    code: "snapshot_unavailable",
                    message: "No saqlume snapshot is available"
                )
            }
            let response = successResponse(
                requestID: request.requestID,
                type: "snapshot",
                payload: payload
            )
            guard Self.fitsFrame(response) else {
                return errorResponse(
                    requestID: request.requestID,
                    type: request.type,
                    code: "snapshot_too_large",
                    message: "The live snapshot exceeds the safe IPC limit"
                )
            }
            return response
        case "subscribe_snapshots":
            return successResponse(requestID: request.requestID, type: "subscribed", payload: [:])
        default:
            return await handleRuntimeRequest(request, context: context)
        }
    }

    /// The routes a wrapper asks through the file box (`LoadMailbox`): the
    /// desk's three of a run's own, and nothing else, whatever the line says.
    static let boxRoutes: Set<HelperRouteKind> = [.takeLoadPlace, .loadPlaceLocked, .loadPlaceMissed]

    /// A line of the file box: answered as the socket would answer it, if it
    /// asks one of `boxRoutes`.
    func handleBoxLine(_ request: RequestEnvelope, context: RequestContext) async -> ResponseEnvelope {
        guard request.protocolVersion == SaqlumeCore.protocolVersion,
              let kind = HelperRouteKind(rawValue: request.type), Self.boxRoutes.contains(kind)
        else {
            if request.protocolVersion != SaqlumeCore.protocolVersion {
                return await handle(request, context: context)
            }
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "unknown_request",
                message: "The file box takes only a run's own requests of the load desk"
            )
        }
        return await handleRuntimeRequest(request, context: context)
    }

    private func handleRuntimeRequest(
        _ request: RequestEnvelope,
        context: RequestContext
    ) async -> ResponseEnvelope {
        guard let kind = HelperRouteKind(rawValue: request.type) else {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "unknown_request",
                message: Self.retiredRoutes[request.type].map {
                    "\(request.type) is gone: use \($0). A saqlume-mcp started before "
                        + "saqlume was updated still lists the old tool; restart the "
                        + "session to load the new list."
                } ?? "Unknown saqlume request type"
            )
        }
        let typedRequest: HelperRouteRequest
        var context = context
        do {
            var payload = request.payload
            if kind.namesAThread, let thread = payload.removeValue(forKey: "thread") {
                context = context.naming(thread: try HelperRouteRequest.threadID(thread))
            }
            typedRequest = try HelperRouteRequest.decode(kind: kind, payload: payload)
        } catch {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "invalid_request",
                message: "Invalid saqlume request payload"
            )
        }
        guard let runtimeHandler else {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "runtime_unavailable",
                message: "The helper runtime is unavailable"
            )
        }
        do {
            let response = try await runtimeHandler.handle(typedRequest, context: context)
            return successResponse(
                requestID: request.requestID,
                type: response.type,
                payload: response.payload
            )
        } catch let failure as any HelperRouteFailure {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: failure.routeFailureCode,
                message: failure.routeFailureMessage
            )
        } catch {
            return errorResponse(
                requestID: request.requestID,
                type: request.type,
                code: "request_failed",
                message: "The helper request could not be completed"
            )
        }
    }

    /// Takes `snapshot` as the one to answer with and sends it to the
    /// subscribers.
    ///
    /// The helper publishes from several tasks, and each hands its snapshot
    /// over in a hop of its own after keeping it as the newest
    /// (`LiveHelperSharedState.set(snapshot:)`); the hops may arrive in any
    /// order. One whose `generation` is not above the last taken is older than
    /// what the window has, and is dropped: the newer was built over it. A
    /// snapshot without one (a router driven by hand) is always taken.
    func updateSnapshot(_ snapshot: Snapshot, generation: UInt64? = nil) {
        if let generation {
            guard generation > snapshotGeneration else { return }
            snapshotGeneration = generation
        }
        self.snapshot = snapshot
        guard let payload = try? ProtocolCodec.encodeDomain(snapshot),
              let event = try? ServerEventEnvelope(type: "snapshot", payload: payload),
              Self.fitsFrame(event)
        else { return }
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }

    func snapshotEvents() -> AsyncStream<ServerEventEnvelope> {
        let subscriberID = nextSubscriberID
        nextSubscriberID += 1
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            subscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubscriber(subscriberID) }
            }
        }
    }

    private func removeSubscriber(_ subscriberID: Int) {
        subscribers.removeValue(forKey: subscriberID)
    }

    /// Calls to the window, one stream per subscriber, losing nothing.
    ///
    /// The snapshot stream keeps only the newest event, which is right for
    /// snapshots — each stands in for the one before — and wrong for these:
    /// an agent waits on every call, and a call coalesced away behind the
    /// snapshot that followed it is an agent told «timed out» by a window that
    /// was there. A call is small, and each has an agent waiting on it, so the
    /// queue is as long as the calls in flight — while the window reads. One
    /// that is connected and has stopped reading keeps the calls that timed out
    /// meanwhile, and they arrive late; each carries the moment its wait ended
    /// (`expires_at`) so that the window drops them instead of acting on them.
    func appCallEvents() -> AsyncStream<ServerEventEnvelope> {
        let subscriberID = nextSubscriberID
        nextSubscriberID += 1
        return AsyncStream(bufferingPolicy: .unbounded) { continuation in
            appCallSubscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeAppCallSubscriber(subscriberID) }
            }
        }
    }

    /// Hands a call to every subscribed window and says how many took it, so
    /// that a call nobody can answer is refused at once rather than waited on.
    /// A call too large for a frame is handed to nobody and is nil rather
    /// than 0: there may well be a window, and the agent is told what is
    /// wrong with its request, not that nothing is open. The routes' own
    /// bounds let one through — sixty-four words of control characters,
    /// which JSON writes six bytes each.
    /// A window listens for the helper's calls: the app runs.
    var hasAppCallSubscriber: Bool { !appCallSubscribers.isEmpty }

    func publishAppCall(_ event: ServerEventEnvelope) -> Int? {
        guard Self.fitsFrame(event) else { return nil }
        var reached = 0
        for continuation in appCallSubscribers.values {
            if case .enqueued = continuation.yield(event) { reached += 1 }
        }
        return reached
    }

    private func removeAppCallSubscriber(_ subscriberID: Int) {
        appCallSubscribers.removeValue(forKey: subscriberID)
    }

    private nonisolated static func fitsFrame(_ response: ResponseEnvelope) -> Bool {
        guard let encoded = try? ProtocolCodec.encodeResponse(response) else { return false }
        return encoded.count + 1 <= maximumFramedMessageByteCount
    }

    private nonisolated static func fitsFrame(_ event: ServerEventEnvelope) -> Bool {
        guard let encoded = try? ProtocolCodec.encodeEvent(event) else { return false }
        return encoded.count + 1 <= maximumFramedMessageByteCount
    }

    private func successResponse(
        requestID: String,
        type: String,
        payload: [String: JSONValue]
    ) -> ResponseEnvelope {
        try! ResponseEnvelope(requestID: requestID, type: type, payload: payload)
    }

    private func errorResponse(
        requestID: String,
        type: String,
        code: String,
        message: String
    ) -> ResponseEnvelope {
        try! ResponseEnvelope(
            requestID: requestID,
            type: type,
            error: ProtocolErrorPayload(code: code, message: message)
        )
    }
}

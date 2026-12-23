import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import SaqlumeCore

final class TelegramPollerTests: XCTestCase {
    func testAPISendsOpaqueConfirmAndCancelCallbacksAsInlineKeyboard() async throws {
        let transport = RecordingTelegramTransport(data: Data(#"{"ok":true}"#.utf8))
        let api = try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: transport
        )

        try await api.sendMessage(
            chatID: 42,
            text: "Confirm stopping 3 processes?",
            confirmCallbackData: "1.opaque_confirm.1000",
            cancelCallbackData: "0.opaque_cancel.1000"
        )

        let requests = await transport.requests()
        let request = try XCTUnwrap(requests.first)
        let body = try XCTUnwrap(request.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let markup = try XCTUnwrap(object["reply_markup"] as? [String: Any])
        let rows = try XCTUnwrap(markup["inline_keyboard"] as? [[[String: String]]])
        XCTAssertEqual(rows, [[
            ["text": "Confirm", "callback_data": "1.opaque_confirm.1000"],
            ["text": "Cancel", "callback_data": "0.opaque_cancel.1000"],
        ]])
        XCTAssertLessThanOrEqual(body.count, TelegramAPI.maximumRequestByteCount)
    }

    func testAPIUsesHTTPSPostBoundedJSONTimeout25AndRestrictedUpdates() async throws {
        let fixture = try telegramFixture("updates-40-42")
        let transport = RecordingTelegramTransport(data: fixture)
        let api = try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: transport
        )

        let updates = try await api.getUpdates(offset: 40)
        let requests = await transport.requests()
        let request = try XCTUnwrap(requests.first)
        let body = try XCTUnwrap(request.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertEqual(updates.map(\.updateID), [40, 41, 41, 42])
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.scheme, "https")
        XCTAssertEqual(request.url?.host, "api.telegram.org")
        XCTAssertEqual(request.url?.lastPathComponent, "getUpdates")
        XCTAssertEqual(object["offset"] as? Int64, 40)
        XCTAssertEqual(object["timeout"] as? Int, 25)
        XCTAssertEqual(object["allowed_updates"] as? [String], ["message", "callback_query"])
        XCTAssertLessThan(body.count, TelegramAPI.maximumRequestByteCount)
    }

    func testAPIRejectsUnsafeEndpointAndTokenPathInjection() {
        let transport = RecordingTelegramTransport(data: Data())
        let unsafeEndpoints = [
            URL(string: "http://api.telegram.org")!,
            URL(string: "https://api.telegram.org.evil.example")!,
            URL(string: "https://api.telegram.org/custom")!,
        ]
        for endpoint in unsafeEndpoints {
            XCTAssertThrowsError(try TelegramAPI(
                token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                endpoint: endpoint,
                transport: transport
            )) { XCTAssertEqual($0 as? TelegramAPIError, .unsafeConfiguration) }
        }
        for token in [
            "",
            "123:x",
            "123456:abc/../getMe",
            "123456:abc?secret=1",
            "123456:abc#fragment",
            "١٢٣٤٥٦:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
        ] {
            XCTAssertThrowsError(try TelegramAPI(token: token, transport: transport)) {
                XCTAssertEqual($0 as? TelegramAPIError, .invalidToken)
                XCTAssertFalse(String(describing: $0).contains(token))
            }
        }
    }

    func testAPISanitizesHTTPBotMalformedAndOversizedErrors() async throws {
        let canaries = ["TAINT_RAW_API_DESCRIPTION", "TAINT_MESSAGE_TEXT"]
        let cases: [(Data, Int, TelegramAPIError)] = [
            (try telegramFixture("api-error"), 200, .apiFailure),
            (try telegramFixture("malformed-update"), 200, .malformedResponse),
            (Data(repeating: 0x41, count: TelegramAPI.maximumResponseByteCount + 1), 200, .responseTooLarge),
            (Data("TAINT_MESSAGE_TEXT".utf8), 403, .httpFailure),
            (Data("TAINT_MESSAGE_TEXT".utf8), 503, .unavailable),
        ]

        for (data, status, expected) in cases {
            let api = try TelegramAPI(
                token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                transport: RecordingTelegramTransport(data: data, status: status)
            )
            do {
                _ = try await api.getUpdates(offset: 0)
                XCTFail("Expected sanitized API failure")
            } catch {
                XCTAssertEqual(error as? TelegramAPIError, expected)
                for canary in canaries {
                    XCTAssertFalse(String(describing: error).contains(canary))
                    XCTAssertFalse((error as? LocalizedError)?.errorDescription?.contains(canary) ?? false)
                }
                XCTAssertFalse(String(describing: error).contains("123456:"))
            }
        }
    }

    /// Which failures of a send are Telegram's no to the message, and which say
    /// nothing about it: the queue gives up on the first and waits out the
    /// second (task 460).
    func testASendTellsARefusalFromNoAnswer() async throws {
        let refusals = [400, 401, 403, 404]
        let outages = [429, 500, 502, 503, 504]
        for status in refusals + outages {
            let sender = TelegramAPIDeliverySender(api: try TelegramAPI(
                token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                transport: RecordingTelegramTransport(data: Data("{}".utf8), status: status)
            ))
            do {
                try await sender.send(Self.alert)
                XCTFail("Expected \(status) to fail the send")
            } catch {
                XCTAssertEqual(
                    error as? TelegramAPIError,
                    refusals.contains(status) ? .httpFailure : .unavailable,
                    "status \(status)"
                )
            }
        }
    }

    /// The whole seam at once: the transport's own error, the API over it, the
    /// sender and the queue, as the helper puts them together.
    func testAnAlertOutlivesALostNetworkAndGoesOutOnceItIsBack() async throws {
        let codes: [URLError.Code] = [
            .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .timedOut,
            .networkConnectionLost, .cannotConnectToHost, .secureConnectionFailed,
        ]
        let transport = OutageTelegramTransport(outage: codes)
        let sender = TelegramAPIDeliverySender(api: try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: transport
        ))
        let queue = TelegramDeliveryQueue(persistence: MemoryTelegramStateStore())
        _ = try await queue.enqueue(Self.alert)

        for _ in codes { try await queue.deliver(using: sender) }
        let waiting = try await queue.pending()
        try await queue.deliver(using: sender)
        let left = try await queue.pending()

        XCTAssertEqual(waiting, [Self.alert])
        XCTAssertEqual(left, [])
        let answered = await transport.answeredCount()
        XCTAssertEqual(answered, 1)
    }

    private static let alert = TelegramDeliveryItem(
        stableID: "alert",
        kind: .opening,
        incidentID: "incident-1",
        chatID: 1,
        text: "Fixture alert"
    )

    func testProductionTransportRejectsOversizedContentLengthBeforeReadingBody() async throws {
        let response = HTTPURLResponse(
            url: TelegramAPI.productionEndpoint,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Length": String(TelegramAPI.maximumResponseByteCount + 1),
            ]
        )!

        XCTAssertThrowsError(try URLSessionTelegramTransport.validateResponseMetadata(
            response,
            maximumByteCount: TelegramAPI.maximumResponseByteCount
        )) { error in
            XCTAssertEqual(error as? TelegramAPIError, .responseTooLarge)
        }
    }

    func testProductionTransportCancelsCumulativeBodyAtBoundary() async throws {
        let limit = TelegramAPI.maximumResponseByteCount
        BoundaryURLProtocol.configure(
            contentLength: nil,
            chunks: [
                Data(repeating: 0x41, count: limit),
                Data([0x42]),
                Data([0x43]),
            ],
            stopPast: limit
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BoundaryURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let api = try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: URLSessionTelegramTransport(session: session)
        )

        do {
            _ = try await api.getUpdates(offset: 0)
            XCTFail("Expected a bounded response failure")
        } catch {
            XCTAssertEqual(error as? TelegramAPIError, .responseTooLarge)
        }
        #if os(macOS)
        // Linux's FoundationNetworking does not tell a URLProtocol that its
        // task was cancelled, so there the double sends on; the transport
        // still refuses at the boundary, as above.
        XCTAssertEqual(BoundaryURLProtocol.sentByteCount(), limit + 1)
        #endif
    }

    func testAPIRejectsUpdateContainingMutuallyExclusivePayloads() async throws {
        let data = Data(
            """
            {"ok":true,"result":[{"update_id":90,
              "message":{"message_id":1,"chat":{"id":1,"type":"private"}},
              "callback_query":{"id":"callback","from":{"id":2},
                "message":{"message_id":1,"chat":{"id":1,"type":"private"}},"data":"x"}}]}
            """.utf8
        )
        let api = try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: RecordingTelegramTransport(data: data)
        )

        do {
            _ = try await api.getUpdates(offset: 0)
            XCTFail("Expected mutually exclusive update payloads to be rejected")
        } catch {
            XCTAssertEqual(error as? TelegramAPIError, .malformedResponse)
        }
    }

    func testDistinctUpdatesAdvanceOffsetAfterEffectsAndSkipDuplicateWhileToleratingGaps() async throws {
        let updates = try await fixtureUpdates()
        let api = ScriptedPollingAPI(results: [.success(updates), .success([
            TelegramUpdate(updateID: 50), TelegramUpdate(updateID: 55),
        ])])
        let state = PollerStateStore()
        let queue = TelegramDeliveryQueue(persistence: state)
        let processor = RecordingUpdateProcessor()
        let poller = TelegramPoller(api: api, queue: queue, processor: processor)

        try await poller.pollOnce()
        try await poller.pollOnce()

        let processed = await processor.updateIDs()
        let offsets = await state.offsets()
        let nextOffset = try await state.load().nextOffset
        XCTAssertEqual(processed, [40, 41, 42, 50, 55])
        XCTAssertEqual(offsets, [41, 42, 43, 51, 56])
        XCTAssertEqual(nextOffset, 56)
    }

    func testOffsetFailureRetriesSameUpdateDedupesEnqueueAndBlocksSuffix() async throws {
        let updates = try await fixtureUpdates()
        let api = ScriptedPollingAPI(results: [.success(updates), .success(Array(updates.dropFirst()))])
        let state = PollerStateStore(failOffsetAttempts: [2])
        let queue = TelegramDeliveryQueue(persistence: state)
        let processor = RecordingUpdateProcessor(actions: [41: .message("Bounded response")])
        let poller = TelegramPoller(api: api, queue: queue, processor: processor)

        await XCTAssertThrowsErrorAsyncPoller { try await poller.pollOnce() }
        let firstProcessed = await processor.updateIDs()
        let firstPending = try await queue.pending().map(\.stableID)
        let firstOffset = try await state.load().nextOffset
        XCTAssertEqual(firstProcessed, [40, 41])
        XCTAssertEqual(firstPending, ["telegram.update.41.response"])
        XCTAssertEqual(firstOffset, 41)

        try await poller.pollOnce()
        let processed = await processor.updateIDs()
        let pending = try await queue.pending().map(\.stableID)
        let nextOffset = try await state.load().nextOffset
        XCTAssertEqual(processed, [40, 41, 41, 42])
        XCTAssertEqual(pending, ["telegram.update.41.response"])
        XCTAssertEqual(nextOffset, 43)
    }

    func testDeliveredResponseRemainsDeduplicatedUntilItsOffsetCommits() async throws {
        let update = TelegramUpdate(
            updateID: 41,
            message: TelegramMessage(
                messageID: 701,
                sender: TelegramUser(id: 5_000_000_001),
                chat: TelegramChat(id: -4_000_000_001, type: .private),
                text: "/status",
                entities: [TelegramMessageEntity(type: "bot_command", offset: 0, length: 7)]
            )
        )
        let trace = PollerDeliveryTrace()
        let state = DeliveryBeforeOffsetFailureStore(initialOffset: 41, trace: trace)
        let queue = TelegramDeliveryQueue(persistence: state)
        let api = ScriptedPollingAPI(results: [.success([update]), .success([update])])
        let processor = TracingRetryUpdateProcessor(trace: trace)
        let poller = TelegramPoller(
            api: api,
            queue: queue,
            processor: processor
        )
        let sender = ScriptedPollerDeliverySender(trace: trace)

        let firstPoll = Task { () -> Bool in
            do {
                try await poller.pollOnce()
                return true
            } catch {
                return false
            }
        }
        await state.waitUntilEnqueuePersists()
        let delivery = Task { try await queue.deliver(using: sender) }
        let firstSucceeded = await firstPoll.value
        XCTAssertFalse(firstSucceeded)
        try await delivery.value
        let durableAfterDelivery = await state.load()
        XCTAssertEqual(durableAfterDelivery.nextOffset, 41)
        XCTAssertEqual(durableAfterDelivery.outbox, [])
        XCTAssertEqual(durableAfterDelivery.deliveredUpdateIDs, [41])

        let reloadedQueue = TelegramDeliveryQueue(persistence: state)
        let retryPoller = TelegramPoller(
            api: ScriptedPollingAPI(results: [.success([update])]),
            queue: reloadedQueue,
            processor: processor
        )
        try await retryPoller.pollOnce()
        try await reloadedQueue.deliver(using: sender)

        let sent = await sender.sentIDs()
        XCTAssertEqual(sent, ["telegram.update.41.response"])
        let durableAfterCommit = await state.load()
        XCTAssertEqual(durableAfterCommit.nextOffset, 42)
        XCTAssertEqual(durableAfterCommit.outbox, [])
        XCTAssertEqual(durableAfterCommit.deliveredUpdateIDs, [])
        await trace.append("no-second-send")
        await trace.append("no-second-outbox-item")
        let events = await trace.events()
        XCTAssertEqual(events, [
            "enqueued",
            "send-completed",
            "delivery-tombstone-durably-persisted",
            "offset-write-attempted",
            "offset-write-failed",
            "same-update-retried",
            "offset-write-committed",
            "no-second-send",
            "no-second-outbox-item",
        ])
    }

    func testProcessingFailureDoesNotAdvanceOrLetSuffixOvertake() async throws {
        let updates = try await fixtureUpdates()
        let state = PollerStateStore()
        let processor = RecordingUpdateProcessor(failingUpdateIDs: [41])
        let poller = TelegramPoller(
            api: ScriptedPollingAPI(results: [.success(updates)]),
            queue: TelegramDeliveryQueue(persistence: state),
            processor: processor
        )

        await XCTAssertThrowsErrorAsyncPoller { try await poller.pollOnce() }

        let processed = await processor.updateIDs()
        let nextOffset = try await state.load().nextOffset
        XCTAssertEqual(processed, [40, 41])
        XCTAssertEqual(nextOffset, 41)
    }

    func testAcceptedCallbackIsAnsweredEvenWithoutVisibleAction() async throws {
        let updates = try await fixtureUpdates()
        let callback = try XCTUnwrap(updates.last)
        let api = ScriptedPollingAPI(results: [.success([callback])])
        let processor = RecordingUpdateProcessor(acceptedCallbacks: [42: "opaque-callback-42"])
        let state = PollerStateStore(initialOffset: 42)
        let poller = TelegramPoller(
            api: api,
            queue: TelegramDeliveryQueue(persistence: state),
            processor: processor
        )

        try await poller.pollOnce()

        let callbacks = await api.answeredCallbacks()
        XCTAssertEqual(callbacks, ["opaque-callback-42"])
    }

    func testRunUsesCappedExponentialBackoffAndSuccessResetsIt() async {
        let api = ScriptedPollingAPI(results: [
            .failure, .failure, .failure, .failure, .failure, .failure, .failure, .failure,
            .success([]), .failure,
        ])
        let sleep = RecordingPollerSleep(cancelAfter: 9)
        let state = PollerStateStore()
        let poller = TelegramPoller(
            api: api,
            queue: TelegramDeliveryQueue(persistence: state),
            processor: RecordingUpdateProcessor(),
            sleep: sleep.sleep
        )

        await poller.run()

        let delays = await sleep.delays()
        XCTAssertEqual(delays, [1, 2, 4, 8, 16, 32, 60, 60, 1])
    }

    func testCancellationAndRepeatedRunStopNeverOverlapPollingGenerations() async {
        let api = BlockingPollingAPI()
        let state = PollerStateStore()
        let poller = TelegramPoller(
            api: api,
            queue: TelegramDeliveryQueue(persistence: state),
            processor: RecordingUpdateProcessor()
        )
        let first = Task { await poller.run() }
        let second = Task { await poller.run() }
        _ = await api.waitForCalls(1)
        // Both in: a run come after the stop would poll anew, as it should,
        // and the case would wait for it for ever (seen in Fedora, task 108).
        while await poller.runsInForTesting < 2 { await Task.yield() }
        await poller.stop()
        _ = await first.value
        _ = await second.value

        let third = Task { await poller.run() }
        await api.waitForCalls(2)
        await poller.stop()
        _ = await third.value

        let maximum = await api.maximumConcurrentCalls()
        let calls = await api.callCount()
        XCTAssertEqual(maximum, 1)
        XCTAssertEqual(calls, 2)
    }

    func testRunArrivingDuringBlockedStopStartsOneReplacementAfterShutdown() async {
        let api = DelayedFirstCancellationPollingAPI()
        let state = PollerStateStore()
        let poller = TelegramPoller(
            api: api,
            queue: TelegramDeliveryQueue(persistence: state),
            processor: RecordingUpdateProcessor()
        )
        let firstRun = Task { await poller.run() }
        _ = await api.waitForCalls(1)
        let stop = Task { await poller.stop() }
        await api.waitUntilFirstCallIsCancelled()
        let replacementRun = Task { await poller.run() }

        await api.releaseFirstCancelledCall()
        await stop.value
        let replacementStarted = await api.waitForCalls(2, maximumYields: 1_000)
        XCTAssertTrue(replacementStarted)

        await poller.stop()
        _ = await firstRun.value
        _ = await replacementRun.value
        let maximum = await api.maximumConcurrentCalls()
        XCTAssertEqual(maximum, 1)
    }

    private func fixtureUpdates() async throws -> [TelegramUpdate] {
        let api = try TelegramAPI(
            token: "123456:fixture_token_ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            transport: RecordingTelegramTransport(data: try telegramFixture("updates-40-42"))
        )
        return try await api.getUpdates(offset: 0)
    }
}

private actor RecordingTelegramTransport: TelegramTransport {
    private let data: Data
    private let status: Int
    private var recorded: [URLRequest] = []
    init(data: Data, status: Int = 200) { self.data = data; self.status = status }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorded.append(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        return (data, response)
    }
    func requests() -> [URLRequest] { recorded }
}

/// No network for as many sends as it is given errors, then Telegram.
private actor OutageTelegramTransport: TelegramTransport {
    private var outage: [URLError.Code]
    private var answered = 0
    init(outage: [URLError.Code]) { self.outage = outage }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if !outage.isEmpty { throw URLError(outage.removeFirst()) }
        answered += 1
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        return (Data(#"{"ok":true,"result":{}}"#.utf8), response)
    }
    func answeredCount() -> Int { answered }
}

private actor ScriptedPollingAPI: TelegramPollingAPI {
    enum Result { case success([TelegramUpdate]), failure }
    private var results: [Result]
    private var callbacks: [String] = []
    init(results: [Result]) { self.results = results }
    func getUpdates(offset: Int64) async throws -> [TelegramUpdate] {
        guard !results.isEmpty else { throw CancellationError() }
        switch results.removeFirst() {
        case let .success(updates): return updates
        case .failure: throw PollerFixtureError.network
        }
    }
    func answerCallbackQuery(id: String) async throws { callbacks.append(id) }
    func answeredCallbacks() -> [String] { callbacks }
}

private actor PollerStateStore: TelegramStatePersisting {
    private var state: TelegramPersistentState
    private var setAttempts = 0
    private var recordedOffsets: [Int64] = []
    private let failOffsetAttempts: Set<Int>
    init(initialOffset: Int64 = 0, failOffsetAttempts: Set<Int> = []) {
        state = TelegramPersistentState(nextOffset: initialOffset)
        self.failOffsetAttempts = failOffsetAttempts
    }
    func load() throws -> TelegramPersistentState { state }
    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) throws {
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) throws {
        setAttempts += 1
        if failOffsetAttempts.contains(setAttempts) { throw PollerFixtureError.persistence }
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
        recordedOffsets.append(offset)
    }
    func offsets() -> [Int64] { recordedOffsets }
}

private actor DeliveryBeforeOffsetFailureStore: TelegramStatePersisting {
    private var state: TelegramPersistentState
    private var firstOffsetWrite = true
    private var didPersistEnqueue = false
    private let trace: PollerDeliveryTrace

    init(initialOffset: Int64, trace: PollerDeliveryTrace) {
        state = TelegramPersistentState(nextOffset: initialOffset)
        self.trace = trace
    }

    func load() -> TelegramPersistentState { state }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async {
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
        if outbox.isEmpty {
            await trace.append("delivery-tombstone-durably-persisted")
        } else {
            didPersistEnqueue = true
            await trace.append("enqueued")
        }
    }

    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) async throws {
        if firstOffsetWrite {
            firstOffsetWrite = false
            for _ in 0..<100_000 {
                if await trace.contains("delivery-tombstone-durably-persisted") { break }
                await Task.yield()
            }
            await trace.append("offset-write-attempted")
            await trace.append("offset-write-failed")
            throw PollerFixtureError.persistence
        }
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
        await trace.append("offset-write-committed")
    }

    func waitUntilEnqueuePersists() async {
        while !didPersistEnqueue { await Task.yield() }
    }
}

private actor ScriptedPollerDeliverySender: TelegramDeliverySending {
    private var ids: [String] = []
    private let trace: PollerDeliveryTrace
    init(trace: PollerDeliveryTrace) { self.trace = trace }
    func send(_ item: TelegramDeliveryItem) async {
        ids.append(item.stableID)
        await trace.append("send-completed")
    }
    func sentIDs() -> [String] { ids }
}

private actor PollerDeliveryTrace {
    private var values: [String] = []
    func append(_ value: String) { values.append(value) }
    func contains(_ value: String) -> Bool { values.contains(value) }
    func events() -> [String] { values }
}

private actor TracingRetryUpdateProcessor: TelegramUpdateProcessing {
    private var attempts = 0
    private let trace: PollerDeliveryTrace

    init(trace: PollerDeliveryTrace) { self.trace = trace }

    func process(update: TelegramUpdate) async -> TelegramUpdateOutcome {
        attempts += 1
        if attempts == 2 { await trace.append("same-update-retried") }
        return TelegramUpdateOutcome(action: .message("Bounded response"))
    }
}

private actor RecordingUpdateProcessor: TelegramUpdateProcessing {
    private var ids: [Int64] = []
    private let actions: [Int64: BotAction]
    private let acceptedCallbacks: [Int64: String]
    private let failingUpdateIDs: Set<Int64>
    init(
        actions: [Int64: BotAction] = [:],
        acceptedCallbacks: [Int64: String] = [:],
        failingUpdateIDs: Set<Int64> = []
    ) {
        self.actions = actions
        self.acceptedCallbacks = acceptedCallbacks
        self.failingUpdateIDs = failingUpdateIDs
    }
    func process(update: TelegramUpdate) throws -> TelegramUpdateOutcome {
        ids.append(update.updateID)
        if failingUpdateIDs.contains(update.updateID) { throw PollerFixtureError.processing }
        return TelegramUpdateOutcome(
            action: actions[update.updateID] ?? .none,
            acceptedCallbackQueryID: acceptedCallbacks[update.updateID]
        )
    }
    func updateIDs() -> [Int64] { ids }
}

private actor RecordingPollerSleep {
    private var values: [TimeInterval] = []
    private let cancelAfter: Int
    init(cancelAfter: Int) { self.cancelAfter = cancelAfter }
    func sleep(_ delay: TimeInterval) async throws {
        values.append(delay)
        if values.count >= cancelAfter { throw CancellationError() }
    }
    func delays() -> [TimeInterval] { values }
}

private actor BlockingPollingAPI: TelegramPollingAPI {
    private var calls = 0
    private var concurrent = 0
    private var maximum = 0
    func getUpdates(offset: Int64) async throws -> [TelegramUpdate] {
        calls += 1
        concurrent += 1
        maximum = max(maximum, concurrent)
        defer { concurrent -= 1 }
        try await Task.sleep(for: .seconds(60))
        return []
    }
    func answerCallbackQuery(id: String) async throws {}
    func waitForCalls(_ expected: Int) async {
        while calls < expected { await Task.yield() }
    }
    func maximumConcurrentCalls() -> Int { maximum }
    func callCount() -> Int { calls }
}

private actor DelayedFirstCancellationPollingAPI: TelegramPollingAPI {
    private var calls = 0
    private var concurrent = 0
    private var maximum = 0
    private var firstContinuation: CheckedContinuation<Void, Never>?
    private var firstCancelled = false

    func getUpdates(offset: Int64) async throws -> [TelegramUpdate] {
        calls += 1
        concurrent += 1
        maximum = max(maximum, concurrent)
        defer { concurrent -= 1 }
        if calls == 1 {
            await withTaskCancellationHandler {
                await withCheckedContinuation { firstContinuation = $0 }
            } onCancel: {
                Task { await self.recordFirstCancellation() }
            }
            throw CancellationError()
        }
        try await Task.sleep(for: .seconds(60))
        return []
    }

    func answerCallbackQuery(id: String) async throws {}

    func waitForCalls(_ expected: Int, maximumYields: Int = 10_000) async -> Bool {
        for _ in 0..<maximumYields {
            if calls >= expected { return true }
            await Task.yield()
        }
        return calls >= expected
    }

    func waitUntilFirstCallIsCancelled() async {
        while !firstCancelled { await Task.yield() }
    }

    func releaseFirstCancelledCall() {
        firstContinuation?.resume()
        firstContinuation = nil
    }

    func maximumConcurrentCalls() -> Int { maximum }

    private func recordFirstCancellation() { firstCancelled = true }
}

private final class BoundaryURLProtocol: URLProtocol, @unchecked Sendable {
    private static let state = BoundaryURLProtocolState()

    /// With [stopPast], once more than that many bytes are sent the next
    /// chunk waits for the transport's cancel, up to ten seconds. A fixed
    /// 20 ms between chunks used to be the whole wait, and under load a
    /// transport that cancels at once had not yet been heard by then.
    static func configure(contentLength: Int?, chunks: [Data], stopPast: Int? = nil) {
        state.configure(contentLength: contentLength, chunks: chunks, stopPast: stopPast)
    }

    static func sentByteCount() -> Int {
        state.sentByteCount()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let script = Self.state.script()
        var headers: [String: String] = [:]
        if let contentLength = script.0 {
            headers["Content-Length"] = String(contentLength)
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in script.1 {
            Thread.sleep(forTimeInterval: 0.02)
            if let past = script.2, Self.state.sentByteCount() > past {
                Self.state.waitForStop(of: self, upTo: 10)
            }
            guard !Self.state.isStopped(self) else { return }
            Self.state.recordSent(chunk.count)
            client?.urlProtocol(self, didLoad: chunk)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.state.stop(self)
    }
}

private final class BoundaryURLProtocolState: @unchecked Sendable {
    private let lock = NSLock()
    private var contentLength: Int?
    private var chunks: [Data] = []
    private var stopPast: Int?
    private var bytesSent = 0
    private var stoppedIDs: Set<ObjectIdentifier> = []

    func configure(contentLength: Int?, chunks: [Data], stopPast: Int?) {
        lock.withLock {
            self.contentLength = contentLength
            self.chunks = chunks
            self.stopPast = stopPast
            bytesSent = 0
            stoppedIDs.removeAll()
        }
    }

    func script() -> (Int?, [Data], Int?) {
        lock.withLock { (contentLength, chunks, stopPast) }
    }

    func recordSent(_ count: Int) {
        lock.withLock { bytesSent += count }
    }

    func sentByteCount() -> Int {
        lock.withLock { bytesSent }
    }

    func stop(_ protocolInstance: BoundaryURLProtocol) {
        lock.withLock { _ = stoppedIDs.insert(ObjectIdentifier(protocolInstance)) }
    }

    func isStopped(_ protocolInstance: BoundaryURLProtocol) -> Bool {
        lock.withLock { stoppedIDs.contains(ObjectIdentifier(protocolInstance)) }
    }

    func waitForStop(of protocolInstance: BoundaryURLProtocol, upTo seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while !isStopped(protocolInstance), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
    }
}

private enum PollerFixtureError: Error { case network, persistence, processing }

private func telegramFixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/telegram")
        .appendingPathComponent(name)
        .appendingPathExtension("json")
    return try Data(contentsOf: url)
}

private func XCTAssertThrowsErrorAsyncPoller(
    _ expression: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected an error", file: file, line: line)
    } catch {}
}

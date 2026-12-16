import Foundation

protocol TelegramUpdateProcessing: Sendable {
    func process(update: TelegramUpdate) async throws -> TelegramUpdateOutcome
}

actor TelegramPoller {
    typealias Sleep = @Sendable (_ delay: TimeInterval) async throws -> Void

    private let api: any TelegramPollingAPI
    private let queue: TelegramDeliveryQueue
    private let processor: any TelegramUpdateProcessing
    private let sleep: Sleep
    private var loopTask: Task<Void, Never>?
    private var loopGeneration: UInt64?
    private var generation: UInt64 = 0
    private var desiredRunning = false
    /// How many `run` calls are in: a test that starts two at once waits
    /// for both before it stops them, or the later one, come after the stop,
    /// would start polling anew.
    private(set) var runsInForTesting = 0

    init(
        api: any TelegramPollingAPI,
        queue: TelegramDeliveryQueue,
        processor: any TelegramUpdateProcessing,
        sleep: @escaping Sleep = TelegramPoller.defaultSleep
    ) {
        self.api = api
        self.queue = queue
        self.processor = processor
        self.sleep = sleep
    }

    func run() async {
        runsInForTesting += 1
        defer { runsInForTesting -= 1 }
        desiredRunning = true
        while desiredRunning {
            if let loopTask {
                let awaitedGeneration = loopGeneration
                await loopTask.value
                if loopGeneration == awaitedGeneration {
                    self.loopTask = nil
                    loopGeneration = nil
                }
                continue
            }
            generation &+= 1
            let activeGeneration = generation
            let task = Task { [weak self] in
                guard let self else { return }
                await self.pollingLoop(generation: activeGeneration)
            }
            loopTask = task
            loopGeneration = activeGeneration
            await task.value
            if loopGeneration == activeGeneration {
                loopTask = nil
                loopGeneration = nil
            }
        }
    }

    func stop() async {
        desiredRunning = false
        generation &+= 1
        let stoppingGeneration = loopGeneration
        guard let task = loopTask else { return }
        task.cancel()
        await task.value
        if loopGeneration == stoppingGeneration {
            loopTask = nil
            loopGeneration = nil
        }
    }

    func pollOnce() async throws {
        try await pollOnce(generation: nil)
    }

    private func pollingLoop(generation activeGeneration: UInt64) async {
        var backoff: TimeInterval = 1
        while isActive(activeGeneration) {
            do {
                try await pollOnce(generation: activeGeneration)
                guard isActive(activeGeneration) else { return }
                backoff = 1
            } catch is CancellationError {
                clearDesiredRunningIfCurrent(activeGeneration)
                return
            } catch {
                guard isActive(activeGeneration) else { return }
                do {
                    try await sleep(backoff)
                } catch is CancellationError {
                    clearDesiredRunningIfCurrent(activeGeneration)
                    return
                } catch {
                    clearDesiredRunningIfCurrent(activeGeneration)
                    return
                }
                guard isActive(activeGeneration) else { return }
                backoff = min(backoff * 2, 60)
            }
        }
    }

    private func pollOnce(generation activeGeneration: UInt64?) async throws {
        let initialOffset = try await queue.requestedOffset()
        try ensureActive(activeGeneration)
        var nextOffset = initialOffset
        let updates = try await api.getUpdates(offset: nextOffset)
        try ensureActive(activeGeneration)
        var seen: Set<Int64> = []
        for update in updates {
            try ensureActive(activeGeneration)
            guard update.updateID >= nextOffset, seen.insert(update.updateID).inserted else { continue }
            let outcome = try await processor.process(update: update)
            try ensureActive(activeGeneration)

            let response: (
                text: String,
                confirm: String?,
                cancel: String?,
                confirmLabel: String?,
                cancelLabel: String?
            )? = switch outcome.action {
            case let .message(text): (text, nil, nil, nil, nil)
            case let .confirmation(message, confirm, cancel, confirmLabel, cancelLabel):
                (message, confirm, cancel, confirmLabel, cancelLabel)
            case .none, .stop: nil
            }
            if let response {
                guard let chatID = Self.chatID(for: update) else {
                    throw TelegramPersistenceError.invalidState
                }
                _ = try await queue.enqueue(TelegramDeliveryItem(
                    stableID: "telegram.update.\(update.updateID).response",
                    kind: .message,
                    incidentID: nil,
                    chatID: chatID,
                    text: response.text,
                    sourceUpdateID: update.updateID,
                    confirmCallbackData: response.confirm,
                    cancelCallbackData: response.cancel,
                    confirmLabel: response.confirmLabel,
                    cancelLabel: response.cancelLabel
                ))
                try ensureActive(activeGeneration)
            }
            if let callbackID = outcome.acceptedCallbackQueryID {
                try await api.answerCallbackQuery(id: callbackID)
                try ensureActive(activeGeneration)
            }
            guard update.updateID < Int64.max else {
                throw TelegramPersistenceError.invalidState
            }
            let committedOffset = update.updateID + 1
            try await queue.commitNextOffset(committedOffset)
            try ensureActive(activeGeneration)
            nextOffset = committedOffset
        }
    }

    private func isActive(_ activeGeneration: UInt64) -> Bool {
        !Task.isCancelled && generation == activeGeneration
    }

    private func clearDesiredRunningIfCurrent(_ activeGeneration: UInt64) {
        if generation == activeGeneration {
            desiredRunning = false
        }
    }

    private func ensureActive(_ activeGeneration: UInt64?) throws {
        if Task.isCancelled { throw CancellationError() }
        if let activeGeneration, generation != activeGeneration { throw CancellationError() }
    }

    private static func chatID(for update: TelegramUpdate) -> Int64? {
        update.message?.chat.id ?? update.callbackQuery?.message?.chat.id
    }

    nonisolated static func defaultSleep(_ delay: TimeInterval) async throws {
        guard delay > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
}

import Foundation

enum HelperRuntimeStage: String, CaseIterable, Sendable {
    case paths
    case persistence
    case sessions
    case sleep
    case ipc
    case sampling
    case telegram

    /// The four phase orders are the whole lifecycle contract, declared once each.
    /// A missing entry used to compile silently and cost a stage that starts and
    /// never flushes, so `HelperRuntimeComponents` refuses an incomplete set.
    static let startOrder: [HelperRuntimeStage] = [
        .paths, .persistence, .sessions, .sleep, .ipc, .sampling, .telegram,
    ]

    /// Telegram and IPC stop taking input before sampling, so nothing new arrives
    /// while the final pass runs.
    static let stopAcceptingOrder: [HelperRuntimeStage] = [
        .telegram, .ipc, .sampling, .sessions, .persistence, .paths, .sleep,
    ]

    /// Sampling flushes first: its final pass produces the transitions that Telegram
    /// then hands over before its delivery loop is stopped.
    static let flushOrder: [HelperRuntimeStage] = [
        .sampling, .telegram, .persistence, .sessions, .ipc, .paths, .sleep,
    ]

    /// Sleep is released last: the assertion must outlive everything that could
    /// still be doing work.
    static let shutdownOrder: [HelperRuntimeStage] = [
        .telegram, .sampling, .ipc, .sessions, .persistence, .paths, .sleep,
    ]
}

struct HelperRuntimeComponent: Sendable {
    private let startOperation: @Sendable () async throws -> Void
    private let stopAcceptingOperation: @Sendable () async throws -> Void
    private let flushOperation: @Sendable () async throws -> Void
    private let shutdownOperation: @Sendable () async throws -> Void

    init(
        start: @escaping @Sendable () async throws -> Void = {},
        stopAccepting: @escaping @Sendable () async throws -> Void = {},
        flush: @escaping @Sendable () async throws -> Void = {},
        shutdown: @escaping @Sendable () async throws -> Void = {}
    ) {
        startOperation = start
        stopAcceptingOperation = stopAccepting
        flushOperation = flush
        shutdownOperation = shutdown
    }

    fileprivate func start() async throws {
        try await startOperation()
    }

    fileprivate func stopAccepting() async throws {
        try await stopAcceptingOperation()
    }

    fileprivate func flush() async throws {
        try await flushOperation()
    }

    fileprivate func shutdown() async throws {
        try await shutdownOperation()
    }
}

public struct HelperRuntimeComponents: Sendable {
    private let byStage: [HelperRuntimeStage: HelperRuntimeComponent]

    init(_ byStage: [HelperRuntimeStage: HelperRuntimeComponent]) {
        let declared = Set(byStage.keys)
        precondition(
            declared == Set(HelperRuntimeStage.allCases),
            "Every runtime stage needs a component."
        )
        for order in [
            HelperRuntimeStage.startOrder,
            HelperRuntimeStage.stopAcceptingOrder,
            HelperRuntimeStage.flushOrder,
            HelperRuntimeStage.shutdownOrder,
        ] {
            precondition(
                Set(order) == declared && order.count == declared.count,
                "Every runtime stage needs a place in every phase order."
            )
        }
        self.byStage = byStage
    }

    fileprivate subscript(stage: HelperRuntimeStage) -> HelperRuntimeComponent? {
        byStage[stage]
    }
}

public struct HelperRuntimeStatus: Equatable, Sendable {
    let isRunning: Bool
    let telegramFailure: String?
    public let shutdownFailure: String?

    public init(
        isRunning: Bool,
        telegramFailure: String?,
        shutdownFailure: String? = nil
    ) {
        self.isRunning = isRunning
        self.telegramFailure = telegramFailure
        self.shutdownFailure = shutdownFailure
    }
}

enum HelperRuntimeError: Error, Equatable, LocalizedError, Sendable {
    case invalidLifecycle

    var errorDescription: String? {
        "The helper runtime lifecycle operation is not valid in its current state."
    }
}

public actor HelperRuntime {
    private enum Lifecycle {
        case stopped
        case starting
        case running
        case shuttingDown
        case terminalFailure
    }

    private let components: HelperRuntimeComponents
    private var lifecycle: Lifecycle = .stopped
    private var started: [(HelperRuntimeStage, HelperRuntimeComponent)] = []
    private var telegramFailure: String?
    private var shutdownFailure: String?

    public init(components: HelperRuntimeComponents) {
        self.components = components
    }

    public func start() async throws {
        guard lifecycle == .stopped else { throw HelperRuntimeError.invalidLifecycle }
        lifecycle = .starting
        telegramFailure = nil
        shutdownFailure = nil

        do {
            for stage in HelperRuntimeStage.startOrder {
                guard let component = components[stage] else { continue }
                do {
                    try await component.start()
                    started.append((stage, component))
                } catch where stage == .telegram {
                    telegramFailure = Self.safeFailureCode(error)
                    // The daemon can raise this stage later from an IPC request, so
                    // the runtime keeps owning its shutdown even though start failed.
                    started.append((stage, component))
                }
            }
            lifecycle = .running
        } catch {
            try? await shutdownStartedComponents()
            lifecycle = .stopped
            throw error
        }
    }

    public func shutdown() async {
        guard lifecycle == .running || lifecycle == .starting else { return }
        lifecycle = .shuttingDown
        do {
            try await shutdownStartedComponents()
            lifecycle = .stopped
        } catch {
            shutdownFailure = Self.safeFailureCode(error)
            lifecycle = .terminalFailure
        }
    }

    public func status() -> HelperRuntimeStatus {
        HelperRuntimeStatus(
            isRunning: lifecycle == .running,
            telegramFailure: telegramFailure,
            shutdownFailure: shutdownFailure
        )
    }

    private func shutdownStartedComponents() async throws {
        let byStage = Dictionary(started, uniquingKeysWith: { _, latest in latest })
        for stage in HelperRuntimeStage.stopAcceptingOrder {
            try await byStage[stage]?.stopAccepting()
        }
        for stage in HelperRuntimeStage.flushOrder {
            try await byStage[stage]?.flush()
        }
        for stage in HelperRuntimeStage.shutdownOrder {
            try await byStage[stage]?.shutdown()
        }
        started.removeAll(keepingCapacity: false)
    }

    private static func safeFailureCode(_ error: any Error) -> String {
        if let localized = error as? any LocalizedError,
           let description = localized.errorDescription,
           description.utf8.count <= 128,
           description.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) {
            return description
        }
        return String(describing: type(of: error))
    }
}

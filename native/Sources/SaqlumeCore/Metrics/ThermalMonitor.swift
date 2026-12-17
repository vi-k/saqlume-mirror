#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

#if os(macOS)
final class ThermalMonitor: @unchecked Sendable {
    private let readState: @Sendable () -> ProcessInfo.ThermalState

    init(readState: @escaping @Sendable () -> ProcessInfo.ThermalState = {
        ProcessInfo.processInfo.thermalState
    }) {
        self.readState = readState
    }

    func currentState() -> ThermalLevel {
        switch readState() {
        case .nominal:
            .nominal
        case .fair:
            .fair
        case .serious:
            .serious
        case .critical:
            .critical
        @unknown default:
            .critical
        }
    }
}

protocol MemoryPressureEventSourcing: Sendable {
    func setEventHandler(_ handler: @escaping @Sendable () -> Void)
    func activate()
    func currentEvent() -> DispatchSource.MemoryPressureEvent
}

private final class DispatchMemoryPressureEventSource: MemoryPressureEventSourcing, @unchecked Sendable {
    private let source: DispatchSourceMemoryPressure

    init(queue: DispatchQueue) {
        source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: queue
        )
    }

    func setEventHandler(_ handler: @escaping @Sendable () -> Void) {
        source.setEventHandler(handler: handler)
    }

    func activate() {
        source.activate()
    }

    func currentEvent() -> DispatchSource.MemoryPressureEvent {
        source.data
    }
}

final class MemoryPressureMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let source: any MemoryPressureEventSourcing
    private var level: MemoryPressureLevel

    convenience init(queue: DispatchQueue = DispatchQueue(label: "com.saqlume.memory-pressure")) {
        self.init(
            source: DispatchMemoryPressureEventSource(queue: queue)
        )
    }

    /// - Parameter baseline: the level right now, read once at start.
    ///   The source only reports *transitions*, and a machine that is fine has
    ///   no transition to report, so a monitor that waited for one never learned
    ///   the resting level at all: the panel said `unknown` for as long as the
    ///   Mac stayed healthy. The rules on `warning` and `critical` still fired —
    ///   what was wrong was the state the owner actually looks at.
    init(
        source: any MemoryPressureEventSourcing,
        baseline: @Sendable () -> MemoryPressureLevel = MemoryPressureMonitor.systemBaseline
    ) {
        self.source = source
        level = baseline()
        source.setEventHandler { [weak self] in
            self?.recordCurrentEvent()
        }
        // Activated after the baseline is in place, so an event that arrives
        // during activation overwrites it rather than racing it.
        source.activate()
    }

    /// What the kernel says the pressure is at this moment.
    ///
    /// `kern.memorystatus_vm_pressure_level` answers with the same three levels
    /// the dispatch source reports, which is why the baseline and the events can
    /// share one vocabulary. A kernel that will not answer leaves `unknown`, and
    /// that is the only honest use left for it.
    static let systemBaseline: @Sendable () -> MemoryPressureLevel = {
        var raw: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &raw, &size, nil, 0) == 0 else {
            return .unknown
        }
        return switch raw {
        case Int32(DispatchSource.MemoryPressureEvent.normal.rawValue): .normal
        case Int32(DispatchSource.MemoryPressureEvent.warning.rawValue): .warning
        case Int32(DispatchSource.MemoryPressureEvent.critical.rawValue): .critical
        default: .unknown
        }
    }

    func currentLevel() -> MemoryPressureLevel {
        lock.withLock { level }
    }

    private func recordCurrentEvent() {
        let event = source.currentEvent()
        let nextLevel: MemoryPressureLevel
        if event.contains(.critical) {
            nextLevel = .critical
        } else if event.contains(.warning) {
            nextLevel = .warning
        } else {
            nextLevel = .normal
        }
        lock.withLock {
            level = nextLevel
        }
    }
}
#endif

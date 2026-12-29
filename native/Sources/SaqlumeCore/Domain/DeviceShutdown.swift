import Foundation

/// A simulator or an emulator the owner turned off from the load block (task
/// 606), as the snapshot shows it: going down, or it did not go.
struct DeviceShutdown: Codable, Equatable, Sendable {
    /// The UDID or the AVD, as its lease names it.
    let device: String
    /// It is still there after the wait; the owner may try again.
    var failed = false
}

/// The devices going down, and what became of those that did not.
struct DeviceShutdowns: Equatable, Sendable {
    private var going: Set<String> = []
    private var failed: Set<String> = []
    /// What each session was told of its device, by the device: the window
    /// takes the same words from its box (`take_lease_notice`), also after
    /// the lease has ended.
    var notices: [String: String] = [:]

    mutating func begin(_ device: String) {
        failed.remove(device)
        going.insert(device)
        notices[device] = nil
    }

    mutating func end(_ device: String, failed: Bool) {
        going.remove(device)
        if failed { self.failed.insert(device) }
    }

    /// Whether [device] is on its way off.
    func isGoing(_ device: String) -> Bool { going.contains(device) }

    /// Forgets the failure of a device that runs no more: it went down late,
    /// or the owner turned it off elsewhere.
    mutating func keepFailures(of running: Set<String>) {
        failed.formIntersection(running)
    }

    var shown: [DeviceShutdown]? {
        let all = going.map { DeviceShutdown(device: $0) }
            + failed.subtracting(going).map { DeviceShutdown(device: $0, failed: true) }
        return all.isEmpty ? nil : all.sorted { $0.device < $1.device }
    }
}

/// What is to be turned off.
enum DeviceShutTarget: Equatable, Sendable {
    case simulator(udid: String)
    /// Every emulator of one AVD running: its console, and its process.
    case emulator(ports: [UInt16], processes: [ProcessIdentity])
}

/// Turns a virtual device off and waits until it is.
struct DeviceShutter: Sendable {
    enum Failure: Error, Equatable {
        case stillRunning
    }

    /// Blocks until the device is off; throws when it is not.
    let shutDown: @Sendable (DeviceShutTarget) throws -> Void

    /// How long one may take: an emulator saves its memory on the way out.
    static let patience: TimeInterval = 60

    static func live(_ coreDevice: CoreDeviceActions) -> DeviceShutter {
        DeviceShutter { target in
            switch target {
            case let .simulator(udid):
                try coreDevice.shutDownSimulator(udid)
            case let .emulator(ports, processes):
                try shutEmulators(
                    ports: ports, processes: processes, kill: { try EmulatorConsole(port: $0).kill() },
                    running: { ProcessIdentity.current($0.pid) == $0 },
                    terminate: { if ProcessIdentity.current($0.pid) == $0 { _ = Libc.kill($0.pid, SIGTERM) } },
                    pause: { Thread.sleep(forTimeInterval: $0) })
            }
        }
    }

    /// Asks the consoles, and signals the process of one that does not listen.
    /// Never SIGKILL: an emulator killed so can lose the state of its disk.
    static func shutEmulators(
        ports: [UInt16], processes: [ProcessIdentity], kill: (UInt16) throws -> Void,
        running: (ProcessIdentity) -> Bool, terminate: (ProcessIdentity) -> Void, pause: (TimeInterval) -> Void
    ) throws {
        let told = !ports.isEmpty && ports.allSatisfy { port in (try? kill(port)) != nil }
        if !told { processes.filter(running).forEach(terminate) }
        let step = 0.5
        var waited = 0.0
        while processes.contains(where: running) {
            guard waited < patience else { throw Failure.stillRunning }
            pause(step)
            waited += step
        }
    }
}

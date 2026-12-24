@testable import SaqlumeCore

/// The leases alone, for the cases that are not about the queues.
extension DeviceLeaseStore {
    func all() async throws -> [DeviceLease] { try await records().compactMap(\.lease) }

    /// Writes a phone leased with nobody waiting for it.
    func save(_ lease: DeviceLease) async throws {
        try await write(DeviceLeaseRecord(device: lease.device, lease: lease))
    }

    func delete(device: String) async throws { try await write(DeviceLeaseRecord(device: device)) }
}

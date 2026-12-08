import Foundation

struct DiskCapacity: Equatable, Sendable {
    let freeBytes: Int64?
    let totalBytes: Int64?

    init(freeBytes: Int64?, totalBytes: Int64?) {
        self.freeBytes = freeBytes
        self.totalBytes = totalBytes
    }
}

struct DiskSpace: Equatable, Sendable {
    let freeBytes: UInt64
    let totalBytes: UInt64
}

struct DiskMonitor: Sendable {
    private let readCapacity: @Sendable () throws -> DiskCapacity

    init(volumeURL: URL = URL(fileURLWithPath: "/")) {
        readCapacity = {
            let values = try volumeURL.resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey,
                .volumeTotalCapacityKey,
            ])
            return DiskCapacity(
                freeBytes: values.volumeAvailableCapacityForImportantUsage,
                totalBytes: values.volumeTotalCapacity.map(Int64.init)
            )
        }
    }

    init(readCapacity: @escaping @Sendable () throws -> DiskCapacity) {
        self.readCapacity = readCapacity
    }

    func currentSpace() throws -> DiskSpace {
        let capacity = try readCapacity()
        return DiskSpace(
            freeBytes: UInt64(max(capacity.freeBytes ?? 0, 0)),
            totalBytes: UInt64(max(capacity.totalBytes ?? 0, 0))
        )
    }
}

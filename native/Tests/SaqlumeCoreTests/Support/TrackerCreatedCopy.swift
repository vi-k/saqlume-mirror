import Foundation

@testable import SaqlumeCore

/// A tracker as `apply(.create)` makes it, made once for each moment and
/// zone and copied into a case's project. Making one costs runs of git,
/// and the runs were most of the tracker cases' time (2026-12-04); a copy
/// costs none. The cases run one at a time, so the store needs no lock.
enum TrackerCreatedCopy {
    nonisolated(unsafe) private static var made: [String: String] = [:]

    /// A desk over a copy, made by `make` over `project`, which is empty:
    /// prepared, as the desk that created the tracker is, so a first change
    /// does not prepare it first and moves the revision once.
    static func desk(
        in project: String, now: Date, zone: TimeZone, make: () -> TrackerDesk
    ) async throws -> TrackerDesk {
        let source = try await folder(now: now, zone: zone)
        let fm = FileManager.default
        for name in try fm.contentsOfDirectory(atPath: source) {
            try fm.copyItem(atPath: source + "/" + name, toPath: project + "/" + name)
        }
        let desk = make()
        try await desk.prepare()
        return desk
    }

    /// Deletes what was made; for a class's `tearDown`.
    static func removeAll() {
        for folder in made.values { try? FileManager.default.removeItem(atPath: folder) }
        made = [:]
    }

    private static func folder(now: Date, zone: TimeZone) async throws -> String {
        let key = "\(now.timeIntervalSince1970) \(zone.identifier)"
        if let folder = made[key] { return folder }
        let folder = testTemporaryRoot + "/tc-" + String(UUID().uuidString.prefix(8).lowercased())
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        _ = try await TrackerDesk(project: folder, clock: { now }, zone: zone).apply(.create)
        made[key] = folder
        return folder
    }
}

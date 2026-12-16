import Foundation

@testable import SaqlumeCore

/// A project's `.tracker` folder as a case's preparation left it, kept under
/// a key that names the preparation and the moment it was made at, and
/// copied into a later case's project in place of making it again. Making it
/// costs runs of git, a copy none (2026-12-04). Everything the tracker is,
/// its history included, lies in that folder, and none of it names the
/// project's path. The cases run one at a time, so the store needs no lock.
enum TrackerPreparedCopy {
    nonisolated(unsafe) private static var kept: [String: String] = [:]

    /// Copies the folder kept under `key` into `project`; false when none is
    /// kept, or the project has a tracker already, and the case is to make
    /// it.
    static func copy(_ key: String, into project: String) async throws -> Bool {
        guard let source = kept[key] else { return false }
        let target = project + "/" + TrackerScan.folderName
        guard !FileManager.default.fileExists(atPath: target) else { return false }
        try FileManager.default.copyItem(atPath: source + "/" + TrackerScan.folderName, toPath: target)
        return true
    }

    /// Keeps the tracker of `project` under `key`, unless one is kept.
    static func keep(_ key: String, from project: String) throws {
        guard kept[key] == nil else { return }
        let folder = testTemporaryRoot + "/tp-" + String(UUID().uuidString.prefix(8).lowercased())
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            atPath: project + "/" + TrackerScan.folderName, toPath: folder + "/" + TrackerScan.folderName)
        kept[key] = folder
    }

    /// Deletes what was kept; for a class's `tearDown`.
    static func removeAll() {
        for folder in kept.values { try? FileManager.default.removeItem(atPath: folder) }
        kept = [:]
    }
}

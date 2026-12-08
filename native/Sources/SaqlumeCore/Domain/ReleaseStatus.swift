import Foundation

enum ReleaseState: String, Codable, Equatable, Sendable {
    case disabled
    case unavailable
    case current
    case newer
}

struct ReleaseStatus: Codable, Equatable, Sendable {
    let state: ReleaseState
    let currentVersion: String?
    let latestVersion: String?
    let releaseURL: URL?

    init(
        state: ReleaseState,
        currentVersion: String? = nil,
        latestVersion: String? = nil,
        releaseURL: URL? = nil
    ) {
        self.state = state
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.releaseURL = releaseURL
    }
}

import Foundation

struct AgentSample: Codable, Equatable, Sendable {
    let sessionID: String
    let capturedAt: Date
    let cpuPercent: MachineCPUShare
    let memoryBytes: UInt64

    init(sessionID: String, capturedAt: Date, cpuPercent: MachineCPUShare, memoryBytes: UInt64) {
        self.sessionID = sessionID
        self.capturedAt = capturedAt
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }

    private enum CodingKeys: String, CodingKey {
        case sessionID = "sessionId"
        case capturedAt
        case cpuPercent
        case memoryBytes
    }
}

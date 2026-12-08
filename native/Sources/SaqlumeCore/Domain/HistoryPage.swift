import Foundation

struct HistoryCursor: Codable, Equatable, Sendable {
    let timestamp: Date
    let recordKind: Int
    let rowID: Int64

    init(timestamp: Date, recordKind: Int, rowID: Int64) {
        self.timestamp = timestamp
        self.recordKind = recordKind
        self.rowID = rowID
    }
}

struct HistoryPage: Codable, Equatable, Sendable {
    let hostSamples: [HostSample]
    let agentSamples: [AgentSample]
    let incidents: [Incident]
    let nextCursor: HistoryCursor?

    init(
        hostSamples: [HostSample],
        agentSamples: [AgentSample],
        incidents: [Incident],
        nextCursor: HistoryCursor? = nil
    ) {
        self.hostSamples = hostSamples
        self.agentSamples = agentSamples
        self.incidents = incidents
        self.nextCursor = nextCursor
    }
}

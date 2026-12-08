import Foundation

struct ImportantEvent: Codable, Equatable, Sendable {
    let id: String
    let type: String
    let occurredAt: Date

    init(id: String, type: String, occurredAt: Date) {
        self.id = id
        self.type = type
        self.occurredAt = occurredAt
    }
}

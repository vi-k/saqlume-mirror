import Foundation

enum DiagnosticIntegrityStatus: String, Codable, Equatable, Sendable {
    case ok
    case boundedMemory = "bounded_memory"
    case failed
}

struct DiagnosticIntegrityResult: Codable, Equatable, Sendable {
    let status: DiagnosticIntegrityStatus

    init(status: DiagnosticIntegrityStatus) {
        self.status = status
    }
}

struct DiagnosticManifestFile: Codable, Equatable, Sendable {
    let path: String
    let fields: [String]

    init(path: String, fields: [String]) {
        self.path = path
        self.fields = fields
    }
}

struct DiagnosticManifest: Codable, Equatable, Sendable {
    static let version = 1

    let version: Int
    let createdAt: Date
    let files: [DiagnosticManifestFile]
    let approvalHash: String

    init(
        createdAt: Date,
        files: [DiagnosticManifestFile],
        approvalHash: String
    ) {
        version = Self.version
        self.createdAt = createdAt
        self.files = files
        self.approvalHash = approvalHash
    }
}

import Foundation
#if canImport(Security)
import Security
#endif

struct TelegramBinding: Codable, Equatable, Sendable {
    let chatID: Int64
    let senderUserID: Int64

    init(chatID: Int64, senderUserID: Int64) {
        self.chatID = chatID
        self.senderUserID = senderUserID
    }
}

protocol TelegramBindingStoring: Sendable {
    func setBinding(_ binding: TelegramBinding) async throws
    func binding() async throws -> TelegramBinding?
    func removeBinding() async throws
}

extension KeychainStore: TelegramBindingStoring {
    func setBinding(_ binding: TelegramBinding) async throws {
        try setBindingValue(binding)
    }

    func binding() async throws -> TelegramBinding? {
        try bindingValue()
    }

    func removeBinding() async throws {
        try removeBindingValue()
    }
}

struct TelegramBindingChallenge: Equatable, Sendable {
    let displayCode: String
    let expiresAt: Date

    init(displayCode: String, expiresAt: Date) {
        self.displayCode = displayCode
        self.expiresAt = expiresAt
    }
}

enum TelegramBindingError: Error, Equatable, LocalizedError, Sendable {
    case randomSourceFailed

    var errorDescription: String? {
        "A secure binding code could not be generated."
    }
}

actor TelegramBindingCoordinator {
    typealias RandomBytes = @Sendable (_ count: Int) throws -> [UInt8]

    private struct Pending: Sendable {
        let bytes: [UInt8]
        let expiresAt: Date
    }

    private let store: any TelegramBindingStoring
    private let randomBytes: RandomBytes
    private let clock: @Sendable () -> Date
    /// Told whenever an outstanding code appears or goes. This actor is the only
    /// owner of `pending`, so saying it here is what keeps every call site — the
    /// command router included — unaware that a panel is watching.
    private let onPendingChanged: @Sendable (Bool) -> Void
    private var pending: Pending? {
        didSet {
            guard (oldValue == nil) != (pending == nil) else { return }
            onPendingChanged(pending != nil)
        }
    }

    init(
        store: any TelegramBindingStoring,
        randomBytes: @escaping RandomBytes = TelegramBindingCoordinator.secureRandomBytes,
        clock: @escaping @Sendable () -> Date = Date.init,
        onPendingChanged: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        self.store = store
        self.randomBytes = randomBytes
        self.clock = clock
        self.onPendingChanged = onPendingChanged
    }

    func beginBinding() throws -> TelegramBindingChallenge {
        let bytes = try randomBytes(16)
        guard bytes.count == 16 else { throw TelegramBindingError.randomSourceFailed }
        let expiresAt = clock().addingTimeInterval(600)
        pending = Pending(bytes: bytes, expiresAt: expiresAt)
        let canonical = bytes.map { String(format: "%02X", $0) }.joined()
        let groups = stride(from: 0, to: canonical.count, by: 8).map { offset -> String in
            let start = canonical.index(canonical.startIndex, offsetBy: offset)
            let end = canonical.index(start, offsetBy: 8)
            return String(canonical[start..<end])
        }
        return TelegramBindingChallenge(displayCode: groups.joined(separator: "-"), expiresAt: expiresAt)
    }

    func consume(
        displayCode: String,
        chatID: Int64,
        senderUserID: Int64,
        chatType: TelegramChatType
    ) async throws -> Bool {
        guard chatType == .private, let pending, clock() < pending.expiresAt else {
            if let pending, clock() >= pending.expiresAt { self.pending = nil }
            return false
        }
        guard let supplied = Self.canonicalBytes(displayCode),
              Self.constantTimeEqual(supplied, pending.bytes) else {
            return false
        }
        self.pending = nil
        do {
            try await store.setBinding(TelegramBinding(chatID: chatID, senderUserID: senderUserID))
        } catch {
            if self.pending == nil { self.pending = pending }
            throw error
        }
        return true
    }

    func cancelPending() {
        pending = nil
    }

    nonisolated static func secureRandomBytes(count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw TelegramBindingError.randomSourceFailed
        }
        return bytes
    }

    private static func canonicalBytes(_ displayCode: String) -> [UInt8]? {
        guard displayCode.unicodeScalars.allSatisfy(\.isASCII) else { return nil }
        let groups = displayCode.split(separator: "-", omittingEmptySubsequences: false)
        guard groups.count == 4, groups.allSatisfy({ $0.count == 8 }) else { return nil }
        let canonical = groups.joined()
        guard canonical.count == 32 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var index = canonical.startIndex
        for _ in 0..<16 {
            let next = canonical.index(index, offsetBy: 2)
            guard let byte = UInt8(canonical[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    private static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        var difference = UInt8(truncatingIfNeeded: lhs.count ^ rhs.count)
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            difference |= left ^ right
        }
        return difference == 0
    }
}

struct TelegramBindingAuthorizer: Sendable {
    private let store: any TelegramBindingStoring

    init(store: any TelegramBindingStoring) {
        self.store = store
    }

    func isAuthorized(
        chatID: Int64,
        senderUserID: Int64,
        chatType: TelegramChatType
    ) async throws -> Bool {
        guard chatType == .private, let binding = try await store.binding() else { return false }
        return binding.chatID == chatID && binding.senderUserID == senderUserID
    }
}

enum TelegramCallbackRegistryError: Error, Equatable, LocalizedError, Sendable {
    case invalidExpiry
    case randomSourceFailed

    var errorDescription: String? {
        switch self {
        case .invalidExpiry:
            "The callback expiry is invalid."
        case .randomSourceFailed:
            "A secure callback identifier could not be generated."
        }
    }
}

actor TelegramCallbackRegistry {
    typealias RandomBytes = @Sendable (_ count: Int) throws -> [UInt8]

    private struct Entry: Sendable {
        let sessionID: String
        let identity: TelegramIdentity
        let expiresAt: Date
    }

    private let randomBytes: RandomBytes
    private let clock: @Sendable () -> Date
    private var entries: [String: Entry] = [:]

    init(
        randomBytes: @escaping RandomBytes = TelegramBindingCoordinator.secureRandomBytes,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.randomBytes = randomBytes
        self.clock = clock
    }

    func issue(
        sessionID: String,
        identity: TelegramIdentity,
        expiresAt: Date
    ) throws -> String {
        try issue(
            version: "1",
            sessionID: sessionID,
            identity: identity,
            expiresAt: expiresAt
        )
    }

    func issueCancellation(
        sessionID: String,
        identity: TelegramIdentity,
        expiresAt: Date
    ) throws -> String {
        try issue(
            version: "0",
            sessionID: sessionID,
            identity: identity,
            expiresAt: expiresAt
        )
    }

    private func issue(
        version: String,
        sessionID: String,
        identity: TelegramIdentity,
        expiresAt: Date
    ) throws -> String {
        guard expiresAt > clock() else { throw TelegramCallbackRegistryError.invalidExpiry }
        let bytes = try randomBytes(16)
        guard bytes.count == 16 else { throw TelegramCallbackRegistryError.randomSourceFailed }
        let opaqueID = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let expiryMilliseconds = Int64(expiresAt.timeIntervalSince1970 * 1_000)
        let data = "\(version).\(opaqueID).\(expiryMilliseconds)"
        guard (1...64).contains(data.utf8.count) else {
            throw TelegramCallbackRegistryError.invalidExpiry
        }
        entries[opaqueID] = Entry(sessionID: sessionID, identity: identity, expiresAt: expiresAt)
        return data
    }

    func consume(data: String, identity: TelegramIdentity) -> String? {
        consume(data: data, identity: identity, expectedVersion: "1")
    }

    func consumeCancellation(
        data: String,
        identity: TelegramIdentity
    ) -> String? {
        consume(data: data, identity: identity, expectedVersion: "0")
    }

    func invalidateAll() -> [String] {
        let sessionIDs = Array(Set(entries.values.map(\.sessionID))).sorted()
        entries.removeAll(keepingCapacity: false)
        return sessionIDs
    }

    private func consume(
        data: String,
        identity: TelegramIdentity,
        expectedVersion: Substring
    ) -> String? {
        let parts = data.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == expectedVersion,
              parts[1].count == 22,
              let milliseconds = Int64(parts[2]),
              data.utf8.count <= 64 else { return nil }
        let opaqueID = String(parts[1])
        guard let entry = entries[opaqueID],
              entry.identity == identity,
              Int64(entry.expiresAt.timeIntervalSince1970 * 1_000) == milliseconds,
              clock() < entry.expiresAt else {
            if let entry = entries[opaqueID], clock() >= entry.expiresAt {
                entries.removeValue(forKey: opaqueID)
            }
            return nil
        }
        entries.removeValue(forKey: opaqueID)
        return entry.sessionID
    }
}

import Foundation
#if canImport(Security)
import Security
#endif

protocol SecretStore: Sendable {
    func setToken(_ token: String) throws
    func token() throws -> String?
    func removeToken() throws
    /// Throws what a write would meet now: a locked store or none to write
    /// to. Asked before a step that ends in a write, such as a binding.
    func checkWritable() throws
}

extension SecretStore {
    func checkWritable() throws {}
}

protocol TelegramCredentialStore: SecretStore, TelegramBindingStoring {}

enum KeychainAccessibility: Equatable, Sendable {
    case afterFirstUnlockThisDeviceOnly
}

struct KeychainItem: Equatable, Sendable {
    let service: String
    let account: String
    let value: Data
    let accessibility: KeychainAccessibility
    let synchronizable: Bool

    init(
        service: String,
        account: String,
        value: Data,
        accessibility: KeychainAccessibility,
        synchronizable: Bool
    ) {
        self.service = service
        self.account = account
        self.value = value
        self.accessibility = accessibility
        self.synchronizable = synchronizable
    }
}

protocol KeychainAccessing: Sendable {
    func set(_ item: KeychainItem) throws
    func data(service: String, account: String) throws -> Data?
    func remove(service: String, account: String) throws
    /// Whether a write could go through now, without writing; macOS's
    /// Keychain says it only by writing, and its answer is nothing.
    func checkWritable() throws
}

extension KeychainAccessing {
    func checkWritable() throws {}
}

enum KeychainStoreError: Error, Equatable, LocalizedError, Sendable {
    case operationFailed
    case invalidStoredValue
    /// The system has no store Saqlume can keep a secret in: Linux without a
    /// Secret Service on the session bus, or with one that has no `default`
    /// collection (KWallet before its first wallet is made, which takes a
    /// dialog Saqlume does not open).
    case unavailable
    /// The store is there and locked (KWallet before it is opened), and
    /// Saqlume opens no prompt to unlock it (task 109).
    case locked

    var errorDescription: String? {
        switch self {
        case .operationFailed:
            "The secure credential store operation failed."
        case .invalidStoredValue:
            "The secure credential store contains an invalid value."
        case .unavailable:
            "This system has no secure credential store."
        case .locked:
            "The secure credential store is locked."
        }
    }
}

/// A locked store and a missing one are said to the window by their own
/// codes, with sentences the owner can act on (task 109); the other two stay
/// the generic `request_failed`, word for word what the router says of any
/// error. Fixed literals: no token reaches them.
extension KeychainStoreError: HelperRouteFailure {
    var routeFailureCode: String {
        switch self {
        case .locked: "secret_store_locked"
        case .unavailable: "secret_store_unavailable"
        case .operationFailed, .invalidStoredValue: "request_failed"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .locked:
            "The secret store is locked: open KWallet, and saqlume will use it."
        case .unavailable:
            "This system has no secret store saqlume can keep the Telegram token in: "
                + "no Secret Service, or KWallet has no wallet yet."
        case .operationFailed, .invalidStoredValue:
            "The helper request could not be completed"
        }
    }
}

#if os(macOS)
final class SystemKeychainClient: KeychainAccessing, @unchecked Sendable {
    init() {}

    func set(_ item: KeychainItem) throws {
        let query = baseQuery(service: item.service, account: item.account)
        var add = query
        add[kSecValueData as String] = item.value
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = item.synchronizable ? kCFBooleanTrue : kCFBooleanFalse
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let attributes = [
                kSecValueData as String: item.value,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as CFDictionary
            guard SecItemUpdate(query as CFDictionary, attributes) == errSecSuccess else {
                throw KeychainStoreError.operationFailed
            }
            return
        }
        guard status == errSecSuccess else { throw KeychainStoreError.operationFailed }
    }

    func data(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeychainStoreError.operationFailed
        }
        return data
    }

    func remove(service: String, account: String) throws {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.operationFailed
        }
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }
}
#endif

final class KeychainStore: SecretStore, @unchecked Sendable {
    private static let tokenAccount = "telegram.bot-token.v1"
    private static let bindingAccount = "telegram.owner-binding.v1"

    private let client: any KeychainAccessing

    /// Readable so a case can hold the wiring to what it is supposed to be. There
    /// is no default: a store built without naming its service used to mean the
    /// owner's own, which is how a test came to ask macOS for his Telegram token.
    let service: String

    init(
        client: any KeychainAccessing = SystemServices.keychainClient(),
        service: String
    ) {
        self.client = client
        self.service = service
    }

    func setToken(_ token: String) throws {
        try set(Data(token.utf8), account: Self.tokenAccount)
    }

    func token() throws -> String? {
        guard let data = try client.data(service: service, account: Self.tokenAccount) else {
            return nil
        }
        guard let token = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.invalidStoredValue
        }
        return token
    }

    func removeToken() throws {
        try client.remove(service: service, account: Self.tokenAccount)
    }

    func checkWritable() throws {
        try client.checkWritable()
    }

    func setBindingValue(_ binding: TelegramBinding) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(binding)
        } catch {
            throw KeychainStoreError.operationFailed
        }
        try set(data, account: Self.bindingAccount)
    }

    func bindingValue() throws -> TelegramBinding? {
        guard let data = try client.data(service: service, account: Self.bindingAccount) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(TelegramBinding.self, from: data)
        } catch {
            throw KeychainStoreError.invalidStoredValue
        }
    }

    func removeBindingValue() throws {
        try client.remove(service: service, account: Self.bindingAccount)
    }

    private func set(_ value: Data, account: String) throws {
        try client.set(KeychainItem(
            service: service,
            account: account,
            value: value,
            accessibility: .afterFirstUnlockThisDeviceOnly,
            synchronizable: false
        ))
    }
}

extension KeychainStore: TelegramCredentialStore {}

#if os(Linux)
import Foundation

/// No secret store yet: task 109 brings the Secret Service. The Telegram
/// token is not kept, and saying so is an error rather than a silent drop.
struct LinuxKeychainClient: KeychainAccessing {
    func set(_ item: KeychainItem) throws { throw KeychainStoreError.unavailable }
    func data(service: String, account: String) throws -> Data? { throw KeychainStoreError.unavailable }
    func remove(service: String, account: String) throws { throw KeychainStoreError.unavailable }
}
#endif

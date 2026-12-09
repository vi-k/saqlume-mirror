import Foundation

/// Which of Claude Code's credential stores a run signs in with, as the two
/// variables that pick it say, and the word the row says for that store.
///
/// `CLAUDE_SECURESTORAGE_CONFIG_DIR` picks the entry when it is set;
/// set empty, it pins the shared entry. When it is not set at all,
/// `CLAUDE_CONFIG_DIR` picks it. Neither leaves the shared entry, which has no
/// word: that is where a plain `claude` signs in. Measured against
/// claude 2.1.283, which keys the entry on the SHA-256 of that directory.
///
/// Two folders and nothing else: the rest of an environment, and the rest of
/// what a background job saves, goes no further than the read.
struct ClaudeLogin: Codable, Equatable, Sendable {
    /// `CLAUDE_SECURESTORAGE_CONFIG_DIR`, and empty when it was set empty:
    /// that is the shared entry, which a variable not set at all is not.
    let storage: String?

    /// `CLAUDE_CONFIG_DIR`.
    let configDirectory: String?

    /// Neither variable: the shared entry, or whatever the environment it is
    /// laid over names.
    static let unnamed = ClaudeLogin()

    init(storage: String? = nil, configDirectory: String? = nil) {
        self.storage = storage
        self.configDirectory = configDirectory
    }

    /// The first spelling of a variable wins, the way `getenv` takes it.
    init(environment: [String]) {
        func value(of name: String) -> String? {
            let prefix = name + "="
            return environment.first(where: { $0.hasPrefix(prefix) })
                .map { String($0.dropFirst(prefix.count)) }
        }
        self.init(
            storage: value(of: "CLAUDE_SECURESTORAGE_CONFIG_DIR"),
            configDirectory: value(of: "CLAUDE_CONFIG_DIR")
        )
    }

    /// The login of a process that runs a background job: the job's saved
    /// variables laid over the process's own, each on its own.
    ///
    /// Claude Code 2.1.302 hands a job to a spare it started beforehand, under
    /// a supervisor that may have been started from any window, and the
    /// spare's environment is that supervisor's. When it hands the job over it
    /// writes the variables the job saved into the spare's environment, and
    /// those are what the job signs in with. A variable the job did not save
    /// stays the spare's: nothing is taken out first.
    func overridden(by saved: ClaudeLogin) -> ClaudeLogin {
        ClaudeLogin(
            storage: saved.storage ?? storage,
            configDirectory: saved.configDirectory ?? configDirectory
        )
    }

    /// The longest folder the `rate_limits` route takes, in bytes: a path's
    /// limit on macOS.
    static let maximumFolderByteCount = 4_096

    /// Whether `folder` is one the `rate_limits` route takes as a login's:
    /// within `maximumFolderByteCount` and without a control character,
    /// which no folder of a store has and a frame of the route must not
    /// carry. The bridge names no login rather than one the helper refuses
    /// with the whole report.
    static func isSendable(_ folder: String) -> Bool {
        folder.utf8.count <= maximumFolderByteCount
            && !folder.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    /// The word for the store, and nothing for the shared one. See
    /// `DarwinEphemeralArgumentReader.accountSlot(ofDirectory:)`.
    var accountSlot: String? {
        guard let directory = storage ?? configDirectory, !directory.isEmpty else { return nil }
        return DarwinEphemeralArgumentReader.accountSlot(ofDirectory: directory)
    }
}

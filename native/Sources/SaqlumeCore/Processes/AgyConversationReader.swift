#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Which conversation an agy session is having, taken from the lock it holds.
///
/// agy publishes no session file the way Claude Code does, and its hook payload
/// carries no directory — so neither of the two things that tie an event to a
/// process elsewhere is on offer. What it does leave is a lock it holds open for
/// as long as the session lives, named by the identifier its hooks send:
/// `~/.gemini/antigravity-cli/presence/<conversationId>.lock`. Measured
/// 2026-09-13 — `docs/records/2026-09-13-agy-hooks-measured-report.md`.
///
/// The identifier, and through it the name: agy keeps what `/rename` was told
/// in a summaries database of its own, keyed by this very identifier, and
/// [AgyConversationTitleReader] reads it there. The state goes on being
/// inferred from processor use until the hooks say otherwise.
final class AgyConversationReader: AgentSessionMetadataReading, @unchecked Sendable {
    typealias Titling = @Sendable (String) -> String?

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        openFiles: @escaping CodexSessionNameReader.OpenFiles = CodexSessionNameReader.livePaths,
        stamp: @escaping CodexSessionNameReader.Stamping = AgyConversationReader.currentStamp,
        titles: Titling? = nil
    ) {
        presenceDirectory = home.appendingPathComponent(
            ".gemini/antigravity-cli/presence", isDirectory: true)
        self.openFiles = openFiles
        self.stamp = stamp
        // Asked for by conversation rather than by process, and kept on its own
        // clock: the lock a process holds does not move when the name it was
        // given does.
        self.titles = titles ?? AgyConversationTitleReader(home: home).title
    }

    private let presenceDirectory: URL
    private let openFiles: CodexSessionNameReader.OpenFiles
    private let stamp: CodexSessionNameReader.Stamping
    private let titles: Titling
    private let lock = NSLock()
    private var directoryStamp: DarwinAgentSessionMetadataReader.Stamp?
    private var answers: [Int32: String?] = [:]

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        // Asked before anything is read: a session of another vendor must not
        // cost a scan of its file descriptors to be told this has nothing.
        guard vendor == .agy else { return nil }
        guard let current = stamp(presenceDirectory) else {
            lock.withLock {
                directoryStamp = nil
                answers = [:]
            }
            return nil
        }
        // Listing a process's descriptors is the whole cost here — a hundred and
        // twenty of them on the owner's machine — and it runs on the sampling
        // cycle for every agy session there is. An answer can only change when a
        // lock appears or goes, which is a change to the directory itself.
        if let remembered = lock.withLock({
            directoryStamp == current ? answers[identity.pid] : nil
        }) {
            return remembered.map { found in
                AgentSessionMetadata(
                    name: titles(found), reportedState: nil, sessionID: found)
            }
        }
        let conversation = Self.conversation(
            among: CodexSessionNameReader.threadIdentifiers(
                openFiles: openFiles(identity.pid), in: presenceDirectory
            )
        )
        lock.withLock {
            if directoryStamp != current {
                directoryStamp = current
                answers = [:]
            }
            if answers.count >= DarwinAgentSessionMetadataReader.cacheCapacity, answers[identity.pid] == nil {
                answers.removeValue(forKey: answers.keys.first ?? identity.pid)
            }
            answers[identity.pid] = conversation
        }
        return conversation.map { found in
            AgentSessionMetadata(name: titles(found), reportedState: nil, sessionID: found)
        }
    }

    /// The stamp of the directory the locks stand in, rather than of a file.
    ///
    /// The reader beside this one watches a file and takes a stamp only from a
    /// regular one, which on a directory is no stamp at all — and a reader whose
    /// stamp is never taken answers nothing however well it reads. Measured on
    /// the owner's machine 2026-09-13, after the live check found every agy
    /// session still reading its state from processor use.
    ///
    /// What changes here is the directory itself: a lock appearing in it is a
    /// conversation beginning somewhere, and a lock leaving it is one ending.
    static let currentStamp: @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp? = { url in
        var status = stat()
        guard stat(url.path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else {
            return nil
        }
        return DarwinAgentSessionMetadataReader.Stamp(
            modified: status.st_mtimespec.tv_sec,
            nanoseconds: status.st_mtimespec.tv_nsec,
            size: status.st_size
        )
    }

    /// One lock is one conversation. A process holding several has never been
    /// seen — every agy session measured held exactly one — and picking among
    /// them would put one conversation's word on another's row, so several is
    /// the same answer as none.
    static func conversation(among identifiers: [String]) -> String? {
        guard identifiers.count == 1, let identifier = identifiers.first,
              !identifier.isEmpty, identifier.utf8.count <= 256,
              identifier.allSatisfy({ $0.isHexDigit || $0 == "-" }) else {
            return nil
        }
        return identifier
    }
}

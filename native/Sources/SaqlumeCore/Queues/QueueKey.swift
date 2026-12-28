#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Which queue: one of a project's own, or one of this machine's, shared by
/// every project (task 543). The kinds never meet: a project may name a queue
/// `runs`, and the machine's queue of runs is none the wiser.
enum QueueKey: Hashable, Sendable {
    /// The branch whose queue it is (task 545), of `project` alone.
    func branch(in project: String) -> String? {
        guard case let .project(root, name) = self, root == project else { return nil }
        return LandingBranch.branch(of: name)
    }

    /// `root` is `QueueProject.root(of:)` of a folder of the project.
    case project(root: String, name: String)
    /// A queue saqlume keeps itself; no project makes, changes or removes it.
    case machine(name: String)

    /// The heavy runs of this machine (task 148).
    static let runs = QueueKey.machine(name: "runs")

    var name: String {
        switch self {
        case let .project(_, name), let .machine(name): name
        }
    }
}

/// The project a queue is of, as the wrapper and the helper both find it.
enum QueueProject {
    /// The main checkout of `folder`'s repository, whichever worktree the
    /// folder is in, or the folder itself outside git, with links resolved: a
    /// path spelled through a link names the same queue.
    static func root(of folder: String) -> String {
        real(GitProject.of(real(folder)))
    }

    private static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// What a project says of its queue. The file of it is `QueueStore`'s.
struct QueueDescription: Codable, Equatable, Sendable {
    /// The owner's words the queue stands on.
    struct Allowed: Codable, Equatable, Sendable {
        /// The owner's whole message, not the piece the session quoted.
        let words: String
        let at: Date
        /// The session that passed them on, as the window names it.
        let session: String?
        /// They pressed the button in the window: there are no words (task
        /// 544). Nil in the files of words.
        var pressed: Bool? = nil
        /// The session was the owner's. Nil when it was not, or in a file from
        /// before it was written.
        var own: Bool? = nil
    }

    static let maximumPlaces = 16
    static let maximumPurpose = 200

    let project: String
    let name: String
    let places: Int
    let purpose: String
    let allowed: Allowed

    /// Nil for a name, a number of places or a purpose a queue cannot have.
    init?(project: String, name: String, places: Int, purpose: String, allowed: Allowed) {
        let purpose = purpose.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard Self.isName(name), (1...Self.maximumPlaces).contains(places),
              !purpose.isEmpty, purpose.count <= Self.maximumPurpose
        else { return nil }
        self.project = project
        self.name = name
        self.places = places
        self.purpose = purpose
        self.allowed = allowed
    }

    /// A branch's, which has one place and no file of its own
    /// (`LandingBranch`).
    init(branchQueue name: String, project: String, purpose: String, allowed: Allowed) {
        self.project = project
        self.name = name
        places = 1
        self.purpose = purpose
        self.allowed = allowed
    }

    var key: QueueKey { .project(root: project, name: name) }

    /// A lowercase letter, then up to 39 of lowercase letters, digits and
    /// hyphens: the name is a folder's and a word of a command line.
    static func isName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...40).contains(bytes.count), (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(bytes[0]) else {
            return false
        }
        return bytes.allSatisfy {
            (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || $0 == UInt8(ascii: "-")
        }
    }
}

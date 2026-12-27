import Foundation

/// How a project's branches are landed (task 545): into which branch when none
/// is named, how the branch takes in what is new, and what is run before the
/// merge. One to a project, on the owner's word; the queues of its branches
/// (`LandingBranch`) come and go by themselves.
struct LandingRule: Codable, Equatable, Sendable {
    /// How a branch takes in what its target got since.
    enum Way: String, Codable, Equatable, Sendable, CaseIterable {
        case rebase, merge
    }

    static let maximumCheck = 500
    /// What it goes by where a queue would by its name: no queue is called so.
    static let askName = "@"

    let project: String
    let into: String
    let by: Way
    /// A line for `/bin/sh -c`, run in the branch's working copy; nil when the
    /// project named none.
    let check: String?
    let allowed: QueueDescription.Allowed

    /// Nil for a branch git would not have, or a check too long.
    init?(project: String, into: String, by: Way, check: String?, allowed: QueueDescription.Allowed) {
        let check = check?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LandingBranch.isBranch(into), (check?.count ?? 0) <= Self.maximumCheck else { return nil }
        self.project = project
        self.into = into
        self.by = by
        self.check = check?.isEmpty == false ? check : nil
        self.allowed = allowed
    }

    var shape: LandingShape { LandingShape(into: into, by: by, check: check) }
}

/// What the owner is asked to allow of it, and what the window shows.
struct LandingShape: Codable, Equatable, Sendable {
    let into: String
    let by: LandingRule.Way
    /// Nil for none.
    var check: String?
}

/// A branch as a queue: the landings into it go one by one through `@<branch>`,
/// and a project's own queue never begins with `@` (`QueueDescription.isName`).
enum LandingBranch {
    /// The longest name taken: a file system's for one part of a path.
    static let maximumBytes = 255

    static func queue(_ branch: String) -> String { "@" + branch }

    /// The branch of a queue's name; nil for a project's own queue.
    static func branch(of queue: String) -> String? {
        guard queue.first == "@" else { return nil }
        let branch = String(queue.dropFirst())
        return isBranch(branch) ? branch : nil
    }

    /// Whether `queue` may be a queue's name: a project's own or a branch's.
    static func isQueue(_ queue: String) -> Bool {
        QueueDescription.isName(queue) || branch(of: queue) != nil
    }

    /// The name of the queue's folders, and of the queue in
    /// `SAQLUME_QUEUE_PLACES`: a branch has `/` and `=` in its name, and is long.
    static func folder(_ queue: String) -> String {
        guard let branch = branch(of: queue) else { return queue }
        return "@" + RoutineCommandRunner.projectDigest(branch)
    }

    /// What `git check-ref-format --branch` takes.
    static func isBranch(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard (1...maximumBytes).contains(bytes.count), name != "HEAD", name != "@", name.first != "-",
              !name.hasSuffix("."), !name.contains(".."), !name.contains("@{")
        else { return false }
        guard bytes.allSatisfy({ $0 > 32 && $0 != 127 && !Array("~^:?*[\\".utf8).contains($0) }) else { return false }
        return name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".lock")
        }
    }
}

extension QueueDescription {
    /// The queue of `branch` while its project's landings are allowed.
    init(landing rule: LandingRule, branch: String) {
        self.init(
            branchQueue: LandingBranch.queue(branch), project: rule.project,
            purpose: "landings into \(branch)", allowed: rule.allowed)
    }
}

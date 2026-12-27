#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The places a command runs inside, as the wrappers around it wrote them in
/// `SAQLUME_QUEUE_PLACES`: `<project>/<name>=<token>` for each, by spaces.
///
/// The variable alone proves nothing: a process the command left to live on
/// its own inherits it too. The proof is the command of the place among the
/// caller's ancestors (`QueueAncestry`).
struct QueueInside: Equatable, Sendable {
    static let variable = "SAQLUME_QUEUE_PLACES"
    /// More than a chain of wrappers has; a longer variable is cut.
    static let most = 32

    struct Place: Equatable, Sendable {
        /// `<the project's digest>/<the queue's folder>`.
        let queue: String
        let token: String
    }

    private(set) var places: [Place] = []

    init(environment: [String: String]) {
        for word in (environment[Self.variable] ?? "").split(separator: " ").suffix(Self.most) {
            let parts = word.split(separator: "=", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, LoadToken.isWellFormed(String(parts[1])) else { continue }
            places.append(Place(queue: String(parts[0]), token: String(parts[1])))
        }
    }

    static func queue(project: String, name: String) -> String {
        "\(RoutineCommandRunner.projectDigest(project))/\(LandingBranch.folder(name))"
    }

    /// The folders of the queues it is inside; nil when one is another
    /// project's.
    func folders(in project: String) -> Set<String>? {
        let own = RoutineCommandRunner.projectDigest(project) + "/"
        guard places.allSatisfy({ $0.queue.hasPrefix(own) }) else { return nil }
        return Set(places.map { String($0.queue.dropFirst(own.count)) })
    }

    /// The token of the innermost place of `queue`.
    func token(of queue: String) -> String? { places.last { $0.queue == queue }?.token }

    func entering(_ queue: String, token: String) -> String {
        (places.filter { $0.queue != queue } + [Place(queue: queue, token: token)])
            .map { "\($0.queue)=\($0.token)" }.joined(separator: " ")
    }
}

/// Whether a process is among another's ancestors, read process by process
/// going up: a sandbox lets a command read the processes of its own.
enum QueueAncestry {
    enum Answer: Equatable, Sendable {
        case inside
        case outside
        /// The way up could not be read to its end.
        case unknown
    }

    /// Whether `ancestor` is `pid` itself or above it. Itself too: a script
    /// that ends in `exec saqlume-run …` is the command of its place.
    static func answer(
        of pid: pid_t, under ancestor: ProcessIdentity,
        reading: (pid_t) -> LibprocProcessMetadata? = { try? SystemServices.libprocSystem().processMetadata(pid: $0) }
    ) -> Answer {
        var current = pid
        for _ in 0..<128 {
            guard let found = reading(current) else { return .unknown }
            if found.identity == ancestor { return .inside }
            // Nothing above started later than it did.
            if found.identity.startTime < ancestor.startTime || found.parentPID <= 1 { return .outside }
            current = found.parentPID
        }
        return .unknown
    }
}

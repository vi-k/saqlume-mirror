#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Lands a branch, with the places of its queue and its target's in hand
/// (task 545): takes in what is new in the target, runs the project's check on
/// the result and moves the target to it. The target moves by a fast-forward
/// alone, to the very commit that was checked.
///
/// Whatever stops it before that leaves the branch and its copy as they were;
/// only a red check leaves the branch with the target taken in, to be mended.
struct LandingWork {
    /// How many times it begins again when the target moves past the queue.
    static let rounds = 3

    let order: LandingOrder
    let rule: LandingRule
    let shell: LandingShell
    let repository: LandingRepository
    let say: (String) -> Void

    init(order: LandingOrder, rule: LandingRule, folder: String, shell: LandingShell, say: @escaping (String) -> Void) {
        self.order = order
        self.rule = rule
        self.shell = shell
        repository = LandingRepository(shell: shell, folder: folder)
        self.say = say
    }

    /// The exit code: 0 landed, the codes of `LandingEnd`, `128 + n` stopped.
    func run() -> Int32 {
        do {
            try land()
            return 0
        } catch let end as LandingEnd {
            say(end.words)
            return end.code
        } catch let stopped as LandingShell.Stopped {
            say("stopped: \(order.into) is as it was")
            return 128 + stopped.signal
        } catch {
            say("\(error)")
            return LandingEnd.refused
        }
    }

    private func land() throws {
        let notes = Notes(folder: try repository.commonFolder(), order: order)
        for _ in 0..<Self.rounds {
            let ready = try repository.ready(order, defaultBranch: rule.into, inPlace: true)
            guard !ready.landed else {
                notes.forget()
                say("\(order.into) has \(order.branch) already")
                return
            }
            let base = try notes.base(ready, in: repository)
            let to = try takeIn(ready)
            try check(ready, base: base, to: to, notes: notes)
            if try forward(ready, to: to) {
                notes.forget()
                // It is in, and an owner's stop that came late undoes nothing.
                say((try? LandingReport.landed(
                    order, commit: repository.subject(to), ours: repository.changed(from: ready.target, to: to),
                    theirs: repository.changed(from: base, to: ready.target)))
                    ?? "\(order.branch) is landed: \(order.into) is at \(to)")
                return
            }
            say("\(order.into) moved past the queue; once more")
        }
        throw LandingEnd.refused("\(order.into) kept moving past the queue: come again")
    }

    // MARK: - Taking in the target

    /// The branch with the target's commit under it; its tip.
    private func takeIn(_ ready: LandingRepository.Ready) throws -> String {
        guard try !repository.isAncestor(ready.target, of: ready.tip) else { return ready.tip }
        let base = try repository.mergeBase(ready.target, ready.tip)
        guard let base else {
            throw LandingEnd.refused("\(order.branch) and \(order.into) have no commit in common")
        }
        let step: [String]
        switch order.by {
        case .rebase:
            say("rebasing \(order.branch) on \(order.into) at \(try repository.subject(ready.target))")
            // The target's files first, then the branch's commits one by one.
            try repository.spareUntracked(
                repository.changed(from: ready.tip, to: ready.target, filter: "A")
                    + repository.added(from: ready.target, to: ready.tip),
                in: ready.copy, from: ready.target)
            step = ["-c", "rebase.autoStash=false", "-c", "rebase.updateRefs=false", "rebase", ready.target]
        case .merge:
            say("merging \(order.into) at \(try repository.subject(ready.target)) into \(order.branch)")
            try repository.spareUntracked(
                repository.changed(from: base, to: ready.target, filter: "A"), in: ready.copy, from: ready.target)
            step = [
                "-c", "merge.autoStash=false", "merge", "--no-ff", "--commit", "--no-squash", "--no-edit", "-m",
                "Merge branch '\(order.into)' into \(order.branch)", ready.target,
            ]
        }
        let run: LandingShell.Outcome
        do {
            run = try shell.git(step, in: ready.copy)
        } catch let stopped as LandingShell.Stopped {
            try putBack(ready)
            throw stopped
        }
        if run.code == 0 {
            let to = try repository.tip(of: order.branch)
            if try repository.isAncestor(ready.target, of: to) { return to }
            // Moved to it, the target would lose its own commits.
            try putBack(ready)
            throw LandingEnd.refused("git did not \(order.by.rawValue) \(order.branch), though it says so:\n\(run.said)")
        }

        let files = try shell.git(["diff", "--name-only", "-z", "--diff-filter=U"], in: ready.copy, cleans: true).paths
        let at = try shell.git(["log", "-1", "--format=%h %s", "REBASE_HEAD", "--"], in: ready.copy, cleans: true)
        try putBack(ready)
        guard !files.isEmpty else {
            throw LandingEnd.refused("git would not \(order.by.rawValue) \(order.branch), which is as it was:\n\(run.said)")
        }
        let commit = order.by == .rebase && at.code == 0 ? " at \(at.text)" : ""
        let mend = order.by == .rebase ? "rebase it on \(order.into)" : "merge \(order.into) into it"
        throw LandingEnd(
            code: LandingEnd.conflict,
            words: "a conflict with \(order.into)\(commit); \(order.branch) is as it was. In \(ready.copy) \(mend), resolve it, "
                + "run the tests it touches, and come again:\n" + LandingReport.list(files))
    }

    /// The branch and its copy as they were before `takeIn`.
    private func putBack(_ ready: LandingRepository.Ready) throws {
        let git = try shell.git(["rev-parse", "--absolute-git-dir"], in: ready.copy, cleans: true).text
        guard let standing = LandingRepository.standing(in: git) else { return }
        let undone = try shell.git(standing.undo.split(separator: " ").map(String.init), in: ready.copy, cleans: true)
        guard undone.code == 0 else {
            throw LandingEnd.refused(
                "\(ready.copy) is left in the middle of a \(standing.what), and git would not put it back:\n\(undone.said)")
        }
    }

    // MARK: - The check

    private func check(_ ready: LandingRepository.Ready, base: String, to: String, notes: Notes) throws {
        guard let line = rule.check else {
            say("the project names no check")
            return
        }
        let log = notes.log
        let descriptor = open(log, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw LandingEnd.refused("cannot write \(log): \(QueuePlaceFiles.reason())") }
        defer { close(descriptor) }
        say("checking: \(line)")
        let code = try shell.check(
            line, in: ready.copy,
            adding: [
                "SAQLUME_LANDING_BRANCH": order.branch, "SAQLUME_LANDING_INTO": order.into,
                "SAQLUME_LANDING_FROM": ready.target, "SAQLUME_LANDING_TO": to, "SAQLUME_LANDING_BASE": base,
            ], log: descriptor)
        let said = (try? Data(contentsOf: URL(fileURLWithPath: log))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        guard code == 0 else {
            throw LandingEnd(
                code: LandingEnd.red,
                words: "\(LandingShell.tail(said, 40))\nthe check is red (\(code)): \(line)\n\(order.branch) has \(order.into) in "
                    + "it now; mend it in \(ready.copy) and come again. All the check said: \(log)")
        }
        let last = LandingShell.tail(said, 20)
        if !last.isEmpty { say(last) }
        try repository.clean(ready.copy)
        guard try repository.tip(of: order.branch) == to,
              try repository.copies().contains(where: { $0.path == ready.copy && $0.branch == order.branch })
        else { throw LandingEnd.refused("\(order.branch) got other commits while it was checked: come again") }
    }

    // MARK: - Moving the target

    /// Moves the target to `to`; false when it is not where the check began.
    private func forward(_ ready: LandingRepository.Ready, to: String) throws -> Bool {
        guard try repository.tip(of: order.into) == ready.target else { return false }
        let run: LandingShell.Outcome
        if let copy = try repository.copies().first(where: { $0.branch == order.into }) {
            try repository.spareUntracked(
                repository.changed(from: ready.target, to: to, filter: "A"), in: copy.path, from: to)
            run = try shell.gitToTheEnd(
                ["-c", "merge.autoStash=false", "merge", "--ff-only", "--no-squash", "-q", to], in: copy.path)
        } else {
            // The owner may have begun a rebase of it while the check ran.
            try repository.notInTheMiddle(of: order.into)
            run = try shell.gitToTheEnd(
                ["update-ref", "-m", "saqlume: land \(order.branch)", "refs/heads/\(order.into)", to, ready.target],
                in: repository.folder)
        }
        // The branch says whether it is in, whatever git's code is: a hook
        // after the merge may fail.
        let now = try targetNow()
        if now == to { return true }
        guard now == ready.target else { return false }
        throw LandingEnd.refused("\(order.into) would not take \(order.branch):\n\(run.said)")
    }

    private func targetNow() throws -> String {
        try shell.git(["rev-parse", "--verify", "-q", "refs/heads/\(order.into)"], in: repository.folder, cleans: true).text
    }

    // MARK: - Notes

    /// What a landing keeps in the repository's common folder: the log of its
    /// check, and where the branch left its target when it first came. After a
    /// refusal the branch stands on a newer target, and what came with it would
    /// go unsaid.
    struct Notes {
        private let base: URL
        let log: String

        init(folder: String, order: LandingOrder) {
            let root = URL(fileURLWithPath: folder).appendingPathComponent("saqlume-landing", isDirectory: true)
            let name = RoutineCommandRunner.projectDigest("\(order.branch)\n\(order.into)")
            let bases = root.appendingPathComponent("bases", isDirectory: true)
            let logs = root.appendingPathComponent("logs", isDirectory: true)
            for folder in [bases, logs] {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            base = bases.appendingPathComponent(name)
            log = logs.appendingPathComponent("\(name).log").path
        }

        func base(_ ready: LandingRepository.Ready, in repository: LandingRepository) throws -> String {
            let now = try repository.mergeBase(ready.target, ready.tip) ?? ready.target
            if let kept = try? String(contentsOf: base, encoding: .utf8), !kept.isEmpty,
               try repository.isAncestor(kept, of: now) { return kept }
            try? now.write(to: base, atomically: true, encoding: .utf8)
            return now
        }

        func forget() { try? FileManager.default.removeItem(at: base) }
    }
}

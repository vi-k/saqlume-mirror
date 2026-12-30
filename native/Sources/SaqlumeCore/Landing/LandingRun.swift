import Foundation

/// `saqlume-run --land` (task 545): the branch's own place first, so nobody
/// lands into it while it goes on; inside it the place of its target; inside
/// that `LandingWork`. Each is this program again: the stop, the lock of one
/// who died and the circle are the queues' own.
enum LandingRun {
    static func run(_ land: LoadRunOptions.Land, label: String?, settings: QueueRunSettings) -> Int32 {
        let project = QueueProject.root(of: settings.cwd)
        let rule: LandingRule
        switch settings.store.settledLanding(of: project) {
        case let .rule(found): rule = found
        case .unallowed:
            settings.say("saqlume-run: refused: \(unallowed(project))")
            return QueueRunClient.refusedCode
        case .none:
            settings.say("saqlume-run: refused: \(notAllowed(project))")
            return QueueRunClient.refusedCode
        case .unreadable:
            settings.say("saqlume-run: refused: how the branches of \(project) are landed cannot be read")
            return QueueRunClient.refusedCode
        }
        let shell = LandingShell(environment: settings.environment, signals: settings.watchedSignals)
        let repository = LandingRepository(shell: shell, folder: settings.cwd)
        let order: LandingOrder
        do {
            order = LandingOrder(
                branch: try land.branch ?? repository.current(), into: land.into ?? rule.into, by: land.by ?? rule.by)
            if land.step == .first, try repository.ready(order, defaultBranch: rule.into, inPlace: false).landed {
                settings.tell("\(order.into) has \(order.branch) already")
                return 0
            }
        } catch let end as LandingEnd {
            settings.tell(end.words)
            return end.code
        } catch let stopped as LandingShell.Stopped {
            return 128 + stopped.signal
        } catch {
            settings.tell("\(error)")
            return LandingEnd.refused
        }

        func again(_ step: LoadRunOptions.Land.Step) -> [String] {
            [settings.program, "--land", order.branch, "--into", order.into, "--by", order.by.rawValue]
                + (label.map { ["--label", $0] } ?? []) + [step.rawValue]
        }
        let shown = ["saqlume-run", "--land", order.branch, "--into", order.into]
        switch land.step {
        case .first:
            return QueueRunClient(
                queue: LandingBranch.queue(order.branch), label: "→ \(order.into)", command: again(.held), shown: shown,
                landing: .onward(into: order.into), settings: settings
            ).run()
        case .held:
            return QueueRunClient(
                queue: LandingBranch.queue(order.into), label: order.branch + (label.map { " · \($0)" } ?? ""),
                command: again(.work), shown: shown, landing: .last(branch: order.branch), settings: settings
            ).run()
        case .work:
            return LandingWork(order: order, rule: rule, folder: settings.cwd, shell: shell, say: settings.tell).run()
        }
    }

    /// Whether `branch` is one of the repository's, for a command of the
    /// session's own in its queue: the words when it is not.
    static func refusal(of branch: String, settings: QueueRunSettings) -> LandingEnd? {
        let shell = LandingShell(environment: settings.environment, signals: [])
        do {
            _ = try LandingRepository(shell: shell, folder: settings.cwd).tip(of: branch)
            return nil
        } catch {
            return error as? LandingEnd ?? .refused("\(error)")
        }
    }

    static func unallowed(_ project: String) -> String {
        QueueRunClient.unallowed("how the branches are landed", project)
    }

    static func notAllowed(_ project: String) -> String {
        "the branches of \(project) are not landed through Saqlume; it is allowed with set_landing, on the owner's word"
    }
}

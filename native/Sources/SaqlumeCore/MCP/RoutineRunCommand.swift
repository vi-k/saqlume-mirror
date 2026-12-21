import Foundation

/// `saqlume-run-routine <key>` (task 84; `saqlume-run-periodic` before
/// task 393, a name it answers to still; by key since task 426): a
/// script's or a git hook's way to start a run of routine `<key>` of the
/// project the current
/// folder is in — a worktree's is its main checkout's — as a session's
/// `run_routine` starts one, `by: trigger`.
///
/// It is the MCP server's binary under a link of this name beside it in
/// `~/Library/Application Support/Saqlume/bin/` (`StableHookManager`; on
/// Linux `RoleLinks` in `~/.local/share/saqlume/bin/`), told
/// apart by the name it was started by. The answer is one line and the exit
/// code: 0 the run began, 1 the helper refused it, 2 the arguments are not a
/// key (`RoutineKey`), 3 no helper answered, 4 a run of the routine goes on
/// already. Any of
/// the owner's processes may call it: the helper's socket is open to him
/// alone.
public struct RoutineRunCommand: Sendable {
    public static let name = "saqlume-run-routine"
    /// Its name before task 393, linked beside it for the scripts that call it.
    public static let formerName = "saqlume-run-periodic"

    /// How long the helper's answer is worth waiting for: it starts the run
    /// before it answers.
    static let patience: Duration = .seconds(15)

    let arguments: [String]

    /// Nil for a program not started by `name`.
    public init?(arguments: [String]) {
        guard let first = arguments.first,
            [Self.name, Self.formerName].contains((first as NSString).lastPathComponent)
        else { return nil }
        self.arguments = Array(arguments.dropFirst())
    }

    /// Asks the helper at `socketURL` and says its answer: `say(line, failed)`
    /// once, to standard error when `failed`. The exit code is returned.
    public func run(
        directory: String,
        socketURL: URL?,
        say: (String, Bool) -> Void
    ) -> Int32 {
        run(directory: directory, say: say) { route, payload in
            guard let socketURL else { throw HelperLineError.noHelper(path: HostWords.current.dataPath) }
            var line = UnixSocketHelperLine(socketURL: socketURL)
            line.client = Self.name
            return try line.askBlocking(route, payload, patience: Self.patience)
        }
    }

    func run(
        directory: String,
        say: (String, Bool) -> Void,
        ask: (String, [String: JSONValue]) throws -> JSONValue
    ) -> Int32 {
        guard arguments.count == 1, let key = RoutineKey(String(arguments[0].drop { $0 == "@" })) else {
            say("usage: \(Self.name) <key of a routine>", true)
            return 2
        }
        do {
            _ = try ask("routine_run", ["project": .string(directory), "routine": .string(key.value)])
            say("\(Self.name): a run of @\(key.value) began", false)
            return 0
        } catch let refusal as HelperRefusal {
            say("\(Self.name): \(refusal.message) (\(refusal.code))", true)
            return refusal.code == "tracker_routine_running" ? 4 : 1
        } catch let trouble as HelperLineError {
            say("\(Self.name): Saqlume did not answer: \(trouble.message)", true)
            return 3
        } catch {
            say("\(Self.name): \(error)", true)
            return 3
        }
    }
}

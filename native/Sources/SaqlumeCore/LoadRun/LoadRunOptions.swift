import Foundation

/// What `saqlume-run` was asked to do (task 148), read from its arguments.
///
/// - A run: `saqlume-run [--label L] -- <command> …` takes a place at the
///   load desk, runs the command in it and holds the place until the
///   command ends.
/// - A holder: `saqlume-run --hold --owner <pid> --ready <file> --notes
///   <file> [--log <file>] --label L --command <words>` takes a place for
///   the script that started it (`scripts/check_queue.sh`) and holds it while
///   that script lives and is its parent, as the perl holder of the file
///   queue does. The format of `ready` is `LoadRunReadyFile`'s.
/// - A landing: `saqlume-run --land [<branch>] [--into <branch>] [--by
///   rebase|merge]` puts a branch into another through their queues (task 545,
///   `LandingRun`).
/// - A question: `saqlume-run --places` prints how many runs go at once
///   (`runs.at_once`, task 558) and `saqlume-run --memory-share` how much of
///   the memory they divide, in percent (`runs.memory_share`, task 562), for
///   the file queue; the program answers it before it reads any other
///   argument.
struct LoadRunOptions: Equatable, Sendable {
    struct Hold: Equatable, Sendable {
        /// The script the place is for: the holder lets go once its parent
        /// is no longer this process.
        let owner: Int32
        let ready: String
        let notes: String
        let log: String?
        /// The script's command as one line, for the snapshot and the
        /// waiting lines: the helper cannot read it from the process table.
        let command: String
    }

    struct Land: Equatable, Sendable {
        /// The three processes of one landing, each inside the one before.
        enum Step: String, Equatable, Sendable {
            /// Takes the branch's own place.
            case first
            /// Takes the place of the branch it goes into.
            case held = "--landing-held"
            /// Lands it.
            case work = "--landing-work"
        }

        /// Nil for the one checked out here, the project's target and its way.
        var branch: String?
        var into: String?
        var by: LandingRule.Way?
        var step: Step = .first
    }

    /// What a command of a queue waits for while it has its place (`--waits`,
    /// task 546).
    enum Waits: String, Equatable, Sendable {
        /// Maybe the owner: its place is not idle for that.
        case owner
        /// No other queue, and it ends by itself: one inside another place may
        /// wait for it with no helper to ask.
        case none
    }

    enum Mode: Equatable, Sendable {
        case run(command: [String])
        case hold(Hold)
    }

    var label: String?
    var mode: Mode
    /// The class the run asks for (`--class`, task 152): `idle` goes after
    /// every `default` run and gives its place up to one that cannot wait.
    /// Nil asks for none, and then `SAQLUME_RUN_CLASS` may.
    var loadClass: String? = nil
    /// The project's queue to stand in (`--queue`, task 543); nil is the
    /// machine's queue of runs.
    var queue: String? = nil
    var waits: Waits? = nil
    /// A landing (`--land`, task 545), which is no run of the machine's: the
    /// `mode` says nothing then.
    var land: Land? = nil

    static let places = "--places"
    static let memoryShare = "--memory-share"

    static let usage = """
        usage: saqlume-run [--label LABEL] [--class idle] -- COMMAND [ARGUMENT ...]
               saqlume-run --queue NAME [--waits owner|none] [--label LABEL] -- COMMAND [ARGUMENT ...]
               saqlume-run --queue @BRANCH [--waits owner|none] [--label LABEL] -- COMMAND [ARGUMENT ...]
               saqlume-run --land [BRANCH] [--into BRANCH] [--by rebase|merge] [--label LABEL]
               saqlume-run --hold --owner PID --ready FILE --notes FILE [--log FILE] [--class idle] --label LABEL --command WORDS
               saqlume-run --places
               saqlume-run --memory-share
        """

    /// The arguments after the program's name.
    static func parse(_ arguments: [String]) throws(LoadRunUsageError) -> LoadRunOptions {
        var label: String?
        var loadClass: String?
        var queue: String?
        var waits: Waits?
        var hold = false
        var owner: Int32?
        var ready: String?
        var notes: String?
        var log: String?
        var command: String?
        var landing = false
        var land = Land()
        var index = 0

        func value(_ name: String) throws(LoadRunUsageError) -> String {
            index += 1
            guard index < arguments.count else { throw LoadRunUsageError("\(name) needs a value") }
            return arguments[index]
        }

        func branch(_ name: String) throws(LoadRunUsageError) -> String {
            let word = try value(name)
            guard LandingBranch.isBranch(word) else { throw LoadRunUsageError("\(name) is not a branch's name: \(word)") }
            return word
        }

        func finish(_ rest: [String]) throws(LoadRunUsageError) -> LoadRunOptions {
            guard queue == nil || (!hold && loadClass == nil) else {
                throw LoadRunUsageError("--queue goes with neither --hold nor --class")
            }
            guard waits == nil || queue != nil else { throw LoadRunUsageError("--waits goes with --queue") }
            if landing {
                guard !hold, queue == nil, loadClass == nil, owner == nil, ready == nil, notes == nil, log == nil,
                      command == nil
                else { throw LoadRunUsageError("--land goes with --into, --by and --label alone") }
                guard rest.isEmpty else { throw LoadRunUsageError("--land runs no command of yours") }
                return LoadRunOptions(label: label, mode: .run(command: []), land: land)
            }
            guard land == Land() else { throw LoadRunUsageError("--into and --by are a landing's") }
            if hold {
                guard rest.isEmpty else { throw LoadRunUsageError("a holder runs no command") }
                guard let owner, let ready, let notes, let label, let command else {
                    throw LoadRunUsageError("--hold needs --owner, --ready, --notes, --label and --command")
                }
                return LoadRunOptions(
                    label: label,
                    mode: .hold(Hold(owner: owner, ready: ready, notes: notes, log: log, command: command)),
                    loadClass: loadClass)
            }
            guard owner == nil, ready == nil, notes == nil, log == nil, command == nil else {
                throw LoadRunUsageError("--owner, --ready, --notes, --log and --command are the holder's")
            }
            guard let first = rest.first, !first.isEmpty else { throw LoadRunUsageError("no command to run") }
            return LoadRunOptions(label: label, mode: .run(command: rest), loadClass: loadClass, queue: queue, waits: waits)
        }

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--":
                index += 1
                return try finish(Array(arguments[index...]))
            case "--label": label = try value(argument)
            case "--class": loadClass = try value(argument)
            case "--queue":
                let name = try value(argument)
                guard LandingBranch.isQueue(name) else {
                    throw LoadRunUsageError("--queue is not a queue's name: \(name)")
                }
                queue = name
            case "--waits":
                let word = try value(argument)
                guard let named = Waits(rawValue: word) else {
                    throw LoadRunUsageError("--waits is owner or none, not \(word)")
                }
                waits = named
            case "--hold": hold = true
            case "--land": landing = true
            case Land.Step.held.rawValue: land.step = .held
            case Land.Step.work.rawValue: land.step = .work
            case "--into": land.into = try branch(argument)
            case "--by":
                let word = try value(argument)
                guard let way = LandingRule.Way(rawValue: word) else {
                    throw LoadRunUsageError("--by is rebase or merge, not \(word)")
                }
                land.by = way
            case "--owner":
                let word = try value(argument)
                guard let pid = Int32(word), pid > 1 else {
                    throw LoadRunUsageError("--owner is not a process id: \(word)")
                }
                owner = pid
            case "--ready": ready = try value(argument)
            case "--notes": notes = try value(argument)
            case "--log": log = try value(argument)
            case "--command": command = try value(argument)
            default:
                guard !argument.hasPrefix("-") else { throw LoadRunUsageError("unknown option \(argument)") }
                if landing, land.branch == nil {
                    guard LandingBranch.isBranch(argument) else {
                        throw LoadRunUsageError("not a branch's name: \(argument)")
                    }
                    land.branch = argument
                    break
                }
                return try finish(Array(arguments[index...]))
            }
            index += 1
        }
        return try finish([])
    }
}

struct LoadRunUsageError: Error, Equatable, Sendable {
    let message: String

    init(_ message: String) {
        self.message = message
    }
}

/// The file a holder answers its script through, written whole at once
/// (through `<file>.tmp` and a rename), one value per line:
///
/// - a place: its number, the token, the cores, the megabytes —
///   `1\n<token>\n7\n16384\n`. The first line alone is what the perl holder
///   writes, so a reader of `head -1` reads the place either way;
/// - inside a run that holds a place already: `nested`, the token of that
///   place, the cores, the megabytes; the holder then exits;
/// - no place: one line, `outside <reason>` (not a session of the window,
///   or monitoring off) or `unqueued <reason>` (no helper to ask); the
///   holder then exits and the script goes the file queue's way.
enum LoadRunReadyFile {
    static func place(_ place: Int, token: String, share: LoadShare) -> String {
        "\(place)\n\(token)\n\(share.cpus)\n\(share.memoryMB)\n"
    }

    static func nested(token: String, share: LoadShare) -> String {
        "nested\n\(token)\n\(share.cpus)\n\(share.memoryMB)\n"
    }

    static func without(_ state: String, reason: String) -> String {
        "\(state) \(reason.replacingOccurrences(of: "\n", with: " "))\n"
    }

    /// Writes `text` to `path` whole: a reader sees nothing or all of it.
    static func write(_ text: String, to path: String) -> Bool {
        let staged = path + ".tmp"
        guard FileManager.default.createFile(atPath: staged, contents: Data(text.utf8)) else { return false }
        guard rename(staged, path) == 0 else {
            unlink(staged)
            return false
        }
        return true
    }
}

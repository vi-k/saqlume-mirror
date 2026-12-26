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
/// - A question: `saqlume-run --places` prints how many runs go at once
///   (`runs.at_once`, task 558), for the file queue; the program answers it
///   before it reads any other argument.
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

    static let places = "--places"

    static let usage = """
        usage: saqlume-run [--label LABEL] [--class idle] -- COMMAND [ARGUMENT ...]
               saqlume-run --queue NAME [--label LABEL] -- COMMAND [ARGUMENT ...]
               saqlume-run --hold --owner PID --ready FILE --notes FILE [--log FILE] [--class idle] --label LABEL --command WORDS
               saqlume-run --places
        """

    /// The arguments after the program's name.
    static func parse(_ arguments: [String]) throws(LoadRunUsageError) -> LoadRunOptions {
        var label: String?
        var loadClass: String?
        var queue: String?
        var hold = false
        var owner: Int32?
        var ready: String?
        var notes: String?
        var log: String?
        var command: String?
        var index = 0

        func value(_ name: String) throws(LoadRunUsageError) -> String {
            index += 1
            guard index < arguments.count else { throw LoadRunUsageError("\(name) needs a value") }
            return arguments[index]
        }

        func finish(_ rest: [String]) throws(LoadRunUsageError) -> LoadRunOptions {
            guard queue == nil || (!hold && loadClass == nil) else {
                throw LoadRunUsageError("--queue goes with neither --hold nor --class")
            }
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
            return LoadRunOptions(label: label, mode: .run(command: rest), loadClass: loadClass, queue: queue)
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
                guard QueueDescription.isName(name) else {
                    throw LoadRunUsageError("--queue is not a queue's name: \(name)")
                }
                queue = name
            case "--hold": hold = true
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

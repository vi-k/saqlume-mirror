#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Runs the steps of a landing, git and the project's check, and stops them
/// when the landing is stopped (task 545).
///
/// Each step is in a process group of its own: Ctrl+C in a terminal reaches
/// this process alone, which passes it on and then puts the branch back.
final class LandingShell {
    /// The landing was stopped by this signal.
    struct Stopped: Error, Equatable { let signal: Int32 }

    struct Outcome {
        let code: Int32
        let output: Data
        let errors: Data

        var text: String { String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        var lines: [String] { text.split(separator: "\n").map(String.init) }
        /// The paths of an output with `-z`.
        var paths: [String] { output.split(separator: 0).map { String(decoding: $0, as: UTF8.self) } }
        /// The end of all it said, for whoever is to mend it.
        var said: String { LandingShell.tail(String(decoding: output + errors, as: UTF8.self), 20) }
    }

    /// How long a step has after TERM.
    static let patience: Double = 10

    /// The session's own environment, for the check.
    let environment: [String: String]
    private let gitEnvironment: [String: String]
    private let events: LoadRunEvents
    private(set) var stopped: Int32?

    init(environment: [String: String], signals: [Int32] = []) {
        // A landing may be asked for from a hook, whose git speaks of another
        // copy through these.
        let clean = environment.filter { !Self.ofAnotherCopy.contains($0.key) }
        self.environment = clean
        gitEnvironment = clean.merging([
            "GIT_EDITOR": "true", "GIT_SEQUENCE_EDITOR": "true", "GIT_TERMINAL_PROMPT": "0", "GIT_MERGE_AUTOEDIT": "no",
        ]) { $1 }
        events = LoadRunEvents(signals: signals)
    }

    private static let ofAnotherCopy: Set<String> = [
        "GIT_DIR", "GIT_WORK_TREE", "GIT_IMPLICIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_COMMON_DIR",
        "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_QUARANTINE_PATH", "GIT_NAMESPACE",
        "GIT_REFLOG_ACTION", "GIT_LITERAL_PATHSPECS", "GIT_GLOB_PATHSPECS", "GIT_NOGLOB_PATHSPECS",
        "GIT_ICASE_PATHSPECS",
    ]

    /// `git <arguments>` in `folder`. One that `cleans` up runs to its end
    /// though the landing is stopped.
    func git(_ arguments: [String], in folder: String, cleans: Bool = false) throws -> Outcome {
        let output = Scratch()
        let errors = Scratch()
        let code = try run(
            ["git"] + arguments, in: folder, environment: gitEnvironment, output: output.descriptor,
            errors: errors.descriptor, cleans: cleans)
        return Outcome(code: code, output: output.read(), errors: errors.read())
    }

    /// The project's check, all it says going to `log`.
    func check(_ line: String, in folder: String, adding extra: [String: String], log: Int32) throws -> Int32 {
        try run(
            ["/bin/sh", "-c", line], in: folder, environment: environment.merging(extra) { $1 }, output: log,
            errors: log, cleans: false)
    }

    private func run(
        _ words: [String], in folder: String, environment: [String: String], output: Int32, errors: Int32, cleans: Bool
    ) throws -> Int32 {
        hear(0)
        if let stopped, !cleans { throw Stopped(signal: stopped) }
        // By the session's own PATH, as its shell finds them.
        guard let pid = SpawnedProcess.spawn(
            "/usr/bin/env", words, folder: folder, environment: environment, output: output, errors: errors)
        else { throw LandingEnd(code: LandingEnd.refused, words: "cannot run \(words[0]) in \(folder)") }
        _ = events.watch(child: pid)
        var killAt: Double?
        while true {
            if let code = SpawnedProcess.ended(pid) {
                hear(0)
                guard !cleans else { return code }
                if let stopped { throw Stopped(signal: stopped) }
                // The owner's stop goes to every process there is, and this
                // one may hear of it last.
                if code == 128 + SIGTERM { throw Stopped(signal: SIGTERM) }
                return code
            }
            hear(killAt.map { max(0.05, $0 - loadRunNow()) } ?? 1)
            guard stopped != nil, !cleans else { continue }
            if let at = killAt {
                if loadRunNow() >= at { killpg(pid, SIGKILL) }
            } else {
                killpg(pid, SIGTERM)
                killAt = loadRunNow() + Self.patience
            }
        }
    }

    /// `git <arguments>` that nothing cuts short: neither a signal to this
    /// process or its group, nor the owner's stop, which goes to the tree. It
    /// is in a group of its own and its parent is gone, so it ends whatever
    /// becomes of the landing. A killed `git merge` would leave the owner's
    /// copy half of one commit and half of another.
    func gitToTheEnd(_ arguments: [String], in folder: String) throws -> Outcome {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("saqlume-land-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let script = """
            into=$1; shift
            ( "$@" >"$into/out" 2>"$into/err"; echo $? >"$into/code.part"; mv "$into/code.part" "$into/code" ) &
            """
        hear(0)
        if let stopped { throw Stopped(signal: stopped) }
        let nowhere = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(nowhere) }
        guard let pid = SpawnedProcess.spawn(
            "/bin/sh", ["-c", script, "sh", scratch.path, "git"] + arguments, folder: folder,
            environment: gitEnvironment, output: nowhere, errors: nowhere)
        else { throw LandingEnd(code: LandingEnd.refused, words: "cannot run git in \(folder)") }
        _ = SpawnedProcess.wait(pid)
        let done = scratch.appendingPathComponent("code")
        // The code, or nobody left in the group to write it.
        while !FileManager.default.fileExists(atPath: done.path), killpg(pid, 0) == 0 { hear(0.02) }
        func read(_ name: String) -> Data { (try? Data(contentsOf: scratch.appendingPathComponent(name))) ?? Data() }
        let code = Int32(String(decoding: read("code"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        return Outcome(code: code ?? 128 + SIGKILL, output: read("out"), errors: read("err"))
    }

    private func hear(_ seconds: Double) {
        for case let .signal(signal) in events.wait(seconds) where stopped == nil { stopped = signal }
    }

    static func tail(_ text: String, _ count: Int) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .reversed().drop { $0.isEmpty }.prefix(count).reversed().joined(separator: "\n")
    }
}

/// A file with no name, for what a step says.
private final class Scratch {
    let descriptor: Int32

    init() {
        var template = Array((NSTemporaryDirectory() + "/saqlume-land.XXXXXX").utf8CString)
        descriptor = mkstemp(&template)
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        unlink(template)
    }

    deinit { close(descriptor) }

    func read() -> Data {
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, off_t(out.count)) }
            guard count > 0 else { return out }
            out.append(contentsOf: buffer.prefix(count))
        }
    }
}

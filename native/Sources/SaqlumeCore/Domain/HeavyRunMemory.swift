#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// A run without its words: what the bridge and the queue make of the same
/// command of the same project, in any of its worktrees, and all that is
/// kept of it (task 463).
struct HeavyRunFingerprint: Codable, Equatable, Hashable, Sendable {
    /// Of the project, the folder inside its working copy, the words, and
    /// for a script where it lies.
    let run: String
    /// Of the words alone: what the helper finds the command of a process
    /// by, whose folder may have changed since.
    let words: String

    init(run: String, words: String) {
        self.run = run
        self.words = words
    }

    /// Nil for a run the line does not show whole. Reads the file system:
    /// the folder's links and its `.git`.
    init?(_ run: HeavyRun) {
        guard run.identifiable, let directory = run.directory, let real = Self.real(directory) else { return nil }
        var parts = Self.place(of: real) + run.words
        if let program = run.program {
            let path = program.hasPrefix("/") ? program : real + "/" + program
            let folder = path.parentPath
            parts += Self.place(of: Self.real(folder) ?? folder)
        }
        self.init(run: Self.digest(parts), words: Self.words(of: run))
    }

    /// The project of [folder] and the folder inside its working copy.
    private static func place(of folder: String) -> [String] {
        let place = GitProject.place(of: folder)
        return [real(place.project) ?? place.project, place.inside]
    }

    static func words(of run: HeavyRun) -> String { digest(run.words) }

    /// Whether [text] has the shape of one.
    static func isDigest(_ text: String) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static let length = 32

    /// Each part with its length, so no two lists of parts read the same.
    private static func digest(_ parts: [String]) -> String {
        var data = Data()
        for part in parts {
            data.append(Data("\(part.utf8.count):".utf8))
            data.append(Data(part.utf8))
        }
        return String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(length))
    }

    private static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// What the helper measured of runs, by their fingerprints: the last measure
/// counts. The helper alone writes it, whole, into a file beside its notices
/// for the bridge, which reads it before a command without asking anybody.
/// A file it cannot read is no memory.
struct HeavyRunMemory: Equatable, Sendable {
    enum Verdict: String, Sendable {
        /// Noticed heavy past the queue.
        case heavy
        /// Over in the queue in less than ``HeavyRunMemory/lightLimit``, or
        /// one that queues itself.
        case light
    }

    struct Entry: Equatable, Sendable {
        let verdict: Verdict
        /// The day it was last measured, in days since 1970.
        let day: Int
    }

    static let fileName = "heavy-runs"
    static let header = "saqlume heavy-runs 1"
    static let keptRuns = 2_000
    static let keptDays = 60
    /// How long a run may hold a place and still be light: as long as the
    /// watch looks at a run before it calls it heavy.
    static let lightLimit = LoadRunWatch.noticeWindow

    private(set) var entries: [String: Entry] = [:]

    init() {}

    init(text: String) {
        let lines = text.split(separator: "\n")
        guard lines.first.map(String.init) == Self.header else { return }
        for line in lines.dropFirst().prefix(Self.keptRuns) {
            let fields = line.split(separator: " ")
            guard fields.count == 3, HeavyRunFingerprint.isDigest(String(fields[0])),
                  let verdict = Verdict(rawValue: String(fields[1])), let day = Int(fields[2]) else { continue }
            entries[String(fields[0])] = Entry(verdict: verdict, day: day)
        }
    }

    var text: String {
        ([Self.header] + entries.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.verdict.rawValue) \($0.value.day)" })
            .joined(separator: "\n") + "\n"
    }

    func verdict(of run: HeavyRunFingerprint) -> Verdict? { entries[run.run]?.verdict }

    /// Takes a measure in; false when it says what the memory says already.
    @discardableResult
    mutating func record(_ verdict: Verdict, of run: HeavyRunFingerprint, at now: Date) -> Bool {
        let entry = Entry(verdict: verdict, day: Self.day(now))
        guard entries[run.run] != entry else { return false }
        entries[run.run] = entry
        entries = entries.filter { $0.value.day > entry.day - Self.keptDays }
        if entries.count > Self.keptRuns {
            let oldest = entries.filter { $0.key != run.run }
                .sorted { ($0.value.day, $0.key) < ($1.value.day, $1.key) }
                .prefix(entries.count - Self.keptRuns)
            for (key, _) in oldest { entries[key] = nil }
        }
        return true
    }

    private static func day(_ moment: Date) -> Int { Int(moment.timeIntervalSince1970 / 86_400) }

    // MARK: - The file

    static func url(boxes: URL) -> URL { boxes.appendingPathComponent(fileName, isDirectory: false) }

    static func read(boxes: URL) -> HeavyRunMemory {
        guard let data = try? Data(contentsOf: url(boxes: boxes)), let text = String(data: data, encoding: .utf8)
        else { return HeavyRunMemory() }
        return HeavyRunMemory(text: text)
    }

    func write(boxes: URL) throws {
        try Data(text.utf8).write(to: Self.url(boxes: boxes), options: .atomic)
    }
}

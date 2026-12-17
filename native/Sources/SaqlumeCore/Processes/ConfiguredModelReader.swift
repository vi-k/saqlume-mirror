#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What a vendor is set to use when a session does not name a model itself.
protocol ConfiguredModelReading: Sendable {
    func model(for vendor: AgentVendor) -> String?
}

struct NoConfiguredModelReader: ConfiguredModelReading {
    init() {}

    func model(for vendor: AgentVendor) -> String? { nil }
}

/// Reads the one key of a vendor's own settings that says which model it uses.
///
/// The second of the two answers a session's model can have, and the weaker one:
/// a session that named a model on its command line has settled the question,
/// and this is what is left for one that did not. It is the setting rather than
/// the truth — `/model` inside a session changes what that session asks and
/// leaves this file alone — which is why what reads it also says where the word
/// came from.
///
/// Nothing else in either file is read, and neither file is written.
final class ConfiguredModelReader: ConfiguredModelReading, @unchecked Sendable {
    init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        contents: @escaping @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) },
        stamp: @escaping @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp?
            = DarwinAgentSessionMetadataReader.currentStamp
    ) {
        files = [
            .claude: homeDirectory.appendingPathComponent(".claude/settings.json"),
            .codex: homeDirectory.appendingPathComponent(".codex/config.toml"),
        ]
        self.contents = contents
        self.stamp = stamp
    }

    private let files: [AgentVendor: URL]
    private let contents: @Sendable (URL) -> Data?
    private let stamp: @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp?
    private let lock = NSLock()
    private var cached: [AgentVendor: (stamp: DarwinAgentSessionMetadataReader.Stamp, model: String?)] = [:]

    /// The sampling cycle asks every five seconds and the answer changes about
    /// never, so the file is stamped each time and read only when the stamp moves.
    func model(for vendor: AgentVendor) -> String? {
        guard let url = files[vendor] else { return nil }
        guard let current = stamp(url) else {
            lock.withLock { cached.removeValue(forKey: vendor) }
            return nil
        }
        if let entry = lock.withLock({ cached[vendor] }), entry.stamp == current {
            return entry.model
        }
        let model = contents(url).flatMap { Self.model(of: vendor, in: $0) }
        lock.withLock { cached[vendor] = (current, model) }
        return model
    }

    static func model(of vendor: AgentVendor, in data: Data) -> String? {
        guard data.count <= 1024 * 1024 else { return nil }
        let value = switch vendor {
        case .claude: claudeModel(in: data)
        case .codex: codexModel(in: data)
        // agy keeps its model in `~/.gemini/antigravity-cli/settings.json`, and
        // keeps it as a display name — «Gemini 3.8 Flash (High)». A word with
        // spaces in it is not a model's name to the reader that sanitises these,
        // so reading the file would answer nothing; a run that names `--model`
        // itself is read from the command line like every other vendor's.
        case .agy: String?.none
        }
        return value.flatMap(DarwinEphemeralArgumentReader.sanitizedModel)
    }

    private static func claudeModel(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let settings = object as? [String: Any] else {
            return nil
        }
        return settings["model"] as? String
    }

    /// Read by the line the key stands on rather than by parsing the file.
    ///
    /// A bare assignment belongs to the top level only until the first
    /// `[section]` header; the same key under `[tui]` is another key entirely, and
    /// a reader that took the last `model =` in the file would answer with it.
    private static func codexModel(in data: Data) -> String? {
        guard let source = String(data: data, encoding: .utf8) else { return nil }
        for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { return nil }
            guard line.hasPrefix("model"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[line.startIndex..<equals].trimmingCharacters(in: .whitespaces)
            guard key == "model" else { continue }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return nil }
            return String(value.dropFirst().dropLast())
        }
        return nil
    }
}

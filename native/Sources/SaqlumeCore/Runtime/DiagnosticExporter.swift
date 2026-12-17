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

enum DiagnosticExporterError: Error, Equatable, Sendable {
    case previewMismatch
    case unsafeSource
    case unsafeDestination
    case exportFailed
}

final class DiagnosticExporter: @unchecked Sendable {
    private struct ExportFile {
        let path: String
        let fields: [String]
        let content: Data
    }

    private struct CachedPreview {
        let manifest: DiagnosticManifest
        let files: [ExportFile]
    }

    private struct ManifestBody: Codable {
        let version: Int
        let createdAt: Date
        let files: [DiagnosticManifestFile]
    }

    private struct AggregateSnapshot: Codable {
        let available: Bool
        let capturedAt: Date?
        let host: HostSample?
        let activeAgentCount: Int
        let incidentCount: Int
        let settings: Settings?
    }

    private let lock = NSLock()
    private let logsDirectory: URL
    private let settingsProvider: () throws -> Settings
    private let integrityProvider: () throws -> DiagnosticIntegrityResult
    private let snapshotProvider: () throws -> Snapshot?
    private let now: () -> Date
    private var cachedPreview: CachedPreview?

    init(
        logsDirectory: URL,
        settings: @escaping () throws -> Settings,
        integrity: @escaping () throws -> DiagnosticIntegrityResult,
        snapshot: @escaping () throws -> Snapshot?,
        now: @escaping () -> Date = Date.init
    ) {
        self.logsDirectory = logsDirectory
        settingsProvider = settings
        integrityProvider = integrity
        snapshotProvider = snapshot
        self.now = now
    }

    func preview() throws -> DiagnosticManifest {
        try lock.withLock {
            let files = try buildExportFiles()
            let createdAt = now()
            let manifestFiles = files.map {
                DiagnosticManifestFile(path: $0.path, fields: $0.fields)
            }
            let body = ManifestBody(
                version: DiagnosticManifest.version,
                createdAt: createdAt,
                files: manifestFiles
            )
            let hash = Self.sha256(try Self.encode(body))
            let manifest = DiagnosticManifest(
                createdAt: createdAt,
                files: manifestFiles,
                approvalHash: hash
            )
            cachedPreview = CachedPreview(manifest: manifest, files: files)
            return manifest
        }
    }

    func export(
        approvedManifestHash: String,
        to destination: URL
    ) throws -> URL {
        try lock.withLock {
            guard let cachedPreview,
                  cachedPreview.manifest.approvalHash == approvedManifestHash.lowercased() else {
                throw DiagnosticExporterError.previewMismatch
            }
            try Self.prepareDestination(destination)
            let manifestObject = try Self.jsonObject(cachedPreview.manifest)
            let archiveObject: [String: Any] = [
                "version": 1,
                "manifest": manifestObject,
                "files": cachedPreview.files.map { file in
                    [
                        "path": file.path,
                        "content": String(decoding: file.content, as: UTF8.self),
                    ]
                },
            ]
            let archiveData = try JSONSerialization.data(
                withJSONObject: archiveObject,
                options: [.prettyPrinted, .sortedKeys]
            )
            let output = destination.appendingPathComponent(
                "saqlume-diagnostics-\(approvedManifestHash.prefix(12)).json"
            )
            do {
                try Self.writeExclusive(archiveData, to: output)
            } catch {
                throw DiagnosticExporterError.exportFailed
            }
            self.cachedPreview = nil
            return output
        }
    }

    private func buildExportFiles() throws -> [ExportFile] {
        var files = try sanitizedLogFiles()
        let settings = try settingsProvider()
        files.append(try Self.jsonFile(path: "settings.json", value: settings))
        files.append(try Self.jsonFile(path: "integrity.json", value: integrityProvider()))
        let snapshot = try snapshotProvider()
        files.append(try Self.jsonFile(
            path: "aggregate_snapshot.json",
            value: AggregateSnapshot(
                available: snapshot != nil,
                capturedAt: snapshot?.capturedAt,
                host: snapshot?.host,
                activeAgentCount: snapshot?.agents.count ?? 0,
                incidentCount: snapshot?.incidents.count ?? 0,
                settings: snapshot?.settings
            )
        ))
        return files
    }

    private func sanitizedLogFiles() throws -> [ExportFile] {
        guard FileManager.default.fileExists(atPath: logsDirectory.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(
            at: logsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        )
        return try urls.compactMap { url in
            guard Self.allowedLogName(url.lastPathComponent),
                  let resources = try? url.resourceValues(forKeys: [
                      .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                  ]),
                  resources.isRegularFile == true,
                  resources.isSymbolicLink != true,
                  (resources.fileSize ?? 0) <= 1_048_576 else { return nil }
            let input = try Data(contentsOf: url, options: [.mappedIfSafe])
            let sanitized = Self.sanitizeLog(input)
            guard !sanitized.content.isEmpty else { return nil }
            return ExportFile(
                path: "logs/\(url.lastPathComponent)",
                fields: sanitized.fields,
                content: sanitized.content
            )
        }.sorted { $0.path < $1.path }
    }

    private static func sanitizeLog(_ input: Data) -> (content: Data, fields: [String]) {
        let allowed: Set<String> = [
            "timestamp", "level", "event", "component", "stage", "operation",
            "status", "code", "count", "duration_ms", "cwd_basename", "vendor",
        ]
        var output = Data()
        var fields = Set<String>()
        for rawLine in input.split(separator: 0x0A) {
            guard rawLine.count <= 16_384,
                  let object = try? JSONSerialization.jsonObject(with: Data(rawLine)),
                  let dictionary = object as? [String: Any] else { continue }
            var clean: [String: Any] = [:]
            for (key, value) in dictionary where allowed.contains(key) {
                if let value = safeLogValue(value, key: key) {
                    clean[key] = value
                    fields.insert(key)
                }
            }
            guard ["timestamp", "level", "event"].allSatisfy({ clean[$0] != nil }),
                  var line = try? JSONSerialization.data(withJSONObject: clean, options: [.sortedKeys])
            else { continue }
            line.append(0x0A)
            output.append(line)
        }
        return (output, fields.sorted())
    }

    private static func safeLogValue(_ value: Any, key: String) -> Any? {
        if let number = value as? NSNumber { return number }
        guard let string = value as? String,
              !string.isEmpty,
              string.utf8.count <= 128,
              !string.contains("/"),
              !string.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        if key == "cwd_basename", string == "." || string == ".." { return nil }
        return string
    }

    private static func jsonFile<Value: Encodable>(
        path: String,
        value: Value
    ) throws -> ExportFile {
        let content = try encode(value)
        let object = try JSONSerialization.jsonObject(with: content)
        return ExportFile(path: path, fields: fieldPaths(object), content: content)
    }

    private static func fieldPaths(_ value: Any, prefix: String = "") -> [String] {
        guard let dictionary = value as? [String: Any] else { return [] }
        var paths: [String] = []
        for key in dictionary.keys.sorted() {
            let path = prefix.isEmpty ? key : "\(prefix).\(key)"
            paths.append(path)
            paths.append(contentsOf: fieldPaths(dictionary[key] as Any, prefix: path))
        }
        return paths
    }

    private static func encode<Value: Encodable>(_ value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    private static func jsonObject<Value: Encodable>(_ value: Value) throws -> Any {
        try JSONSerialization.jsonObject(with: encode(value))
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func allowedLogName(_ name: String) -> Bool {
        if name == DiagnosticsLogger.activeFilename { return true }
        let prefix = DiagnosticsLogger.activeFilename + "."
        guard name.hasPrefix(prefix),
              let index = Int(name.dropFirst(prefix.count)) else { return false }
        return (1...16).contains(index)
    }

    static func prepareDestination(_ url: URL) throws {
        guard url.path.hasPrefix("/"), !url.path.contains("\u{0}") else {
            throw DiagnosticExporterError.unsafeDestination
        }
        var status = stat()
        if lstat(url.path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFDIR else {
                throw DiagnosticExporterError.unsafeDestination
            }
            // The owner picked this directory; its permissions are theirs to set.
            // Only a directory this export creates is narrowed, and the export file
            // itself is written 0600 regardless.
            return
        }
        guard errno == ENOENT else { throw DiagnosticExporterError.unsafeDestination }
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        // A volume without POSIX permissions still accepts the export; the created
        // directory simply keeps whatever the volume grants.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: url.path
        )
    }

    private static func writeExclusive(_ data: Data, to url: URL) throws {
        let descriptor = Libc.open(
            url.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            0o600
        )
        guard descriptor >= 0 else { throw DiagnosticExporterError.exportFailed }
        var completed = false
        defer {
            Libc.close(descriptor)
            if !completed {
                _ = Libc.unlink(url.path)
            }
        }
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var written = 0
            while written < buffer.count {
                let result = Libc.write(
                    descriptor,
                    base.advanced(by: written),
                    buffer.count - written
                )
                if result < 0, errno == EINTR { continue }
                guard result > 0 else { throw DiagnosticExporterError.exportFailed }
                written += result
            }
        }
        guard fsync(descriptor) == 0 else { throw DiagnosticExporterError.exportFailed }
        completed = true
    }
}

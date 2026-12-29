#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

enum DiagnosticLogLevel: String, Sendable {
    case debug
    case info
    case warning
    case error
}

enum DiagnosticLogValue: Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
}

/// An error that can name its own cause in the journal without carrying anything
/// the journal must not hold. Diagnostics are exported, so a `localizedDescription`
/// — which may name a path or an argument — is not a safe reason.
protocol DiagnosticallyNameable {
    var diagnosticReason: String { get }
}

enum DiagnosticsLoggerError: Error, Equatable, Sendable {
    case unsafeLogsDirectory
    case writeFailed
}

final class DiagnosticsLogger: @unchecked Sendable {
    static let activeFilename = "saqlume.log"

    private let lock = NSLock()
    private let logsDirectory: URL
    private let maximumFileByteCount: Int
    private let retainedFileCount: Int
    private let now: () -> Date

    init(
        logsDirectory: URL,
        maximumFileByteCount: Int = 1_048_576,
        retainedFileCount: Int = 4,
        now: @escaping () -> Date = Date.init
    ) throws {
        self.logsDirectory = logsDirectory
        self.maximumFileByteCount = max(maximumFileByteCount, 128)
        self.retainedFileCount = min(max(retainedFileCount, 0), 16)
        self.now = now
        try Self.prepareDirectory(logsDirectory)
    }

    func log(
        level: DiagnosticLogLevel,
        event: String,
        fields: [String: DiagnosticLogValue] = [:]
    ) throws {
        try lock.withLock {
            var record: [String: Any] = [
                "timestamp": Self.timestamp(now()),
                "level": level.rawValue,
                "event": Self.safeEvent(event),
            ]
            for (key, value) in fields where Self.allowedFieldNames.contains(key) {
                if let sanitized = Self.sanitized(value, key: key) {
                    record[key] = sanitized
                }
            }
            var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            data.append(0x0A)
            let active = logsDirectory.appendingPathComponent(Self.activeFilename)
            if Self.fileSize(active) + data.count > maximumFileByteCount {
                try rotate()
            }
            try Self.append(data, to: active)
        }
    }

    func rotatedLogURLs() throws -> [URL] {
        try lock.withLock {
            let values = try FileManager.default.contentsOfDirectory(
                at: logsDirectory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            return values.filter { url in
                guard Self.logIndex(url.lastPathComponent) != nil,
                      let resources = try? url.resourceValues(forKeys: [
                          .isRegularFileKey, .isSymbolicLinkKey,
                      ]) else { return false }
                return resources.isRegularFile == true && resources.isSymbolicLink != true
            }.sorted {
                Self.logIndex($0.lastPathComponent)! < Self.logIndex($1.lastPathComponent)!
            }
        }
    }

    private func rotate() throws {
        guard retainedFileCount > 0 else {
            let active = logsDirectory.appendingPathComponent(Self.activeFilename)
            if FileManager.default.fileExists(atPath: active.path) {
                try FileManager.default.removeItem(at: active)
            }
            return
        }
        for index in stride(from: retainedFileCount, through: 1, by: -1) {
            let destination = logsDirectory.appendingPathComponent("\(Self.activeFilename).\(index)")
            let source = index == 1
                ? logsDirectory.appendingPathComponent(Self.activeFilename)
                : logsDirectory.appendingPathComponent("\(Self.activeFilename).\(index - 1)")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            if FileManager.default.fileExists(atPath: source.path) {
                try FileManager.default.moveItem(at: source, to: destination)
            }
        }
    }

    private static func prepareDirectory(_ url: URL) throws {
        var status = stat()
        if lstat(url.path, &status) == 0 {
            guard status.st_mode & S_IFMT == S_IFDIR else {
                throw DiagnosticsLoggerError.unsafeLogsDirectory
            }
        } else {
            guard errno == ENOENT else { throw DiagnosticsLoggerError.unsafeLogsDirectory }
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: url.path
        )
    }

    private static func append(_ data: Data, to url: URL) throws {
        var descriptor = Libc.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        if descriptor < 0, errno == ENOENT {
            // The directory is prepared once at start; if it disappears afterwards,
            // every later write fails silently and diagnostics stay empty for good.
            try prepareDirectory(url.deletingLastPathComponent())
            descriptor = Libc.open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
        }
        guard descriptor >= 0 else { throw DiagnosticsLoggerError.writeFailed }
        defer { Libc.close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG else {
            throw DiagnosticsLoggerError.writeFailed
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
                guard result > 0 else { throw DiagnosticsLoggerError.writeFailed }
                written += result
            }
        }
    }

    private static func fileSize(_ url: URL) -> Int {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.intValue
    }

    private static func logIndex(_ filename: String) -> Int? {
        if filename == activeFilename { return 0 }
        let prefix = activeFilename + "."
        guard filename.hasPrefix(prefix),
              let value = Int(filename.dropFirst(prefix.count)),
              (1...16).contains(value) else { return nil }
        return value
    }

    private static let allowedFieldNames: Set<String> = [
        "component", "stage", "operation", "status", "code", "count",
        "duration_ms", "cwd_basename", "vendor", "reason",
        "waited_ms", "held_ms", "answered",
        // Where a slow sampling cycle's time went: durations, nothing more.
        "host_ms", "pty_pool_ms", "processes_ms", "reconcile_ms", "system_processes_ms",
        // An orphan the helper stopped: which process, which window left it,
        // which signal. Numbers and a word; nothing the process was started with.
        "pid", "start_time", "window_pid", "signal",
        // A row whose section was forgotten: its id, a process's number and
        // start or a job's, and whether its conversation was known.
        "session_id", "knew_conversation", "rows",
        // A prompt macOS showed in the app's name: which permission, whether
        // the asker's session was found, whether the window heard. Never the
        // command that asked.
        "service", "in_session", "told",
        // The colours of sections whose folder was found by its hash, and of
        // those it was not: numbers.
        "named", "unnamed",
    ]

    private static func sanitized(_ value: DiagnosticLogValue, key: String) -> Any? {
        switch value {
        case let .bool(value):
            return value
        case let .number(value):
            return value.isFinite ? value : nil
        case let .string(value):
            guard !value.isEmpty,
                  value.utf8.count <= 128,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !value.contains("/") else { return nil }
            if key == "cwd_basename", value == "." || value == ".." { return nil }
            return value
        }
    }

    private static func safeEvent(_ value: String) -> String {
        guard !value.isEmpty,
              value.utf8.count <= 64,
              value.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else {
            return "invalid_event"
        }
        return value
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

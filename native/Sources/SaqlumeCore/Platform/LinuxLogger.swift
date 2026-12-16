#if !canImport(os)
import Foundation

/// `os.Logger` where there is no unified log: the same calls, the same privacy.
///
/// The helper's code logs through `Logger(subsystem:category:)` and its
/// `notice`, `info`, `error`, … with `\(value, privacy: .public)` in the
/// message, and that code must not change for Linux. This type takes the same
/// calls. Like `os.Logger`, it hides what was not marked public: a string or
/// an object is written `<private>`, a number or a `Bool` is written as it is
/// — otherwise a Linux journal would carry the paths and names macOS keeps
/// out of its log.
///
/// It writes nothing until a process opens the way: the helper does it in its
/// `main`, where its standard error goes to the journal. `saqlume-hook` and the
/// other tools must stay silent on their standard error, and they never open it.
public struct Logger: Sendable {
    let subsystem: String
    let category: String

    public init(subsystem: String, category: String) {
        self.subsystem = subsystem
        self.category = category
    }

    public func debug(_ message: LogMessage) { write("debug", message) }
    public func info(_ message: LogMessage) { write("info", message) }
    public func notice(_ message: LogMessage) { write("notice", message) }
    public func warning(_ message: LogMessage) { write("warning", message) }
    public func error(_ message: LogMessage) { write("error", message) }
    public func fault(_ message: LogMessage) { write("fault", message) }

    private func write(_ level: String, _ message: LogMessage) {
        guard LogOutput.isOpen else { return }
        LogOutput.write("[\(level)] \(subsystem):\(category) \(message.text)\n")
    }
}

/// Whether a value logged without a privacy word is shown, as `os.Logger` decides.
public enum LogPrivacy: Sendable {
    case auto
    case `public`
    case `private`
}

/// A message with `os.Logger`'s interpolation: `\(value, privacy: .public)`.
public struct LogMessage: ExpressibleByStringInterpolation, Sendable {
    public struct StringInterpolation: StringInterpolationProtocol {
        var text = ""

        public init(literalCapacity: Int, interpolationCount: Int) {
            text.reserveCapacity(literalCapacity)
        }

        public mutating func appendLiteral(_ literal: String) {
            text += literal
        }

        public mutating func appendInterpolation<Value>(_ value: Value, privacy: LogPrivacy = .auto) {
            switch privacy {
            case .public:
                text += "\(value)"
            case .private:
                text += "<private>"
            case .auto:
                // `os.Logger` shows scalars and hides the rest.
                if value is any BinaryInteger || value is any BinaryFloatingPoint || value is Bool {
                    text += "\(value)"
                } else {
                    text += "<private>"
                }
            }
        }
    }

    let text: String

    public init(stringLiteral value: String) {
        text = value
    }

    public init(stringInterpolation: StringInterpolation) {
        text = stringInterpolation.text
    }
}

/// Where `Logger` writes on a system without `os`: nowhere until opened.
public enum LogOutput {
    private static let state = NSLock()
    nonisolated(unsafe) private static var open = false

    /// Let `Logger` write to standard error; the helper's `main` calls it.
    public static func openStandardError() {
        state.lock()
        open = true
        state.unlock()
    }

    static var isOpen: Bool {
        state.lock()
        defer { state.unlock() }
        return open
    }

    static func write(_ line: String) {
        FileHandle.standardError.write(Data(line.utf8))
    }
}
#endif

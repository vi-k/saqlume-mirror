#if os(Linux)
import CSaqlumeLinux
#endif
import Foundation

/// Who answered on the helper's socket, and what (task 110): the pid the
/// kernel names at the other end of the connection, and the version the
/// helper said on `hello`.
struct HelperAnswer: Equatable, Sendable {
    let pid: Int32
    let version: String?
}

protocol HelperProbing: Sendable {
    /// The helper's answer at [socket], or nil when nothing answers.
    func ask(socket: URL) -> HelperAnswer?
}

struct LiveHelperProbe: HelperProbing {
    var patience: Duration = .seconds(3)

    func ask(socket: URL) -> HelperAnswer? {
        var line = UnixSocketHelperLine(socketURL: socket)
        line.client = "saqlume-helper-install"
        var pid: Int32 = 0
        guard let answer = try? line.askBlocking("hello", [:], patience: patience, connected: { descriptor in
            pid = Self.peer(descriptor)
        }) else { return nil }
        guard pid > 0 else { return nil }
        var version: String?
        if case let .object(payload) = answer, case let .string(said)? = payload["version"] { version = said }
        return HelperAnswer(pid: pid, version: version)
    }

    /// The process at the other end (`SO_PEERCRED`); 0 where unknown.
    private static func peer(_ descriptor: Int32) -> Int32 {
        #if os(Linux)
        var pid: Int32 = 0
        return saqlume_peer_credentials(descriptor, nil, &pid) == 0 ? pid : 0
        #else
        return 0
        #endif
    }
}

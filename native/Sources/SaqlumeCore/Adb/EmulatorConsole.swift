#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The console every Android emulator listens on beside adb: the port in its
/// serial, `emulator-5554`. `adb emu kill` speaks to it as this does.
struct EmulatorConsole: Sendable {
    enum Failure: Error, Equatable {
        case unreachable
        /// It asked for the token, and the token of this user did not do.
        case refused
    }

    let port: UInt16
    var token: @Sendable () -> String? = Self.ownToken
    var timeout: TimeInterval = 5

    /// The port of `emulator-<port>`.
    static func port(of serial: String) -> UInt16? {
        guard serial.hasPrefix("emulator-") else { return nil }
        return UInt16(serial.dropFirst("emulator-".count))
    }

    /// What the emulator writes for its user at its first start.
    static let ownToken: @Sendable () -> String? = {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".emulator_console_auth_token")
        return (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Tells the emulator to end, the way its own window does. The answer is
    /// its word that it will: the process goes on for the seconds it takes to
    /// save its state.
    func kill() throws {
        let descriptor = try open()
        defer { Libc.close(descriptor) }
        let greeting = try answer(on: descriptor)
        if greeting.contains("Authentication required"), let token = token(), !token.isEmpty {
            try say("auth \(token)", on: descriptor)
            guard try answer(on: descriptor).contains("OK") else { throw Failure.refused }
        }
        try say("kill", on: descriptor)
        // An emulator quick to end closes before it answers.
        if let said = try? answer(on: descriptor), said.contains("KO") { throw Failure.refused }
    }

    private func open() throws -> Int32 {
        let descriptor = Libc.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.unreachable }
        var limit = timeval(tv_sec: .init(timeout), tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, size)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, size)
        _ = Libc.keepFromSigPipe(descriptor)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            Libc.close(descriptor)
            throw Failure.unreachable
        }
        return descriptor
    }

    private func say(_ words: String, on descriptor: Int32) throws {
        let line = Array("\(words)\r\n".utf8)
        guard Libc.socketWrite(descriptor, line, line.count) == line.count else { throw Failure.unreachable }
    }

    /// Everything up to the line `OK` or `KO: …` the console ends an answer with.
    private func answer(on descriptor: Int32) throws -> String {
        var said = ""
        var buffer = [UInt8](repeating: 0, count: 1_024)
        while said.utf8.count < 16_384 {
            let count = Libc.recv(descriptor, &buffer, buffer.count, 0)
            guard count > 0 else { throw Failure.unreachable }
            said += String(decoding: buffer[..<count], as: UTF8.self)
            let lines = said.split(whereSeparator: \.isNewline)
            if said.last?.isNewline == true, let last = lines.last, last.hasPrefix("OK") || last.hasPrefix("KO") {
                return said
            }
        }
        throw Failure.unreachable
    }
}

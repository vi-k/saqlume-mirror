#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import Testing
@testable import SaqlumeCore

/// How a simulator and an emulator are turned off (task 606).
@Suite struct DeviceShutterTests {
    private let one = ProcessIdentity(pid: 7_700, startTime: 1, uid: 501)
    private struct Silent: Error {}

    @Test func theConsoleIsAskedAndTheProcessIsLeftToEnd() throws {
        var asked: [UInt16] = []
        var signalled: [ProcessIdentity] = []
        var looks = 0
        try DeviceShutter.shutEmulators(
            ports: [5554], processes: [one], kill: { asked.append($0) },
            running: { _ in looks += 1; return looks < 4 }, terminate: { signalled.append($0) }, pause: { _ in })
        #expect(asked == [5554])
        #expect(signalled == [])
        #expect(looks == 4)
    }

    @Test func oneWithNoConsoleIsSignalled() throws {
        for ports in [[], [5554]] as [[UInt16]] {
            var signalled: [ProcessIdentity] = []
            try DeviceShutter.shutEmulators(
                ports: ports, processes: [one], kill: { _ in throw Silent() }, running: { _ in signalled.isEmpty },
                terminate: { signalled.append($0) }, pause: { _ in })
            #expect(signalled == [one])
        }
    }

    @Test func oneThatDoesNotEndIsSaidSoAndNotKilled() {
        var waited = 0.0
        #expect(throws: DeviceShutter.Failure.stillRunning) {
            try DeviceShutter.shutEmulators(
                ports: [5554], processes: [one], kill: { _ in }, running: { _ in true }, terminate: { _ in },
                pause: { waited += $0 })
        }
        #expect(waited == DeviceShutter.patience)
    }

    @Test func theSerialNamesTheConsole() {
        #expect(EmulatorConsole.port(of: "emulator-5554") == 5554)
        #expect(EmulatorConsole.port(of: "R5CX61HDS1H") == nil)
        #expect(EmulatorConsole.port(of: "emulator-x") == nil)
    }

    /// The console's own words, off an emulator 36: it greets, asks for the
    /// token and ends after `kill`.
    @Test func theTokenIsSaidWhenItIsAskedFor() throws {
        let console = try ConsoleDouble(token: "secret")
        try EmulatorConsole(port: console.port, token: { "secret" }, timeout: 5).kill()
        #expect(console.said() == ["auth secret", "kill"])
    }

    @Test func aWrongTokenIsARefusal() throws {
        let console = try ConsoleDouble(token: "secret")
        #expect(throws: EmulatorConsole.Failure.refused) {
            try EmulatorConsole(port: console.port, token: { "old" }, timeout: 5).kill()
        }
        #expect(console.said() == ["auth old"])
    }

    @Test func nobodyListeningIsUnreachable() throws {
        #expect(throws: EmulatorConsole.Failure.unreachable) {
            try EmulatorConsole(port: 1, token: { nil }, timeout: 1).kill()
        }
    }
}

/// One conversation of an emulator's console on a port of its own.
private final class ConsoleDouble: @unchecked Sendable {
    let port: UInt16
    private let lock = NSLock()
    private var lines: [String] = []
    private let ended = DispatchSemaphore(value: 0)

    init(token: String) throws {
        let listener = Libc.socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 1) == 0
                    && getsockname(listener, $0, &length) == 0
            }
        }
        guard bound else { throw POSIXError(.EADDRNOTAVAIL) }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in
            let peer = accept(listener, nil, nil)
            Libc.close(listener)
            _ = Libc.keepFromSigPipe(peer)
            say("Android Console: Authentication required\r\nAndroid Console: type 'auth <auth_token>'\r\nOK\r\n", peer)
            var buffer = [UInt8](repeating: 0, count: 256)
            conversation: while true {
                let count = Libc.recv(peer, &buffer, buffer.count, 0)
                guard count > 0 else { break }
                for line in String(decoding: buffer[..<count], as: UTF8.self).split(whereSeparator: \.isNewline) {
                    lock.withLock { lines.append(String(line)) }
                    switch line {
                    case "auth \(token)": say("Android Console: type 'help'\r\nOK\r\n", peer)
                    case "kill":
                        say("OK: killing emulator, bye bye\r\n", peer)
                        break conversation
                    default: say("KO: authentication token does not match\r\n", peer)
                    }
                }
            }
            Libc.close(peer)
            ended.signal()
        }
    }

    private func say(_ words: String, _ peer: Int32) {
        let bytes = Array(words.utf8)
        Libc.socketWrite(peer, bytes, bytes.count)
    }

    func said() -> [String] {
        _ = ended.wait(timeout: .now() + 5)
        return lock.withLock { lines }
    }
}

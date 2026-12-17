#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// The helper is stopped by `launchd` with a signal, and everything it owes the
/// next run — a checkpointed database, a socket that is gone — depends on it
/// handling that signal rather than dying from it. Every other test drives the
/// runtime in process, where no signal is ever delivered.
final class HelperExecutableTests: XCTestCase {
    /// The helper has to answer for itself: it lives in `Contents/MacOS` of the
    /// application's bundle, so `Bundle.main` names the application and its
    /// executable is the application's binary, not this one. The question is
    /// which helper is running, so the answer comes from the running process.
    func testTheRunningExecutableCanSayWhenItWasBuilt() throws {
        let moment = try XCTUnwrap(
            runningExecutableBuildMoment(),
            "the running executable could not be read"
        )

        XCTAssertLessThanOrEqual(moment, Date(), "a build in the future is not a build")
    }

    /// Whether [helper] opened its socket within 20 s. Once under load it did
    /// not, and nothing said whether it had died or was still starting: the
    /// wait now ends when it exits, and the failure says how it ended and
    /// what it wrote to stderr.
    private func socketOpened(by helper: Process, at socket: URL, saying said: URL) -> Bool {
        let began = Date()
        while Date().timeIntervalSince(began) < 20, helper.isRunning,
              !FileManager.default.fileExists(atPath: socket.path) {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if FileManager.default.fileExists(atPath: socket.path) { return true }
        let ended = helper.isRunning ? "still running" : "exited \(helper.terminationStatus)"
        let stderr = (try? String(contentsOf: said, encoding: .utf8)) ?? ""
        XCTFail("""
            the helper never opened its socket in \(Int(Date().timeIntervalSince(began))) s, \
            \(ended), so this case proves nothing; its stderr ends:
            \(stderr.suffix(2000))
            """)
        return false
    }

    func testTheHelperStopsOnSIGTERMInsteadOfDyingFromIt() throws {
        let executable = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/debug/SaqlumeHelper")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))

        let home = try isolatedHome()
        let socket = testApplicationSupport(in: home).appendingPathComponent("Saqlume/run/helper.sock")
        // `sun_path` holds 104 bytes, so this case needs a short home to exist at all.
        try XCTSkipIf(socket.path.utf8.count >= 104, "no room for a socket path here")

        let helper = Process()
        helper.executableURL = executable
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        helper.environment = environment
        helper.standardOutput = FileHandle.nullDevice
        let said = home.appendingPathComponent("helper.stderr")
        FileManager.default.createFile(atPath: said.path, contents: nil)
        helper.standardError = try FileHandle(forWritingTo: said)
        try helper.run()
        // Waited on, not merely signalled: the teardown removes this case's home
        // right after, and a helper still writing its database leaves the
        // directory behind. Twenty-eight of them had collected in /private/tmp.
        defer {
            if helper.isRunning {
                helper.terminate()
                helper.waitUntilExit()
            }
        }

        guard socketOpened(by: helper, at: socket, saying: said) else { return }

        kill(helper.processIdentifier, SIGTERM)
        helper.waitUntilExit()

        XCTAssertEqual(
            helper.terminationReason, .exit,
            "the helper died from the signal instead of acting on it"
        )
        XCTAssertEqual(helper.terminationStatus, 0)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: socket.path),
            "a socket left behind is read by the app as a helper still running"
        )
    }

    /// A client that asks and then leaves before the answer is written used to take
    /// the helper with it. The write raised `SIGPIPE`, nothing had asked the process
    /// to ignore it, and the default disposition for that signal is death. The
    /// dashboard reconnects exactly that way, so on the owner's machine the helper
    /// died about once a second and `launchd` respawned it into the same end.
    func testTheHelperOutlivesAClientThatLeavesBeforeItsAnswer() throws {
        let executable = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/debug/SaqlumeHelper")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))

        let home = try isolatedHome()
        let socket = testApplicationSupport(in: home).appendingPathComponent("Saqlume/run/helper.sock")
        try XCTSkipIf(socket.path.utf8.count >= 104, "no room for a socket path here")

        let helper = Process()
        helper.executableURL = executable
        var environment = ProcessInfo.processInfo.environment
        pointHome(of: &environment, at: home)
        helper.environment = environment
        helper.standardOutput = FileHandle.nullDevice
        let said = home.appendingPathComponent("helper.stderr")
        FileManager.default.createFile(atPath: said.path, contents: nil)
        helper.standardError = try FileHandle(forWritingTo: said)
        try helper.run()
        // Waited on, not merely signalled: the teardown removes this case's home
        // right after, and a helper still writing its database leaves the
        // directory behind. Twenty-eight of them had collected in /private/tmp.
        defer {
            if helper.isRunning {
                helper.terminate()
                helper.waitUntilExit()
            }
        }

        guard socketOpened(by: helper, at: socket, saying: said) else { return }

        let hello = Data(
            """
            {"protocol_version":1,"request_id":"gone","type":"hello",\
            "payload":{"client":"test","client_version":"0.1.0"}}

            """.utf8
        )
        let deserter = try connectedDescriptor(to: socket.path)
        _ = hello.withUnsafeBytes { Libc.write(deserter, $0.baseAddress, $0.count) }
        // Discarding the socket rather than closing it politely is what the app's
        // reconnect looks like from here: the answer is written into a peer that is
        // already gone.
        var immediate = linger(l_onoff: 1, l_linger: 0)
        _ = setsockopt(
            deserter,
            SOL_SOCKET,
            SO_LINGER,
            &immediate,
            socklen_t(MemoryLayout<linger>.size)
        )
        Libc.close(deserter)

        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(
            helper.isRunning,
            "one client that walked away killed the helper"
        )

        let answer = try firstLine(from: socket.path, sending: hello)
        XCTAssertTrue(
            answer.contains("\"type\":\"hello\""),
            "the helper survived but stopped answering: \(answer)"
        )
    }

    private func isolatedHome() throws -> URL {
        let home = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("sq-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }
}

private func connectedDescriptor(to path: String) throws -> Int32 {
    let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw currentPOSIXError() }
    var address = try socketAddress(path: path)
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Libc.connect(descriptor, $0, socketAddressLength(path: path))
        }
    }
    guard result == 0 else {
        let failure = currentPOSIXError()
        Libc.close(descriptor)
        throw failure
    }
    return descriptor
}

private func firstLine(from path: String, sending request: Data) throws -> String {
    let descriptor = try connectedDescriptor(to: path)
    defer { Libc.close(descriptor) }
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    _ = setsockopt(
        descriptor,
        SOL_SOCKET,
        SO_RCVTIMEO,
        &timeout,
        socklen_t(MemoryLayout<timeval>.size)
    )
    _ = request.withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
    var buffer = [UInt8](repeating: 0, count: 8_192)
    let count = buffer.withUnsafeMutableBytes {
        Libc.read(descriptor, $0.baseAddress, $0.count)
    }
    guard count > 0 else { return "" }
    return String(decoding: buffer.prefix(count), as: UTF8.self)
}

private func socketAddress(path: String) throws -> sockaddr_un {
    guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
        throw POSIXError(.ENAMETOOLONG)
    }
    var address = sockaddr_un()
    address.sun_len = UInt8(socketAddressLength(path: path))
    address.sun_family = sa_family_t(AF_UNIX)
    let pathCapacity = MemoryLayout.size(ofValue: address.sun_path)
    path.withCString { pathPointer in
        withUnsafeMutablePointer(to: &address.sun_path) { sunPath in
            sunPath.withMemoryRebound(to: CChar.self, capacity: pathCapacity) {
                _ = strlcpy($0, pathPointer, pathCapacity)
            }
        }
    }
    return address
}

private func socketAddressLength(path: String) -> socklen_t {
    socklen_t(MemoryLayout.offset(of: \sockaddr_un.sun_path)! + path.utf8.count + 1)
}

private func currentPOSIXError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

import Foundation
import XCTest
@testable import SaqlumeCore

/// The protocol as the live server on this machine speaks it, measured
/// 2026-09-21: one host service per connection, `host:transport:` answered by a
/// bare `OKAY` with no length behind it, and a refused socket where a server
/// simply is not running.
final class AdbHostConversationTests: XCTestCase {
    func testHostServiceReadsTheLengthPrefixedAnswer() throws {
        let server = try AdbServerDouble(answers: [.host("0029")])
        defer { server.stop() }
        let conversation = AdbHostConversation(port: server.port, deadline: 1)

        let answer = try conversation.hostService("host:version")

        XCTAssertEqual(answer, "0029")
        XCTAssertEqual(server.requests, [["host:version"]])
    }

    func testNothingListeningIsSaidAsNoServer() throws {
        let server = try AdbServerDouble(answers: [])
        let port = server.port
        server.stop()
        let conversation = AdbHostConversation(port: port, deadline: 1)

        XCTAssertThrowsError(try conversation.hostService("host:version")) { failure in
            XCTAssertEqual(failure as? AdbConversationFailure, .noServer)
        }
    }

    /// Reading a length after the transport is the mistake that cost a timeout
    /// while the design was being measured: the four bytes never come, because
    /// what follows is the device's own answer.
    func testDeviceServiceDoesNotReadALengthAfterTheTransport() throws {
        let server = try AdbServerDouble(answers: [.transportThenStream("5555\n")])
        defer { server.stop() }
        let conversation = AdbHostConversation(port: server.port, deadline: 1)

        let answer = try conversation.deviceService(
            "shell:getprop service.adb.tcp.port",
            onTransport: "RZCX61HDS1H"
        )

        XCTAssertEqual(answer, "5555")
        XCTAssertEqual(server.requests, [[
            "host:transport:RZCX61HDS1H",
            "shell:getprop service.adb.tcp.port",
        ]])
    }

    func testAnswerSlowerThanTheDeadlineIsCutOff() throws {
        let server = try AdbServerDouble(answers: [.silence])
        defer { server.stop() }
        let conversation = AdbHostConversation(port: server.port, deadline: 0.2)

        let started = Date()
        XCTAssertThrowsError(try conversation.hostService("host:version")) { failure in
            XCTAssertEqual(failure as? AdbConversationFailure, .deadlineExceeded)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    /// The server took the service and then said nothing: that silence is not
    /// the server's, and the caller has to be able to tell it from one that is.
    func testSilenceAfterTheServerTookTheServiceIsItsOwnFailure() throws {
        let server = try AdbServerDouble(answers: [.okayThenSilence])
        defer { server.stop() }
        let conversation = AdbHostConversation(port: server.port, deadline: 0.2)

        XCTAssertThrowsError(try conversation.hostService("host:connect:192.0.2.1:5555")) {
            XCTAssertEqual($0 as? AdbConversationFailure, .answerOverdue)
        }
    }

    func testServerRefusalCarriesItsOwnWords() throws {
        let server = try AdbServerDouble(answers: [.fail("device 'nope' not found")])
        defer { server.stop() }
        let conversation = AdbHostConversation(port: server.port, deadline: 1)

        XCTAssertThrowsError(try conversation.hostService("host:transport:nope")) { failure in
            XCTAssertEqual(
                failure as? AdbConversationFailure,
                .rejected("device 'nope' not found")
            )
        }
    }
}

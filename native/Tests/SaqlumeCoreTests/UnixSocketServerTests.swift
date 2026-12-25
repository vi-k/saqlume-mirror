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

final class UnixSocketServerTests: XCTestCase {
    func testHelloUsesPrivateSocketAndAcceptsCurrentUID() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        XCTAssertEqual(try fixture.permissionsOfSocket(), 0o600)

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"hello-1","type":"hello","payload":{}}"#,
            to: client
        )

        let line = try readLine(from: client)
        let response = try ProtocolCodec.decodeResponse(Data(line.utf8))
        XCTAssertEqual(response.requestID, "hello-1")
        XCTAssertEqual(response.type, "hello")
        XCTAssertEqual(
            response.payload,
            ["protocol_version": .number(Double(SaqlumeCore.protocolVersion))]
        )
        XCTAssertTrue(
            line.contains(#""payload":{"protocol_version":1}"#),
            "the handshake must state the version as an integer: \(line)"
        )
    }

    /// A connection waiting for its peer's next line holds no thread of the
    /// cooperative pool. Each used to sit in a blocking `read` on one, and on
    /// 2026-11-06 fourteen peers that had asked and were waiting took all
    /// fourteen: nothing in the helper ran, the cycle and the window's
    /// snapshot included, until they gave up a minute later.
    func testPeersWaitingQuietlyLeaveThePoolFree() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        var quiet: [Int32] = []
        defer { quiet.forEach { Libc.close($0) } }
        for index in 0..<(ProcessInfo.processInfo.activeProcessorCount + 2) {
            let client = try fixture.connect()
            quiet.append(client)
            try writeLine(
                #"{"protocol_version":1,"request_id":"quiet-\#(index)","type":"hello","payload":{}}"#,
                to: client
            )
            XCTAssertTrue(try readLine(from: client, within: 3).contains("quiet-\(index)"))
        }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"last","type":"hello","payload":{}}"#,
            to: client
        )
        XCTAssertTrue(try readLine(from: client, within: 3).contains("last"))
    }

    /// An answer its peer does not read holds no thread of the pool either.
    /// The write sat in a blocking `write` until the socket's buffer took the
    /// rest, so as many peers as there are cores that asked for something long
    /// and stopped reading — a window on a debugger's breakpoint, a hung agent
    /// — stopped the helper as the readers did on 2026-11-06. Each long answer
    /// still arrives whole once its peer reads it.
    func testPeersThatStopReadingLeaveThePoolFree() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: LongAnswerSocketRuntimeHandler())
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        var stalled: [Int32] = []
        defer { stalled.forEach { Libc.close($0) } }
        for index in 0..<(ProcessInfo.processInfo.activeProcessorCount + 2) {
            let client = try fixture.connect()
            stalled.append(client)
            try writeLine(
                #"{"protocol_version":1,"request_id":"long-\#(index)","type":"remove_integrations","payload":{}}"#,
                to: client
            )
        }
        try await Task.sleep(for: .milliseconds(300))

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"last","type":"hello","payload":{}}"#,
            to: client
        )
        XCTAssertTrue(try readLine(from: client, within: 3).contains("last"))

        let long = try ProtocolCodec.decodeResponse(Data(try readLine(from: stalled[0], within: 3).utf8))
        XCTAssertEqual(long.requestID, "long-0")
        XCTAssertEqual(long.payload?["text"], .string(LongAnswerSocketRuntimeHandler.text))
    }

    /// A long answer reaches a peer whose receive buffer is smaller than the
    /// send low-water mark, 2048 bytes by default: the room such a peer
    /// makes never reaches the mark, and a write waiting for the mark waited
    /// for ever. Found live on 2026-11-18 with a probe of 1024 bytes.
    func testALongAnswerReachesAPeerWithATinyReceiveBuffer() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: LongAnswerSocketRuntimeHandler())
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        var small: Int32 = 1_024
        setsockopt(client, SOL_SOCKET, SO_RCVBUF, &small, socklen_t(MemoryLayout<Int32>.size))
        var patience = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        try writeLine(
            #"{"protocol_version":1,"request_id":"long","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        try await Task.sleep(for: .milliseconds(300))

        let long = try ProtocolCodec.decodeResponse(Data(try readLine(from: client, within: 3).utf8))
        XCTAssertEqual(long.payload?["text"], .string(LongAnswerSocketRuntimeHandler.text))
    }

    /// A stop is not held by an answer nobody reads: the write waiting for
    /// room gives up when the stop cuts its connection.
    func testAStopIsNotHeldByAnAnswerNobodyReads() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: LongAnswerSocketRuntimeHandler()),
            lifecycleHooks: UnixSocketServerLifecycleHooks(),
            drainTimeout: 0.2,
            cancellationTimeout: 2
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"long","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        try await Task.sleep(for: .milliseconds(200))

        let started = ContinuousClock.now
        try await server.stop()

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.paths.socketURL.path))
    }

    /// Peers that connect in one breath all get in: a hook from every session
    /// at once is forty connections, and a refused one loses its event.
    func testFortyPeersConnectingAtOnceAreAllAnswered() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        var peers: [Int32] = []
        defer { peers.forEach { Libc.close($0) } }
        for _ in 0..<40 { peers.append(try fixture.connect()) }
        for (index, peer) in peers.enumerated() {
            try writeLine(
                #"{"protocol_version":1,"request_id":"burst-\#(index)","type":"hello","payload":{}}"#,
                to: peer
            )
        }
        for (index, peer) in peers.enumerated() {
            XCTAssertTrue(try readLine(from: peer, within: 3).contains("burst-\(index)"))
        }
    }

    func testAcceptTreatsResourceExhaustionAsRecoverableAndOnlyBadStateAsFatal() {
        XCTAssertEqual(UnixSocketServer.acceptFailure(for: EAGAIN), .wait)
        for code in [EINTR, ECONNABORTED] {
            XCTAssertEqual(UnixSocketServer.acceptFailure(for: code), .retry, "errno \(code)")
        }
        for code in [EMFILE, ENFILE, ENOBUFS, ENOMEM] {
            XCTAssertEqual(UnixSocketServer.acceptFailure(for: code), .backOff, "errno \(code)")
        }
        for code in [EBADF, EINVAL, ENOTSOCK, EOPNOTSUPP] {
            XCTAssertEqual(UnixSocketServer.acceptFailure(for: code), .fatal, "errno \(code)")
        }
    }

    func testDrainTimeoutStillRemovesTheSocketAndReleasesTheLock() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        // A route held inside the handler keeps a client active for the whole drain.
        // Without it the peer can finish before the wait even starts, and then there
        // is nothing to time out: the test passed alone and failed under load.
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            lifecycleHooks: UnixSocketServerLifecycleHooks(),
            drainTimeout: 0.05,
            cancellationTimeout: 0.05
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"remove-1","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()

        var stopFailed = false
        do {
            try await server.stop()
        } catch {
            stopFailed = true
        }
        XCTAssertTrue(stopFailed, "a drain that never finishes must report the timeout")

        await route.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.paths.socketURL.path))
        let second = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter()
        )
        try await second.start()
        try await second.stop()
    }

    /// A route answered outside the line — an agent's capture may wait two
    /// minutes for the owner — is cancelled with its connection when the
    /// drain runs out, so the helper stops in its own time rather than
    /// throwing `drainTimedOut` while the route waits on.
    func testAStopCancelsARouteWaitingOutsideTheLine() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = CancellableSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            lifecycleHooks: UnixSocketServerLifecycleHooks(),
            drainTimeout: 0.05,
            cancellationTimeout: 2
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-1","type":"describe_adb","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()

        try await server.stop()

        let cancelled = await route.wasCancelled()
        XCTAssertTrue(cancelled, "the route must hear that its connection is gone")
    }

    func testRejectsPeerWhoseUIDDoesNotMatchTheHelper() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let credentials = PeerCredentials(uid: { _ in getuid() &+ 1 })
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(),
            peerCredentials: credentials
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        // The server hangs up on this peer as soon as it has read its
        // credentials, and that can happen before this line leaves the client:
        // a write into a socket already closed at the other end fails with
        // ENOTCONN. Both orders are the behaviour under test — nothing is
        // answered and the connection ends — so a refused write is not a
        // failure here, while the assertion below still has to hold.
        try? writeLine(
            #"{"protocol_version":1,"request_id":"hello-1","type":"hello","payload":{}}"#,
            to: client
        )

        XCTAssertEqual(try readUntilEOF(from: client), Data())
    }

    /// A later route has to know which process called to map it to an agent
    /// session, and the socket is the only place that knows.
    func testTheCallerIdentityReachesTheRoute() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = ContextRecordingSocketHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            peerCredentials: PeerCredentials(
                uid: { _ in getuid() },
                peer: { _ in PeerToken(pid: 4242, version: 7) },
                identity: { pid in ProcessIdentity(pid: pid, startTime: 123_456, uid: 502) },
                version: { _ in 7 }
            )
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-1","type":"describe_adb","payload":{}}"#,
            to: client
        )

        let response = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(response.requestID, "adb-1")
        XCTAssertNil(response.error)
        let seen = await route.contexts()
        XCTAssertEqual(
            seen.map(\.callerIdentity),
            [ProcessIdentity(pid: 4242, startTime: 123_456, uid: 502)]
        )
    }

    /// The two cases around this one fake the reader; this is the one that
    /// ships. The client here is this very process, so the kernel must name it.
    func testTheSystemReaderNamesTheProcessOnTheOtherEnd() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = ContextRecordingSocketHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route)
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-3","type":"describe_adb","payload":{}}"#,
            to: client
        )

        _ = try readLine(from: client)
        let seen = await route.contexts()
        let own = try XCTUnwrap(
            try SystemServices.libprocSystem().processMetadata(pid: getpid())?.identity
        )
        XCTAssertEqual(seen.map(\.callerIdentity), [own])
    }

    /// Reading the pid is an extra, not a gate: a peer the kernel cannot name
    /// is still the helper's own user, and its request is still answered.
    func testAPeerWhosePidCannotBeReadStillGetsAnswered() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = ContextRecordingSocketHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            peerCredentials: PeerCredentials(
                uid: { _ in getuid() },
                peer: { _ in throw POSIXError(.ESRCH) }
            )
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-2","type":"describe_adb","payload":{}}"#,
            to: client
        )

        let response = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(response.requestID, "adb-2")
        XCTAssertNil(response.error)
        let seen = await route.contexts()
        // No one's, and not the helper's own: the owner's locks stay shut to it.
        // Each request carries its connection's number; that aside, nobody.
        XCTAssertEqual(seen.map { $0.on(connection: 0) }, [RequestContext.unknown.on(connection: 0)])
    }

    /// A pid with no start time to go with it names nobody: the request is still
    /// answered, and the route is told there is no caller to look up.
    func testAPeerWhoseStartTimeCannotBeReadHasNoIdentity() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = ContextRecordingSocketHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            peerCredentials: PeerCredentials(
                uid: { _ in getuid() },
                peer: { _ in PeerToken(pid: 4242, version: 7) },
                identity: { _ in throw POSIXError(.ESRCH) },
                version: { _ in 7 }
            )
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-4","type":"describe_adb","payload":{}}"#,
            to: client
        )

        let response = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertNil(response.error)
        let seen = await route.contexts()
        // No one's, and not the helper's own: the owner's locks stay shut to it.
        // Each request carries its connection's number; that aside, nobody.
        XCTAssertEqual(seen.map { $0.on(connection: 0) }, [RequestContext.unknown.on(connection: 0)])
    }

    /// The pid is read with the connection, the start time a moment later. If
    /// the process that connected ended in that moment and its pid went to
    /// another, the start time is the other's: the version the kernel keeps
    /// for every pid tells them apart, and such a caller names nobody.
    func testAPidThatPassedToAnotherProcessNamesNobody() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = ContextRecordingSocketHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            peerCredentials: PeerCredentials(
                uid: { _ in getuid() },
                peer: { _ in PeerToken(pid: 4242, version: 7) },
                identity: { pid in ProcessIdentity(pid: pid, startTime: 999_999, uid: 502) },
                version: { _ in 8 }
            )
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"adb-5","type":"describe_adb","payload":{}}"#,
            to: client
        )

        let response = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertNil(response.error)
        let seen = await route.contexts()
        // Each request carries its connection's number; that aside, nobody.
        XCTAssertEqual(seen.map { $0.on(connection: 0) }, [RequestContext.unknown.on(connection: 0)])
    }

    func testRemovesRefusedStaleSocketBeforeBinding() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let staleDescriptor = try fixture.bindSocket()
        Libc.close(staleDescriptor)

        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        XCTAssertEqual(Libc.close(client), 0)
    }

    func testStaleCleanupDoesNotUnlinkAReplacementCreatedAfterRefusal() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let staleDescriptor = try fixture.bindSocket()
        Libc.close(staleDescriptor)
        let replacement = DescriptorHolder()
        defer { replacement.close() }
        let hooks = UnixSocketServerLifecycleHooks(
            afterStaleProbeBeforeRemoval: {
                // Moved aside, not removed: ext4 would give its number to
                // the next socket.
                try FileManager.default.moveItem(
                    at: fixture.paths.socketURL,
                    to: fixture.paths.socketURL.appendingPathExtension("stale"))
                let descriptor = try fixture.bindSocket()
                guard Libc.listen(descriptor, 1) == 0 else {
                    Libc.close(descriptor)
                    throw currentPOSIXError()
                }
                replacement.store(descriptor)
            }
        )
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(),
            lifecycleHooks: hooks
        )

        do {
            try await server.start()
            XCTFail("Expected the replacement socket to abort startup")
        } catch {
            XCTAssertEqual(error as? UnixSocketServerError, .socketAlreadyActive)
        }

        let client = try fixture.connect()
        XCTAssertEqual(Libc.close(client), 0)

        replacement.close()
        let successor = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter()
        )
        try await successor.start()
        try await successor.stop()
    }

    func testLifecycleLockPreventsConcurrentOwnershipAndReleasesOnStop() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let first = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await first.start()
        try FileManager.default.removeItem(at: fixture.paths.socketURL)

        let second = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        do {
            try await second.start()
            try await second.stop()
            XCTFail("Expected the lifecycle lock to reject concurrent ownership")
        } catch {
            XCTAssertEqual(error as? UnixSocketServerError, .socketAlreadyActive)
        }

        try await first.stop()
        let successor = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await successor.start()
        try await successor.stop()
    }

    func testLifecycleLockReleasesWhenServerIsDeinitialized() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        var server: UnixSocketServer? = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter()
        )
        try await server?.start()
        try FileManager.default.removeItem(at: fixture.paths.socketURL)
        // `weak var`, not `weak let`: the package declares swift-tools-version 6.0
        // and binding a weak reference with `let` only became legal in 6.2. The
        // toolchain here accepted it and the one on the runner did not.
        weak var releasedServer = server

        server = nil

        XCTAssertNil(releasedServer)
        let successor = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter()
        )
        try await successor.start()
        try await successor.stop()
    }

    func testDoesNotRemoveAnActiveSocket() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let activeDescriptor = try fixture.bindSocket()
        XCTAssertEqual(Libc.listen(activeDescriptor, 1), 0)
        defer { Libc.close(activeDescriptor) }

        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        do {
            try await server.start()
            XCTFail("Expected an active socket error")
        } catch {
            XCTAssertEqual(error as? UnixSocketServerError, .socketAlreadyActive)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.paths.socketURL.path))
    }

    func testClosesPeerWhenIncompleteLineExceedsOneMiB() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeBytes(Data(repeating: 0x20, count: 1_048_577), to: client)

        XCTAssertEqual(try readUntilEOF(from: client), Data())
    }

    func testFramerSignalsAnExtraByteWithoutBufferingPastOneMiB() throws {
        var framer = BoundedJSONLFramer(maximumLineByteCount: 1_048_576)
        for _ in 0..<1_048_576 {
            XCTAssertNil(try framer.append(0x20))
        }

        XCTAssertThrowsError(try framer.append(0x20)) { error in
            XCTAssertEqual(error as? JSONLFramingError, .lineTooLong)
        }
        XCTAssertEqual(framer.bufferedByteCount, 1_048_576)
    }

    func testRoutesSnapshotAndPublishesSubscribedEventsWithNullRequestID() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let initialSnapshot = try makeSnapshot(cpuPercent: MachineCPUShare(percent: 12.5))
        let router = RequestRouter(snapshot: initialSnapshot)
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: router)
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"snapshot-1","type":"get_snapshot","payload":{}}"#,
            to: client
        )
        let snapshotResponse = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(snapshotResponse.requestID, "snapshot-1")
        XCTAssertEqual(snapshotResponse.type, "snapshot")
        XCTAssertEqual(try Snapshot(payload: XCTUnwrap(snapshotResponse.payload)), initialSnapshot)

        try writeLine(
            #"{"protocol_version":1,"request_id":"subscribe-1","type":"subscribe_snapshots","payload":{}}"#,
            to: client
        )
        let subscriptionResponse = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(subscriptionResponse.requestID, "subscribe-1")
        XCTAssertEqual(subscriptionResponse.type, "subscribed")

        let updatedSnapshot = try makeSnapshot(cpuPercent: MachineCPUShare(percent: 88.0))
        await router.updateSnapshot(updatedSnapshot)
        let eventLine = try readLine(from: client)
        let event = try ProtocolCodec.decodeEvent(Data(eventLine.utf8))
        XCTAssertNil(event.requestID)
        XCTAssertEqual(event.type, "snapshot")
        XCTAssertEqual(try Snapshot(payload: event.payload), updatedSnapshot)
        XCTAssertTrue(eventLine.contains(#""request_id":null"#))
    }

    /// A snapshot may stand in for the one before it, and the snapshot stream
    /// keeps only the newest for that reason. A call to the window may not: an
    /// agent waits on each of them, and one coalesced away is an agent told
    /// «timed out» by a window that was there all along. So the calls ride a
    /// stream of their own, and this sends several and a snapshot behind them
    /// without reading in between.
    func testAnAppCallSurvivesTheSnapshotThatFollowsIt() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let router = RequestRouter(snapshot: try makeSnapshot(cpuPercent: MachineCPUShare(percent: 12.5)))
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: router)
        try await server.start()
        defer { Task { try? await server.stop() } }
        let call: (String) throws -> ServerEventEnvelope = { callID in
            try ServerEventEnvelope(type: "app_call", payload: [
                "call_id": .string(callID),
                "name": .string("describe_app"),
                "arguments": .object([:]),
            ])
        }
        let unheard = await router.publishAppCall(try call("before-anyone"))
        XCTAssertEqual(unheard, 0, "no window is subscribed yet")

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"subscribe-1","type":"subscribe_snapshots","payload":{}}"#,
            to: client
        )
        let subscribed = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(subscribed.type, "subscribed")

        let sent = (1...5).map { "call-\($0)" }
        for callID in sent {
            let reached = await router.publishAppCall(try call(callID))
            XCTAssertEqual(reached, 1)
        }
        let updated = try makeSnapshot(cpuPercent: MachineCPUShare(percent: 88.0))
        await router.updateSnapshot(updated)

        var calls: [String] = []
        var snapshots: [Snapshot] = []
        while calls.count < sent.count || snapshots.isEmpty {
            let event = try ProtocolCodec.decodeEvent(
                Data(try readLine(from: client, within: 2).utf8)
            )
            switch event.type {
            case "app_call":
                guard case let .string(callID)? = event.payload["call_id"] else {
                    return XCTFail("a call without its id: \(event)")
                }
                calls.append(callID)
            case "snapshot":
                snapshots.append(try Snapshot(payload: event.payload))
            default:
                XCTFail("unexpected event \(event.type)")
            }
        }
        XCTAssertEqual(calls, sent)
        XCTAssertEqual(snapshots.last, updated)
    }

    func testIncompatibleSubscriptionReturnsOneCorrelatedErrorAndNoEvents() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let router = RequestRouter(snapshot: try makeSnapshot(cpuPercent: MachineCPUShare(percent: 12.5)))
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: router)
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":2,"request_id":"subscribe-bad","type":"subscribe_snapshots","payload":{}}"#,
            to: client
        )

        let response = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(response.requestID, "subscribe-bad")
        XCTAssertEqual(response.error?.code, "incompatible_protocol")
        XCTAssertEqual(
            response.error?.message,
            "The Saqlume helper speaks protocol version 1, the caller speaks version 2"
        )
        await router.updateSnapshot(try makeSnapshot(cpuPercent: MachineCPUShare(percent: 99.0)))
        try assertNoDataAvailable(from: client)
    }

    func testMalformedJSONClosesPeerWithoutAResponse() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(#"{"protocol_version":1"#, to: client)

        XCTAssertEqual(try readUntilEOF(from: client), Data())
    }

    func testStopClosesAcceptedPeers() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()

        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"hello-1","type":"hello","payload":{}}"#,
            to: client
        )
        _ = try readLine(from: client)

        try await server.stop()

        XCTAssertEqual(try readUntilEOF(from: client), Data())
    }

    /// A question to adb or `usbmuxd` waits on a foreign daemon — up to twelve
    /// seconds for `host:connect` — and the panel asks everything else over the
    /// same socket. On 2026-09-24 a press held five of the panel's questions
    /// behind it for the whole twelve seconds. So those routes leave the line,
    /// and what was asked after them is answered while they wait.
    func testARouteToAForeignDaemonDoesNotHoldTheLine() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }

        try writeLine(
            #"{"protocol_version":1,"request_id":"press","type":"connect_device_at_address","payload":{"address":"192.168.15.157:5555"}}"#,
            to: client
        )
        await route.waitUntilEntered()
        try writeLine(#"{"protocol_version":1,"request_id":"after","type":"hello","payload":{}}"#, to: client)

        // Bounded, so a line that is held fails the case rather than hanging it.
        let whileWaiting = try? readLine(from: client, within: 2)
        await route.release()
        XCTAssertEqual(
            whileWaiting?.contains(#""request_id":"after""#),
            true,
            "hello waited behind the press"
        )
        if whileWaiting != nil {
            XCTAssertTrue(try readLine(from: client).contains(#""request_id":"press""#))
        }
        try await server.stop()
    }

    /// Everything else keeps its place in the line: a change to settings and the
    /// question after it are answered in the order they were asked.
    func testAnOrdinaryRouteStillHoldsTheLine() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }

        try writeLine(
            #"{"protocol_version":1,"request_id":"remove-1","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()
        try writeLine(#"{"protocol_version":1,"request_id":"after","type":"hello","payload":{}}"#, to: client)
        try await Task.sleep(for: .milliseconds(100))
        try assertNoDataAvailable(from: client)

        await route.release()
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"remove-1""#))
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"after""#))
        try await server.stop()
    }

    /// A route that holds the line past the threshold is named afterwards, with
    /// how long it took: on 2026-10-20 the window's line stood for half a minute
    /// and the journal, which keeps only refusals, could not say behind what.
    /// The quick question after it is not named.
    func testARouteThatHoldsTheLineTooLongIsNoted() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            slowRouteThreshold: .milliseconds(50)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }

        try writeLine(
            #"{"protocol_version":1,"request_id":"remove-1","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()
        try await Task.sleep(for: .milliseconds(150))
        await route.release()
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"remove-1""#))
        try writeLine(#"{"protocol_version":1,"request_id":"after","type":"hello","payload":{}}"#, to: client)
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"after""#))

        let noted = await route.notedWithin(seconds: 2)
        XCTAssertEqual(noted.map(\.type), ["remove_integrations"])
        XCTAssertEqual(noted.first?.outOfLine, false)
        XCTAssertGreaterThanOrEqual(noted.first?.took ?? .zero, .milliseconds(150))
        try await Task.sleep(for: .milliseconds(100))
        let afterHello = await route.notedSlowRoutes()
        XCTAssertEqual(afterHello.map(\.type), ["remove_integrations"])
        try await server.stop()
    }

    /// A route that left the line is named the same way, and says so: a
    /// capture waiting for the owner is slow on purpose and holds nobody.
    func testASlowRouteThatLeftTheLineIsNotedAsSuch() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            slowRouteThreshold: .milliseconds(50)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }

        try writeLine(
            #"{"protocol_version":1,"request_id":"list","type":"describe_adb","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()
        try await Task.sleep(for: .milliseconds(150))
        await route.release()
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"list""#))

        let noted = await route.notedWithin(seconds: 2)
        XCTAssertEqual(noted.map(\.type), ["describe_adb"])
        XCTAssertEqual(noted.first?.outOfLine, true)
        try await server.stop()
    }

    /// A slow route says how much of its time went before its handler began:
    /// the queue of the daemon's actor, which a sampling cycle holds. On
    /// 2026-10-27 the window's `set_owner_terminal` stood behind such cycles
    /// and the journal could not say so.
    func testASlowRouteSaysHowLongItWaitedForItsHandler() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = QueuedSocketRuntimeHandler(queue: .milliseconds(150))
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            slowRouteThreshold: .milliseconds(50)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }

        try writeLine(
            #"{"protocol_version":1,"request_id":"tty","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        XCTAssertTrue(try readLine(from: client).contains(#""request_id":"tty""#))

        let noted = await route.notedWithin(seconds: 2)
        XCTAssertEqual(noted.map(\.type), ["remove_integrations"])
        XCTAssertGreaterThanOrEqual(noted.first?.waited ?? .zero, .milliseconds(150))
        XCTAssertEqual(noted.first?.answered, true)
        try await server.stop()
    }

    /// A route whose answer finds the window gone is noted too, and says it
    /// reached nobody: that is the route the window gave up on, and until
    /// 2026-10-30 only a written answer was named.
    func testASlowRouteTheWindowLeftIsNotedUnanswered() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            slowRouteThreshold: .milliseconds(50)
        )
        try await server.start()
        let client = try fixture.connect()

        try writeLine(
            #"{"protocol_version":1,"request_id":"remove-1","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()
        Libc.close(client)
        try await Task.sleep(for: .milliseconds(150))
        await route.release()

        let noted = await route.notedWithin(seconds: 2)
        XCTAssertEqual(noted.map(\.type), ["remove_integrations"])
        XCTAssertEqual(noted.first?.answered, false)
        try await server.stop()
    }

    /// A route that left the line still belongs to its connection: stopping
    /// waits for it, so its answer is never written into a descriptor that has
    /// been closed — and perhaps handed to someone else — meanwhile.
    func testStopWaitsForARouteThatLeftTheLine() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let completion = SocketCompletionProbe()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route)
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"list","type":"describe_adb","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()

        let stop = Task {
            try await server.stop()
            await completion.markCompleted()
        }
        try await Task.sleep(for: .milliseconds(100))
        let completedEarly = await completion.isCompleted()
        XCTAssertFalse(completedEarly)

        await route.release()
        try await stop.value
        let routeFinished = await route.didFinish()
        XCTAssertTrue(routeFinished)
    }

    func testStopWaitsForAnAcceptedRouteBeforeReturning() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let drainStarted = SocketLifecycleGate()
        let completion = SocketCompletionProbe()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            lifecycleHooks: UnixSocketServerLifecycleHooks(
                onDrainStarted: { await drainStarted.open() }
            )
        )
        try await server.start()
        let client = try fixture.connect()
        defer { Libc.close(client) }
        try writeLine(
            #"{"protocol_version":1,"request_id":"remove-1","type":"remove_integrations","payload":{}}"#,
            to: client
        )
        await route.waitUntilEntered()

        let stop = Task {
            try await server.stop()
            await completion.markCompleted()
        }
        await drainStarted.waitUntilOpen()
        await Task.yield()
        let completedDuringDrain = await completion.isCompleted()
        XCTAssertFalse(completedDuringDrain)

        await route.release()
        try await stop.value

        let routeFinished = await route.didFinish()
        let stopCompleted = await completion.isCompleted()
        XCTAssertTrue(routeFinished)
        XCTAssertTrue(stopCompleted)
    }

    func testStopDoesNotRemoveAReplacementAtTheSocketPath() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let server = UnixSocketServer(socketURL: fixture.paths.socketURL, router: RequestRouter())
        try await server.start()

        try FileManager.default.removeItem(at: fixture.paths.socketURL)
        let marker = Data("replacement".utf8)
        try marker.write(to: fixture.paths.socketURL)

        try await server.stop()

        XCTAssertEqual(try Data(contentsOf: fixture.paths.socketURL), marker)
    }

    func testSnapshotSubscriptionCoalescesBufferedEventsToTheNewestValue() async throws {
        let router = RequestRouter()
        let events = await router.snapshotEvents()
        await router.updateSnapshot(try makeSnapshot(cpuPercent: MachineCPUShare(percent: 10.0)))
        await router.updateSnapshot(try makeSnapshot(cpuPercent: MachineCPUShare(percent: 90.0)))

        var iterator = events.makeAsyncIterator()
        let nextEvent = await iterator.next()
        let event = try XCTUnwrap(nextEvent)
        let snapshot = try Snapshot(payload: event.payload)

        XCTAssertEqual(snapshot.host.cpuPercent.percent, 90.0)
    }

    /// The helper numbers each snapshot as it publishes it, and the hops that
    /// carry them here may arrive in any order. One older than the router
    /// holds is dropped: the newer was built over it already.
    func testAnOlderSnapshotArrivingLateDoesNotReplaceTheNewer() async throws {
        let router = RequestRouter()
        let events = await router.snapshotEvents()
        let newer = try makeSnapshot(cpuPercent: MachineCPUShare(percent: 90.0))
        await router.updateSnapshot(newer, generation: 2)
        await router.updateSnapshot(try makeSnapshot(cpuPercent: MachineCPUShare(percent: 10.0)), generation: 1)

        var iterator = events.makeAsyncIterator()
        let nextEvent = await iterator.next()
        let event = try XCTUnwrap(nextEvent)
        XCTAssertEqual(try Snapshot(payload: event.payload).host.cpuPercent.percent, 90.0)
        let answer = await router.handle(try RequestEnvelope(
            requestID: "snapshot-1", type: "get_snapshot", payload: [:]
        ))
        XCTAssertEqual(try Snapshot(payload: XCTUnwrap(answer.payload)), newer)
    }

    /// Every way this end drops a peer used to be a `continue` or a `break`
    /// with no word anywhere, and that is what made one loss unexplainable: a
    /// session's hooks ran on every event of a minute and the tracker received
    /// none of them. The hook cannot see a refusal here — the kernel finishes
    /// the handshake, so its write succeeds into a connection about to be
    /// dropped — so this end has to say it.
    func testEveryRefusalOfAPeerIsSaidOutLoud() async throws {
        func refusals(
            capacity: Int = SocketClientRegistry.defaultCapacity,
            credentials: PeerCredentials = .system,
            expected: Int,
            _ body: (SocketFixture) throws -> Void
        ) async throws -> [SocketRefusal] {
            let fixture = try SocketFixture()
            defer { fixture.remove() }
            let recorder = RefusalRecorder()
            let said = expectation(description: "a refusal is said")
            said.expectedFulfillmentCount = expected
            let server = UnixSocketServer(
                socketURL: fixture.paths.socketURL,
                router: RequestRouter(),
                peerCredentials: credentials,
                clientCapacity: capacity,
                reportRefusal: { refusal in
                    recorder.append(refusal)
                    said.fulfill()
                }
            )
            try await server.start()
            defer { Task { try? await server.stop() } }
            try body(fixture)
            await fulfillment(of: [said], timeout: 5)
            return recorder.recorded
        }

        let foreign = try await refusals(
            credentials: PeerCredentials(uid: { _ in getuid() &+ 1 }),
            expected: 1
        ) { fixture in
            let client = try fixture.connect()
            defer { Libc.close(client) }
            try? writeLine(
                #"{"protocol_version":1,"request_id":"hello-1","type":"hello","payload":{}}"#,
                to: client
            )
        }
        XCTAssertEqual(foreign, [.foreignPeer])

        let oversized = try await refusals(expected: 1) { fixture in
            let client = try fixture.connect()
            defer { Libc.close(client) }
            try writeBytes(Data(repeating: 0x20, count: 1_048_577), to: client)
        }
        XCTAssertEqual(oversized, [.frameTooLong])

        let unreadable = try await refusals(expected: 1) { fixture in
            let client = try fixture.connect()
            defer { Libc.close(client) }
            try writeLine(#"{"protocol_version":1"#, to: client)
        }
        XCTAssertEqual(unreadable, [.undecodableFrame])

        // The one refusal that can swallow an event whole: the peer is closed
        // before it is read, and its write has already succeeded.
        var held: Int32 = -1
        let crowded = try await refusals(capacity: 1, expected: 1) { fixture in
            held = try fixture.connect()
            let second = try fixture.connect()
            defer { Libc.close(second) }
            try? writeLine(
                #"{"protocol_version":1,"request_id":"hello-2","type":"hello","payload":{}}"#,
                to: second
            )
        }
        if held >= 0 { Libc.close(held) }
        XCTAssertEqual(crowded, [.atCapacity])
    }

    /// What must stay silent. A hook writes one line and leaves without waiting
    /// for the answer, so the write of that answer fails every single time — a
    /// line for each would be a line per event, and the ones above would drown
    /// in them.
    func testAPeerThatLeavesBeforeItsAnswerIsNotARefusal() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let recorder = RefusalRecorder()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(),
            reportRefusal: { recorder.append($0) }
        )
        try await server.start()
        defer { Task { try? await server.stop() } }

        let client = try fixture.connect()
        try writeLine(
            #"{"protocol_version":1,"request_id":"hello-1","type":"hello","payload":{}}"#,
            to: client
        )
        Libc.close(client)
        try await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(recorder.recorded, [])
    }

    /// A peer that gave up on its answer does not hold a place. On 2026-11-04
    /// the machine's power budget fell to two watts for five minutes, a sampling
    /// cycle held the daemon for eleven, and every question waited behind it.
    /// The window left each after thirty seconds, `saqlume-mcp` after two, and
    /// all sixty-four places went to questions nobody waited for: from 17:44
    /// to 17:53 every new peer, the agent's `hello` too, was closed unanswered.
    func testAPeerThatLeftItsQuestionDoesNotHoldAPlace() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let recorder = RefusalRecorder()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            clientCapacity: 2,
            reportRefusal: { recorder.append($0) }
        )
        try await server.start()

        // One question held in its line, one that left the line, both given up.
        for (id, type) in [("held", "remove_integrations"), ("aside", "describe_adb")] {
            let client = try fixture.connect()
            try writeLine(
                #"{"protocol_version":1,"request_id":"\#(id)","type":"\#(type)","payload":{}}"#,
                to: client
            )
            await route.waitUntilEntered()
            Libc.close(client)
        }
        try await Task.sleep(for: .milliseconds(100))

        let fresh = try fixture.connect()
        defer { Libc.close(fresh) }
        try writeLine(#"{"protocol_version":1,"request_id":"fresh","type":"hello","payload":{}}"#, to: fresh)
        let answer = try? readLine(from: fresh, within: 2)
        await route.release()
        XCTAssertEqual(answer?.contains(#""request_id":"fresh""#), true, "the fresh peer was refused")
        XCTAssertEqual(recorder.recorded, [])
        // Let go is not called off: a hook's event, whose writer never waits,
        // still reaches the daemon.
        let deadline = ContinuousClock.now + .seconds(2)
        while await route.finishCount() < 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let finished = await route.finishCount()
        XCTAssertEqual(finished, 2)
        try await server.stop()
    }

    /// The places are for peers that are still there: two that wait for their
    /// answers fill a registry of two, and the third is refused as before.
    func testPeersStillWaitingFillThePlaces() async throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }
        let route = GatedSocketRuntimeHandler()
        let recorder = RefusalRecorder()
        let server = UnixSocketServer(
            socketURL: fixture.paths.socketURL,
            router: RequestRouter(runtimeHandler: route),
            clientCapacity: 2,
            reportRefusal: { recorder.append($0) }
        )
        try await server.start()

        var waiting: [Int32] = []
        defer { waiting.forEach { Libc.close($0) } }
        for id in ["first", "second"] {
            let client = try fixture.connect()
            waiting.append(client)
            try writeLine(
                #"{"protocol_version":1,"request_id":"\#(id)","type":"remove_integrations","payload":{}}"#,
                to: client
            )
            await route.waitUntilEntered()
        }

        let third = try fixture.connect()
        defer { Libc.close(third) }
        try? writeLine(#"{"protocol_version":1,"request_id":"third","type":"hello","payload":{}}"#, to: third)
        XCTAssertEqual(try readUntilEOF(from: third), Data(), "the third peer was answered past the limit")
        XCTAssertEqual(recorder.recorded, [.atCapacity])
        await route.release()
        try await server.stop()
    }

    /// Five lines a reason a minute, and the next line after the window says how
    /// many it stands for. A refusal is rare, so the ordinary case is written in
    /// full; the cap is for the storm that would otherwise push every other
    /// line out of the log.
    func testARefusalStormIsCappedAndStillCounted() {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_787_000_000))
        let written = WrittenRefusals()
        let journal = SocketRefusalLog(
            window: 60,
            burst: 2,
            now: { clock.moment },
            write: { refusal, count in written.append(refusal, count) }
        )

        for _ in 0..<5 { journal.record(.atCapacity) }
        XCTAssertEqual(written.counts, [1, 1], "two of the five are spelled out")

        // Another reason has its own window: a storm of one does not silence
        // the first line of another.
        journal.record(.foreignPeer)
        XCTAssertEqual(written.reasons, [.atCapacity, .atCapacity, .foreignPeer])

        clock.advance(by: 61)
        journal.record(.atCapacity)
        XCTAssertEqual(
            written.counts.last,
            4,
            "the three that were suppressed are counted by the line that follows them"
        )
    }

    /// What the guard is for, said without a socket: a descriptor whose other
    /// end is gone is the same kernel event either way. Without it this line
    /// does not fail — it kills the process, and every suite behind this one
    /// never runs.
    func testWritingToAPeerThatLeftFailsRatherThanKillsTheProcess() throws {
        let fixture = try SocketFixture()
        defer { fixture.remove() }

        var ends: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&ends), 0)
        Libc.close(ends[0])
        defer { Libc.close(ends[1]) }

        var byte: UInt8 = 0x21
        let written = Libc.write(ends[1], &byte, 1)

        XCTAssertEqual(written, -1)
        XCTAssertEqual(errno, EPIPE, "the write reports what happened")
    }

    private func writeLine(_ line: String, to descriptor: Int32) throws {
        try writeBytes(Data("\(line)\n".utf8), to: descriptor)
    }

    private func writeBytes(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let baseAddress = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Libc.write(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    bytes.count - offset
                )
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw currentPOSIXError() }
                offset += count
            }
        }
    }

    private func readLine(from descriptor: Int32) throws -> String {
        var bytes: [UInt8] = []
        var byte: UInt8 = 0
        while Libc.read(descriptor, &byte, 1) == 1 {
            if byte == 0x0A { return String(decoding: bytes, as: UTF8.self) }
            bytes.append(byte)
        }
        throw POSIXError(.ECONNRESET)
    }

    /// The same, giving up when nothing arrives in time.
    private func readLine(from descriptor: Int32, within seconds: Double) throws -> String {
        var readiness = pollfd(fd: descriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        guard Libc.poll(&readiness, 1, Int32(seconds * 1_000)) > 0 else {
            throw POSIXError(.ETIMEDOUT)
        }
        return try readLine(from: descriptor)
    }

    private func readUntilEOF(from descriptor: Int32) throws -> Data {
        var readiness = pollfd(fd: descriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        guard Libc.poll(&readiness, 1, 1_000) > 0 else { throw POSIXError(.ETIMEDOUT) }
        var byte: UInt8 = 0
        let count = Libc.read(descriptor, &byte, 1)
        // A server that hangs up on a peer whose line it has not read ends
        // the connection with nothing answered: macOS reads that as the end,
        // Linux as ECONNRESET.
        if count < 0, errno == ECONNRESET { return Data() }
        if count < 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return count == 0 ? Data() : Data([byte])
    }

    private func assertNoDataAvailable(from descriptor: Int32) throws {
        var readiness = pollfd(fd: descriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        XCTAssertEqual(Libc.poll(&readiness, 1, 100), 0)
    }

    private func makeSnapshot(cpuPercent: MachineCPUShare) throws -> Snapshot {
        let capturedAt = Date(timeIntervalSince1970: 1_777_000_000)
        return Snapshot(
            capturedAt: capturedAt,
            host: try HostSample(
                capturedAt: capturedAt,
                cpuPercent: cpuPercent,
                memoryUsedBytes: 1,
                memoryTotalBytes: 2
            ),
            agents: [],
            incidents: [],
            settings: Settings(sleepMode: .agentsOnly),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
    }
}

private actor SocketLifecycleGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilOpen() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            if isOpen { continuation.resume() } else { waiters.append(continuation) }
        }
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

private actor ContextRecordingSocketHandler: HelperRequestHandling {
    private var seen: [RequestContext] = []

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        seen.append(context)
        return HelperRouteResponse(type: "handled", payload: [:])
    }

    func contexts() -> [RequestContext] { seen }
}

private actor GatedSocketRuntimeHandler: HelperRequestHandling {
    private let entered = SocketLifecycleGate()
    private let releaseGate = SocketLifecycleGate()
    private var finishes = 0

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        await entered.open()
        await releaseGate.waitUntilOpen()
        try Task.checkCancellation()
        finishes += 1
        return HelperRouteResponse(type: "integrations_removed", payload: [:])
    }

    func waitUntilEntered() async { await entered.waitUntilOpen() }
    func release() async { await releaseGate.open() }
    func didFinish() -> Bool { finishes > 0 }
    func finishCount() -> Int { finishes }

    private var slow: [SlowRoute] = []

    func noteSlowRoute(_ route: SlowRoute) { slow.append(route) }
    func notedSlowRoutes() -> [SlowRoute] { slow }

    /// The notes once there is one, or none after `seconds`: a route is noted
    /// after its answer is written, so the answer can be read first.
    func notedWithin(seconds: Double) async -> [SlowRoute] {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while slow.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return slow
    }
}

/// A route that waits half a minute unless its task is cancelled: an agent's
/// call to the window, waiting for the window or the owner.
private actor CancellableSocketRuntimeHandler: HelperRequestHandling {
    private let entered = SocketLifecycleGate()
    private var cancelled = false

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        await entered.open()
        do {
            try await Task.sleep(for: .seconds(30))
        } catch {
            cancelled = true
            throw error
        }
        return HelperRouteResponse(type: "adb_devices", payload: [:])
    }

    func waitUntilEntered() async { await entered.waitUntilOpen() }
    func wasCancelled() -> Bool { cancelled }
}

/// A handler that begins only after `queue`: a route standing in the
/// daemon's queue behind a sampling cycle.
private actor QueuedSocketRuntimeHandler: HelperRequestHandling {
    private let queue: Duration
    private var slow: [SlowRoute] = []

    init(queue: Duration) { self.queue = queue }

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        try await Task.sleep(for: queue)
        RouteTiming.markEntered()
        return HelperRouteResponse(type: "integrations_removed", payload: [:])
    }

    func noteSlowRoute(_ route: SlowRoute) { slow.append(route) }

    func notedWithin(seconds: Double) async -> [SlowRoute] {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while slow.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return slow
    }
}

/// A route whose answer is far longer than a socket's buffer, so that a peer
/// which does not read it leaves the write waiting for room.
private actor LongAnswerSocketRuntimeHandler: HelperRequestHandling {
    static let text = asciiRepeating("x", count: 1_000_000)

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        HelperRouteResponse(type: "integrations_removed", payload: ["text": .string(Self.text)])
    }
}

private actor SocketCompletionProbe {
    private var completed = false
    func markCompleted() { completed = true }
    func isCompleted() -> Bool { completed }
}

private final class SocketFixture: @unchecked Sendable {
    let root: URL
    let paths: ApplicationPaths

    init() throws {
        ignoreSIGPIPEInThisProcess()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        paths = try ApplicationPaths(baseDirectory: root)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func permissionsOfSocket() throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: paths.socketURL.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue & 0o777
    }

    func bindSocket() throws -> Int32 {
        let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        do {
            var address = try socketAddress(path: paths.socketURL.path)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Libc.bind(descriptor, $0, socketAddressLength(path: paths.socketURL.path))
                }
            }
            guard result == 0 else { throw currentPOSIXError() }
            return descriptor
        } catch {
            Libc.close(descriptor)
            throw error
        }
    }

    func connect() throws -> Int32 {
        let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        do {
            var address = try socketAddress(path: paths.socketURL.path)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Libc.connect(descriptor, $0, socketAddressLength(path: paths.socketURL.path))
                }
            }
            guard result == 0 else { throw currentPOSIXError() }
            return descriptor
        } catch {
            Libc.close(descriptor)
            throw error
        }
    }
}

private final class DescriptorHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptor: Int32?

    func store(_ descriptor: Int32) {
        lock.lock()
        self.descriptor = descriptor
        lock.unlock()
    }

    func close() {
        lock.lock()
        let descriptor = descriptor
        self.descriptor = nil
        lock.unlock()
        if let descriptor {
            Libc.close(descriptor)
        }
    }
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

/// What the server said, from whichever task said it.
private final class RefusalRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var refusals: [SocketRefusal] = []

    func append(_ refusal: SocketRefusal) {
        lock.withLock { refusals.append(refusal) }
    }

    var recorded: [SocketRefusal] { lock.withLock { refusals } }
}

/// A clock a test moves by hand.
private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ moment: Date) { current = moment }

    var moment: Date { lock.withLock { current } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

/// The lines a journal wrote, and what each of them stands for.
private final class WrittenRefusals: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [(SocketRefusal, Int)] = []

    func append(_ refusal: SocketRefusal, _ count: Int) {
        lock.withLock { lines.append((refusal, count)) }
    }

    var reasons: [SocketRefusal] { lock.withLock { lines.map(\.0) } }
    var counts: [Int] { lock.withLock { lines.map(\.1) } }
}

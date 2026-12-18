import Foundation
import XCTest
@testable import SaqlumeCore

/// One program and the links of its roles in `<data>/bin` (task 110), and
/// the hook manager that publishes through them. Plain files and links, so
/// macOS runs it too.
final class RoleLinksTests: XCTestCase {
    private var bin: URL!

    override func setUpWithError() throws {
        bin = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("links-\(UUID().uuidString.prefix(8))/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: bin.deletingLastPathComponent())
    }

    func testEveryRoleIsLaidAsARelativeLinkToTheProgram() throws {
        try writeProgram()

        XCTAssertEqual(try RoleLinks.lay(in: bin), [
            "saqlume-hook", "saqlume-mcp", "saqlume-run-routine", "saqlume-run-periodic", "saqlume-run",
        ])
        for name in RoleLinks.names {
            let link = bin.appendingPathComponent(name)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), "saqlume-helper")
            XCTAssertTrue(RoleLinks.isOurs(link), name)
        }
        XCTAssertEqual(try RoleLinks.lay(in: bin), [], "laid twice")
        XCTAssertEqual(try leftovers(), [], "a staged name stayed")
    }

    func testNothingIsLaidWithoutTheProgram() throws {
        XCTAssertEqual(RoleLinks.missing(in: bin), [])
        XCTAssertEqual(try RoleLinks.lay(in: bin), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.path), [])
    }

    /// A stranger's file or link at a role's name is not ours to replace.
    func testAStrangersFileOrLinkIsLeftWhereItStands() throws {
        try writeProgram()
        let absolute = bin.appendingPathComponent("saqlume-hook")
        try FileManager.default.createSymbolicLink(
            atPath: absolute.path, withDestinationPath: bin.appendingPathComponent("saqlume-helper").path)
        let file = bin.appendingPathComponent("saqlume-mcp")
        try Data("someone's".utf8).write(to: file)

        let laid = try RoleLinks.lay(in: bin)

        XCTAssertFalse(laid.contains("saqlume-hook"))
        XCTAssertFalse(laid.contains("saqlume-mcp"))
        XCTAssertFalse(RoleLinks.isOurs(absolute), "an absolute link")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "someone's")
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: absolute.path),
            bin.appendingPathComponent("saqlume-helper").path)
    }

    // MARK: - The hook manager over the links

    /// «Repair» after the bridge was deleted: the link is laid again, and the
    /// hooks go in at the link, warmed there first.
    func testInstallLaysTheBridgeAgainAndPutsTheHooksAtTheLink() throws {
        try writeProgram()
        try RoleLinks.lay(in: bin)
        let bridge = bin.appendingPathComponent("saqlume-hook")
        try FileManager.default.removeItem(at: bridge)
        let events = Events()

        try manager(events).install(vendor: .codex)

        XCTAssertTrue(RoleLinks.isOurs(bridge))
        XCTAssertEqual(events.values, ["prewarm:\(bridge.path)", "install:codex:\(bridge.path)"])
    }

    func testAStrangersLinkAtTheBridgeIsRefused() throws {
        try writeProgram()
        let bridge = bin.appendingPathComponent("saqlume-hook")
        try FileManager.default.createSymbolicLink(atPath: bridge.path, withDestinationPath: "/bin/sh")
        let events = Events()

        XCTAssertThrowsError(try manager(events).install(vendor: .claude)) {
            XCTAssertEqual($0 as? StableHookError, .unsafeArtifact)
        }
        XCTAssertEqual(events.values, [])
    }

    /// The same link without the arrangement, as macOS has it: refused.
    func testALinkIsRefusedWhereTheProgramsAreNotLinks() throws {
        try writeProgram()
        try RoleLinks.lay(in: bin)
        let events = Events()
        let manager = StableHookManager(
            bridgeURL: bin.appendingPathComponent("saqlume-hook"), editor: Editor(events: events),
            prewarm: { _ in 0 })

        XCTAssertThrowsError(try manager.install(vendor: .claude)) {
            XCTAssertEqual($0 as? StableHookError, .unsafeArtifact)
        }
    }

    /// The server and the wrapper are the links: publishing them lays what
    /// is missing and copies nothing.
    func testPublishingTheServerAndTheWrapperLaysTheirLinks() throws {
        try writeProgram()
        let manager = manager(Events())

        XCTAssertTrue(try manager.publishMCP())
        XCTAssertFalse(try manager.publishMCP())
        try FileManager.default.removeItem(at: manager.runURL)
        XCTAssertTrue(try manager.publishRun())
        XCTAssertTrue(RoleLinks.isOurs(manager.runURL))
        XCTAssertTrue(RoleLinks.isOurs(manager.runCommandURL))
        XCTAssertEqual(try leftovers(), [])
    }

    /// A mend that finds no hook at fault still lays a deleted link back.
    func testMendingLaysAMissingLink() throws {
        try writeProgram()
        try RoleLinks.lay(in: bin)
        try FileManager.default.removeItem(at: bin.appendingPathComponent("saqlume-mcp"))

        XCTAssertTrue(try manager(Events()).mendBridge())
        XCTAssertTrue(RoleLinks.isOurs(bin.appendingPathComponent("saqlume-mcp")))
        XCTAssertFalse(try manager(Events()).mendBridge())
    }

    // MARK: - The bridge that starts itself

    /// The guard starts its own file as the reader of a build: on Linux that
    /// file is the helper's, so the bridge's link beside it is started.
    func testTheBridgeStartsItsOwnLinkAndNotTheHelper() {
        XCTAssertEqual(
            HookBridgeRunner.ownExecutable(running: "/home/a/.local/share/saqlume/bin/saqlume-helper")?.path,
            "/home/a/.local/share/saqlume/bin/saqlume-hook")
        XCTAssertEqual(HookBridgeRunner.ownExecutable(running: "/build/saqlume-hook")?.path, "/build/saqlume-hook")
        XCTAssertNil(HookBridgeRunner.ownExecutable(running: nil))
    }

    #if os(Linux)
    /// The installation lays `bin` before the first start: only the mark
    /// says the start is not the first.
    func testANewInstallationIsOneWithoutTheMark() throws {
        let data = bin.deletingLastPathComponent()
        try writeProgram()
        XCTAssertTrue(InitialHookSetup.isNewInstallation(at: data))
        try Data().write(to: data.appendingPathComponent(InitialHookSetup.markerName))
        XCTAssertFalse(InitialHookSetup.isNewInstallation(at: data))
    }
    #endif

    // MARK: -

    private func writeProgram() throws {
        let program = bin.appendingPathComponent("saqlume-helper")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: bin.path).filter { $0.hasPrefix(".") }
    }

    private func manager(_ events: Events) -> StableHookManager {
        StableHookManager(
            bridgeURL: bin.appendingPathComponent("saqlume-hook"), roleLinks: true,
            editor: Editor(events: events),
            prewarm: { url in
                events.append("prewarm:\(url.path)")
                return 0
            })
    }
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var values: [String] { lock.withLock { list } }
    func append(_ value: String) { lock.withLock { list.append(value) } }
}

private struct Editor: HookConfigurationEditing {
    let events: Events

    func install(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnInstall) throws {
        events.append("install:\(vendor.rawValue):\(bridgeURL.path)")
    }

    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnRemove) throws {
        events.append("remove:\(vendor.rawValue):\(bridgeURL.path)")
    }
}

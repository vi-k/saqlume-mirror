import XCTest
@testable import SaqlumeCore

/// The one binary's roles by the name it was started under (task 109).
final class ProgramRoleTests: XCTestCase {
    func testEveryNameOfTheTablePicksItsRole() {
        XCTAssertEqual(ProgramRole(argv0: "saqlume-helper"), .helper)
        XCTAssertEqual(ProgramRole(argv0: "saqlume-hook"), .hook)
        XCTAssertEqual(ProgramRole(argv0: "saqlume-mcp"), .mcp)
        XCTAssertEqual(ProgramRole(argv0: "saqlume-run"), .run)
        XCTAssertEqual(ProgramRole(argv0: "saqlume-run-routine"), .mcp)
        XCTAssertEqual(ProgramRole(argv0: "saqlume-run-periodic"), .mcp)
        XCTAssertEqual(ProgramRole.names.count, 6)
    }

    func testTheNameIsTheLastComponentOfThePath() {
        XCTAssertEqual(ProgramRole(argv0: "/opt/saqlume/bin/saqlume-hook"), .hook)
        XCTAssertEqual(
            ProgramRole(argv0: "/home/u/.local/share/Saqlume/bin/saqlume-run-periodic"), .mcp)
        XCTAssertEqual(ProgramRole(argv0: "./saqlume-run"), .run)
    }

    func testAnotherNameHasNoRole() {
        XCTAssertNil(ProgramRole(argv0: "saqlume"))
        XCTAssertNil(ProgramRole(argv0: "SaqlumeHelper"))
        XCTAssertNil(ProgramRole(argv0: "/usr/bin/saqlume-helper-old"))
        XCTAssertNil(ProgramRole(argv0: ""))
        XCTAssertEqual(ProgramRole.unknownNameExit, 64)
        let message = ProgramRole.unknownNameMessage(argv0: "/tmp/saqlume")
        XCTAssertTrue(message.hasPrefix("saqlume: "))
        for (name, _) in ProgramRole.names {
            XCTAssertTrue(message.contains(name), name)
        }
    }

    /// A routine's run is told apart by the same names the table maps to the
    /// MCP role: the two must not drift.
    func testTheRoutineNamesAreTheCommandsOwn() {
        XCTAssertEqual(RoutineRunCommand.name, "saqlume-run-routine")
        XCTAssertEqual(RoutineRunCommand.formerName, "saqlume-run-periodic")
        XCTAssertNotNil(RoutineRunCommand(arguments: ["/x/saqlume-run-routine", "12"]))
        XCTAssertNotNil(RoutineRunCommand(arguments: ["/x/saqlume-run-periodic", "12"]))
    }
}

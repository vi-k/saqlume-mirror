import Foundation
import XCTest
@testable import SaqlumeCore

/// Which credential store a claude run signs in with when it runs a background
/// job: the job's saved variables laid over the environment of the process
/// that took it, the way Claude Code 2.1.302 lays them.
final class ClaudeLoginTests: XCTestCase {
    private let c1 = "/Users/owner/.claude-auth-1"
    private let c2 = "/Users/owner/.claude-auth-2"

    /// TT-2375 on the owner's machine 2026-10-17: a spare of the day before
    /// carried `c2` from the supervisor it was born under, the job had saved
    /// `c1`, and `/usage` in the conversation said `c1`.
    func testTheJobsStoreWinsOverTheSparesOwn() {
        let spare = ClaudeLogin(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR=\(c2)"])
        let saved = ClaudeLogin(storage: c1)

        XCTAssertEqual(spare.overridden(by: saved).accountSlot, "c1")
    }

    /// `sprint_57 plan` the same day: a spare of the supervisor that carries no
    /// login, and a job that saved `c1`.
    func testASpareWithNoLoginSignsInWithTheJobs() {
        XCTAssertEqual(ClaudeLogin.unnamed.overridden(by: ClaudeLogin(storage: c1)).accountSlot, "c1")
    }

    /// A job saved from a plain `claude` names neither variable, and the
    /// process keeps what it was born with.
    func testAJobThatSavedNothingLeavesTheProcesssLogin() {
        let spare = ClaudeLogin(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR=\(c2)"])

        XCTAssertEqual(spare.overridden(by: .unnamed).accountSlot, "c2")
        XCTAssertNil(ClaudeLogin.unnamed.overridden(by: .unnamed).accountSlot)
    }

    /// Set empty, the variable pins the shared entry, and Claude Code saves it
    /// empty: it is the one variable it keeps when empty.
    func testAJobPinnedToTheSharedStoreIsTheSharedStore() {
        let spare = ClaudeLogin(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR=\(c2)"])

        XCTAssertNil(spare.overridden(by: ClaudeLogin(storage: "")).accountSlot)
    }

    /// Variable by variable: a job that saved only the folder takes the
    /// process's store when the process names one, since the store variable
    /// wins over the folder whichever environment it came from.
    func testEachVariableIsLaidOverOnItsOwn() {
        let work = ClaudeLogin(configDirectory: "/Users/owner/.claude-work")
        let spare = ClaudeLogin(environment: ["CLAUDE_SECURESTORAGE_CONFIG_DIR=\(c2)"])

        XCTAssertEqual(spare.overridden(by: work).accountSlot, "c2")
        XCTAssertEqual(ClaudeLogin.unnamed.overridden(by: work).accountSlot, "work")
        XCTAssertEqual(
            ClaudeLogin(configDirectory: c2).overridden(by: ClaudeLogin(configDirectory: c1)).accountSlot,
            "c1"
        )
    }

    /// The first spelling of a variable wins, the way `getenv` takes it, and
    /// nothing else of the environment is kept.
    func testAnEnvironmentGivesItsTwoVariablesAndNothingElse() {
        let login = ClaudeLogin(environment: [
            "HOME=/Users/owner",
            "CLAUDE_CONFIG_DIR=/Users/owner/.claude-work",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=",
            "CLAUDE_SECURESTORAGE_CONFIG_DIR=\(c2)",
            "ANTHROPIC_API_KEY=secret",
        ])

        XCTAssertEqual(login, ClaudeLogin(storage: "", configDirectory: "/Users/owner/.claude-work"))
        XCTAssertFalse(String(reflecting: login).contains("secret"))
    }
}

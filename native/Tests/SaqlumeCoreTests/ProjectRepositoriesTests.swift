import Foundation
import XCTest

@testable import SaqlumeCore

/// The repositories a project lists as the disk has them (task 469): whose a
/// working copy is, where the main branch stands, and what is wrong with a
/// row.
final class ProjectRepositoriesTests: XCTestCase {
    private var app: ChangeRepo!
    private var api: ChangeRepo!

    override func setUpWithError() throws {
        try XCTSkipIf(TrackerHistory.git() == nil, "no git on this machine")
        app = try ChangeRepo()
        api = try ChangeRepo()
        app.commit("app")
        api.commit("api")
    }

    override func tearDown() {
        app?.remove()
        api?.remove()
    }

    private func made(_ rows: String...) throws -> ProjectRepositories {
        let text = "# Task\n## Do {id: do, gate}\nDo it.\n# Repositories\n" + rows.map { "- \($0)\n" }.joined()
        return ProjectRepositories(project: app.project, listed: try TrackerWorkflow.parse(text).get().repositories)
    }

    private var apiPath: String { "../../\((api.folder as NSString).lastPathComponent)/project" }

    private func refusal(_ body: () throws -> Void) -> TrackerRefusal? {
        do { try body() } catch { return error as? TrackerRefusal }
        return nil
    }

    /// The main clone and any copy of it, by a path from the project or a
    /// whole one, wherever the clone stands.
    func testACopyIsOfTheRepositoryItSharesAFolderWith() throws {
        let copy = api.worktree("t")
        api.git(["checkout", "-q", "-b", "elsewhere"])
        try FileManager.default.createDirectory(atPath: copy + "/lib", withIntermediateDirectories: true)
        for path in [apiPath, api.project, copy] {
            let repositories = try made("\(path) {main: main}")
            XCTAssertEqual(repositories.problems(), [], path)
            for folder in [api.project, copy, copy + "/lib"] {
                let found = try repositories.find(folder)
                XCTAssertEqual(found.root, folder == api.project ? api.project : copy)
                XCTAssertEqual(found.repository.folder, api.project)
                XCTAssertEqual(found.repository.main, "main")
                XCTAssertFalse(found.repository.isOwn)
            }
            let mine = try repositories.find(app.project)
            XCTAssertTrue(mine.repository.isOwn)
            XCTAssertNil(mine.repository.main)
        }
    }

    func testAStrangersCopyIsRefused() throws {
        for repositories in [try made("\(api.project) {main: main}"), ProjectRepositories(project: app.project)] {
            XCTAssertEqual(
                refusal { _ = try repositories.find(self.app.folder) }, .briefFolder(app.folder, among: []))
        }
        XCTAssertEqual(
            refusal { _ = try ProjectRepositories(project: self.app.project).find(self.api.project) },
            .briefFolder(api.project, among: []))
        XCTAssertNil(ProjectRepositories(project: app.project).copy(of: "project"))
    }

    /// A mistyped folder matches no copy: its row is named in the refusal.
    func testAStrangersRefusalNamesTheRowsThatDoNotDo() throws {
        let repositories = try made("../nowhere {main: main}", "\(app.folder) {main: main}", "\(app.project) {main: main}")
        XCTAssertEqual(repositories.problems().map(\.line), [5, 6, 7])
        guard case let .briefFolder(_, among)? = refusal({ _ = try repositories.find(self.api.project) }) else {
            return XCTFail("not refused")
        }
        XCTAssertEqual(among.map { String($0.prefix(7)) }, ["line 5:", "line 6:", "line 7:"])
        XCTAssertTrue(TrackerRefusal.briefFolder("/x", among: among).routeFailureMessage.contains("line 5: There is no folder"))

        let unread = ProjectRepositories(
            project: app.project, unread: TrackerWorkflowIssue(line: 3, message: "Two stages of one id."))
        guard case let .briefFolder(_, why)? = refusal({ _ = try unread.find(self.api.project) }) else {
            return XCTFail("not refused")
        }
        XCTAssertEqual(why.count, 1)
        XCTAssertTrue(why[0].contains("not in effect, line 3"))
    }

    /// The repository is known, and its row does not do: a refusal of its own.
    func testARowWithoutItsMainBranchIsRefusedByItself() throws {
        for (row, said) in [("\(api.project) {main: develop}", 1), (api.project, 0)] {
            let repositories = try made(row)
            // A row bad by its words is said by the workflow itself.
            XCTAssertEqual(repositories.problems().count, said, row)
            guard case let .repositoryBroken(folder, line, _)? = refusal({ _ = try repositories.find(self.api.project) })
            else { return XCTFail(row) }
            XCTAssertEqual(folder, api.project)
            XCTAssertEqual(line, 5)
            XCTAssertNil(repositories.trunk(of: try XCTUnwrap(repositories.copy(of: api.project)).repository))
        }
    }

    func testARepositoryNamedTwiceIsTheFirstRow() throws {
        let copy = api.worktree("t")
        let repositories = try made("\(api.project) {main: main}", "\(copy) {main: t}")
        XCTAssertEqual(repositories.problems().map(\.line), [6])
        XCTAssertEqual(try repositories.find(copy).repository.main, "main")
    }

    /// The main branch is the one the list names, wherever the clone stands.
    func testTheMainBranchIsTheLatestOfTheLocalAndTheServers() throws {
        func trunk(_ main: String = "develop") throws -> ProjectRepositories.Trunk? {
            let repositories = try made("\(api.project) {main: \(main)}")
            return repositories.trunk(of: try repositories.find(api.project).repository)
        }
        let first = api.head()
        // The server's alone: nobody here has the branch.
        let server = api.folder + "/server"
        api.git(["clone", "-q", "--bare", api.project, server])
        api.git(["remote", "add", "origin", server])
        api.git(["push", "-q", "origin", "main:develop"])
        api.git(["fetch", "-q"])
        let remote = "refs/remotes/origin/develop", local = "refs/heads/develop"
        XCTAssertEqual(try trunk(), .init(ref: remote, tip: first, refs: [remote]))

        // A local one ahead of it.
        api.git(["checkout", "-q", "-b", "develop", "origin/develop"])
        let ahead = api.commit("not pushed")
        api.git(["checkout", "-q", "main"])
        XCTAssertEqual(try trunk(), .init(ref: local, tip: ahead, refs: [local, remote]))

        // And one behind.
        api.git(["push", "-q", "origin", "develop"])
        api.git(["branch", "-q", "-f", "develop", first])
        XCTAssertEqual(try trunk(), .init(ref: remote, tip: ahead, refs: [local, remote]))

        // A local one alone.
        XCTAssertEqual(try trunk("main")?.ref, "refs/heads/main")
    }

    func testTheOwnRepositoryGoesByItsMainCopy() throws {
        app.git(["checkout", "-q", "-b", "work"])
        let repositories = try made("\(api.project) {main: main}")
        XCTAssertEqual(
            repositories.trunk(of: repositories.own),
            .init(ref: "refs/heads/work", tip: app.head(), refs: ["refs/heads/work"]))
    }

    func testACommitIsOfTheRepositoryThatHasIt() throws {
        let repositories = try made("\(api.project) {main: main}")
        XCTAssertEqual(repositories.holder(of: app.head())?.folder, app.project)
        XCTAssertEqual(repositories.holder(of: api.head())?.folder, api.project)
        XCTAssertNil(repositories.holder(of: String(repeating: "1", count: 40)))
    }

    /// The tracker's folder may be in no repository, those of the work under it.
    func testAProjectOutsideGitMayListItsRepositories() throws {
        let listed = try TrackerWorkflow.parse(
            "# Task\n## Do {id: do, gate}\nDo it.\n# Repositories\n- project {main: main}\n"
        ).get().repositories
        let repositories = ProjectRepositories(project: api.folder, listed: listed)
        XCTAssertEqual(try repositories.find(api.project).repository.main, "main")
        XCTAssertEqual(try repositories.find(api.folder).root, api.folder)
        XCTAssertNotNil(refusal { _ = try repositories.find(self.app.project) })
        // With no list it takes any folder for its one copy, as before.
        XCTAssertEqual(try ProjectRepositories(project: api.folder).find(app.project).root, api.folder)
    }
}

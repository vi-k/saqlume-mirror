import XCTest
@testable import SaqlumeCore

/// Which commands of a session's line the guard of the queue sees as runs
/// (task 463). The shapes are those the sessions' journals of 2026-12-22 to
/// 2026-12-24 hold.
final class HeavyRunParserTests: XCTestCase {
    private func runs(_ command: String, cwd: String? = "/w/p") -> [HeavyRun] {
        HeavyRunParser.runs(in: command, cwd: cwd, home: "/Users/someone")
    }

    private func listed(_ command: String) -> [String] {
        runs(command).filter(\.listed).map { $0.words.joined(separator: " ") }
    }

    func testTheRunTheTaskBeganWith() {
        let found = runs("cd /tmp/copy/app; . ../env.sh; flutter test > ../../t20.txt 2>&1; tail -3 ../../t20.txt")
        XCTAssertEqual(found.map(\.words), [["flutter", "test"]])
        XCTAssertEqual(found[0].directory, "/tmp/copy/app")
        XCTAssertTrue(found[0].listed)
        XCTAssertTrue(found[0].identifiable)
    }

    func testWholeSuitesAndBuildsAreListed() {
        for command in [
            "flutter test", "fvm flutter test --no-pub -r compact", "flutter test -j 4", "TZ=UTC flutter test",
            "nice -n 10 flutter test", "time flutter test", "swift test --package-path native",
            "go test ./...", "go test -race ./...", "cargo test", "cargo test --release", "pytest", "pytest -q",
            "python3 -m pytest", "npm test", "npm run build", "pnpm test", "yarn build", "./gradlew test",
            "./gradlew :app:testDebugUnitTest", "cd android && ./gradlew assembleRelease", "gradle build",
            "xcodebuild test -scheme Runner -destination 'platform=macOS'", "xcodebuild -scheme build archive",
            "flutter build apk --debug", "bash -c 'cd x && flutter test'", "for p in a b; do (cd $p && flutter test); done",
            "flutter test 2>&1 | tail -5", "flutter test &> log", "if flutter test; then echo ok; fi",
        ] {
            XCTAssertEqual(listed(command).count, 1, command)
        }
    }

    func testOneTestAndAnAnalyzerAreNoRuns() {
        for command in [
            "flutter test test/a_test.dart", "flutter test --plain-name 'x y'", "flutter test --name=x",
            "dart test -N x", "swift test --filter LoadRunWatchTests", "swift test list --skip-build",
            "go test ./... -run TestX", "pytest tests/test_a.py", "pytest tests/test_a.py::test_b", "pytest -k x",
            "./gradlew test --tests com.example.FooTest.testBar",
            "xcodebuild test -scheme S -only-testing:T/FooTests/testBar",
            "xcodebuild test -scheme S -only-testing T/FooTests/testBar",
            "flutter analyze", "dart analyze lib", "dart format lib/a.dart", "go vet ./...", "cargo clippy", "eslint .",
            "flutter test --help", "xcodebuild -version", "flutter pub get", "npm install", "flutter gen-l10n",
        ] {
            XCTAssertEqual(runs(command), [], command)
        }
    }

    func testRunsLeftToTheMeasure() {
        for command in [
            "dart test", "swift build", "cargo build", "make all", "flutter test test/study test/app",
            "flutter test test/study", "cargo test parser", "cargo test -p core", "scripts/check.sh",
            "flutter build macos --config-only", "npm test -- a.test.js", "python3 tool/x.py",
        ] {
            let found = runs(command)
            XCTAssertEqual(found.count, 1, command)
            XCTAssertEqual(found.first?.listed, false, command)
            XCTAssertEqual(found.first?.identifiable, true, command)
        }
    }

    func testWordsThatOnlyNameARunAreNone() {
        for command in [
            #"git commit -m "fix; flutter test && swift test""#, "echo 'a; flutter test'",
            "ls # then flutter test", "grep -rn 'flutter test' docs | head", "cat <<'EOF' > a.sh\nflutter test\nEOF",
            "echo $((1 + 2))",
        ] {
            XCTAssertEqual(runs(command), [], command)
        }
    }

    func testARunUnderTheWrapperIsNone() {
        for command in [
            #""$SAQLUME_RUN_BIN" --label x -- flutter test"#, "cd app && \"${SAQLUME_RUN_BIN}\" -- flutter test > log",
            "saqlume-run -- flutter test",
            #""$HOME/Library/Application Support/Saqlume/bin/saqlume-run" -- flutter test"#,
        ] {
            XCTAssertEqual(runs(command), [], command)
        }
    }

    func testAnotherRunBesideTheWrappedOneIsSeen() {
        XCTAssertEqual(listed(#""$SAQLUME_RUN_BIN" -- swift test; flutter test"#), ["flutter test"])
    }

    func testDirectories() {
        func directories(_ command: String, cwd: String? = "/w/p") -> [String?] { runs(command, cwd: cwd).map(\.directory) }
        XCTAssertEqual(directories("(cd app && flutter test); (cd pkg && dart test)"), ["/w/p/app", "/w/p/pkg"])
        XCTAssertEqual(directories("cd app; cd ..; dart test"), ["/w/p"])
        XCTAssertEqual(directories("J=/x/y; cd $J/app && dart test"), ["/x/y/app"])
        XCTAssertEqual(directories("export J=/x\ncd ${J}/app\ndart test"), ["/x/app"])
        XCTAssertEqual(directories("cd ~/p && dart test"), ["/Users/someone/p"])
        XCTAssertEqual(directories("cd $OTHER && dart test"), [nil])
        XCTAssertEqual(directories("cd - && dart test"), [nil])
        XCTAssertEqual(directories("cd app && dart test", cwd: nil), [nil])
        XCTAssertEqual(directories("J=$(mktemp -d); cd $J && dart test"), [nil])
        XCTAssertEqual(directories("cd $(git rev-parse --show-toplevel)/app && dart test"), [nil])
        XCTAssertEqual(directories("cd `pwd`/app && dart test"), [nil])
        XCTAssertEqual(directories("X=$(cd /y && dart test); dart test"), ["/y", "/w/p"])
        XCTAssertEqual(directories("sh -c 'cd app && dart test'; dart test"), ["/w/p/app", "/w/p"])
    }

    func testWhatCannotBeToldAgainIsNotIdentifiable() {
        for command in [
            "python3 -", "python3 - <<'E'\nprint(1)\nE", "python3 -I - a b", "node <<'E'\n1\nE", "make $TARGET",
            "ls | xargs dart run",
        ] {
            let found = runs(command)
            XCTAssertEqual(found.count, 1, command)
            XCTAssertEqual(found.first?.identifiable, false, command)
        }
        XCTAssertEqual(runs("python3 -c 'print(1)'").first?.identifiable, true)
    }

    func testOutputOptionsAreNoPartOfTheRun() {
        XCTAssertEqual(
            runs("fvm flutter test --no-pub -r expanded").map(\.words), runs("flutter test --reporter=compact").map(\.words))
        XCTAssertEqual(runs("/opt/x/python3 -m pytest -q").map(\.words), [["pytest"]])
        XCTAssertNotEqual(runs("make -v").map(\.words), runs("make").map(\.words))
    }

    func testWhatStandsBeforeARun() {
        XCTAssertEqual(runs("cd app && A=1 && export B=2 && flutter test").map(\.first), [true])
        XCTAssertEqual(runs("flutter pub get && flutter test").map(\.first), [false])
        XCTAssertEqual(runs("mkdir -p x; flutter test").map(\.first), [false])
        XCTAssertEqual(runs("flutter test && dart test").map(\.first), [true, false])
        XCTAssertEqual(
            HeavyRunParser.runs(ofWrapped: ["sh", "-c", "flutter pub get && flutter test"], cwd: "/w", home: nil)
                .map(\.first), [false])
        XCTAssertEqual(
            HeavyRunParser.runs(ofWrapped: ["dart", "run", "a b"], cwd: "/w", home: nil).map(\.words),
            [["dart", "run", "a b"]])
    }

    func testTheSessionsWordThatARunIsLight() {
        XCTAssertTrue(HeavyRunParser.isMarkedLight("flutter test # saqlume: light"))
        XCTAssertTrue(HeavyRunParser.isMarkedLight("#saqlume: light\nflutter test"))
        XCTAssertFalse(HeavyRunParser.isMarkedLight("echo '# saqlume: light'; flutter test"))
        XCTAssertFalse(HeavyRunParser.isMarkedLight("flutter test"))
    }
}

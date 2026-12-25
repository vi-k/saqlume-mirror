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
            #""${SAQLUME_RUN_BIN:-$HOME/Library/Application Support/Saqlume/bin/saqlume-run}" --label "a b" -- flutter test"#,
            #"nohup env A=1 "$SAQLUME_RUN_BIN" --class idle -- sh -c 'cd app && flutter test'"#,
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

    /// The findings of the first review of task 463: forms that hid a run.
    func testARedirectionCloseToAWordIsNoPartOfIt() {
        for command in [
            "flutter test>log 2>&1", "flutter test 2>&1>log", "flutter test&>log", "flutter test>>log", "flutter test<in",
            "flutter test >log", "flutter test 2>log",
        ] {
            XCTAssertEqual(runs(command).map(\.words), [["flutter", "test"]], command)
        }
        XCTAssertEqual(runs("dart test 'a>b'").map(\.words), [["dart", "test", "a>b"]])
        XCTAssertEqual(runs("echo $((n>5))"), [])
    }

    func testOptionsOfTheToolBeforeItsVerb() {
        for command in [
            "flutter --suppress-analytics test", "flutter --no-version-check test", "fvm flutter -v test",
        ] {
            XCTAssertEqual(runs(command).map(\.words), [["flutter", "test"]], command)
            XCTAssertEqual(listed(command).count, 1, command)
        }
        XCTAssertEqual(listed("flutter -d macos --wrap-column 80 test"), ["flutter test -d macos --wrap-column 80"])
        for command in [
            "flutter --suppress-analytics analyze", "dart --suppress-analytics analyze", "flutter -v pub get",
            "flutter --no-version-check test test/a_test.dart",
        ] {
            XCTAssertEqual(runs(command), [], command)
        }
    }

    func testAWholeSuiteWithOptionsIsStillWhole() {
        for command in [
            "npm test -- --runInBand", "pnpm test --run", "npm run build -- --mode production", "npm test -- --maxWorkers 4",
            "yarn test --maxWorkers 50%", "npm test -- --maxWorkers=4 --coverage=false", "cargo test --jobs 4", "cargo test -j 4", "cargo test --features x",
            "cargo test -- --nocapture --test-threads 1",
        ] {
            XCTAssertEqual(listed(command).count, 1, command)
        }
        for command in [
            "npm test -- a.test.js", "npm test -- -t login", "npm test -- --testNamePattern=login", "npm test -- 4",
            "npm test -- --config jest.unit.js", "npm test -- --filter=login", "npm test -- --match=login",
            "npm test -- --spec=a", "pnpm test --filter=web", "npm test -- --filter login", "pnpm test --run src/a", "cargo test --package=core", "cargo test --jobs 4 parser",
        ] {
            XCTAssertEqual(runs(command).map(\.listed), [false], command)
        }
    }

    func testAWrapperThatGoesToAFolder() {
        for command in [
            "env -C native flutter test", "env -Cnative flutter test", "env -iC native flutter test",
            "env --chdir=native flutter test", "env A=1 env -u B --chdir native flutter test",
            "env -C native -S 'flutter test'", "env -C native sh -c 'flutter test'", "sudo -u me -D native flutter test",
        ] {
            XCTAssertEqual(runs(command).map(\.directory), ["/w/p/native"], command)
        }
        XCTAssertEqual(runs("env -C $X flutter test").map(\.directory), [nil])
        XCTAssertEqual(runs("env -u C flutter test; flutter test").map(\.directory), ["/w/p", "/w/p"])
        XCTAssertEqual(runs("env -C native flutter test; flutter test").map(\.directory), ["/w/p/native", "/w/p"])
    }

    func testTheProgramOfAScript() {
        XCTAssertEqual(runs("./client/check.sh -q").map(\.program), ["./client/check.sh"])
        XCTAssertEqual(runs("~/bin/check.sh").map(\.program), ["/Users/someone/bin/check.sh"])
        XCTAssertEqual(runs("make all").map(\.program), [nil])
        XCTAssertEqual(runs("./gradlew test; /opt/x/flutter test; .venv/bin/python3 a.py").map(\.program), [nil, nil, nil])
        XCTAssertEqual(runs("$D/check.sh").map(\.identifiable), [false])
        XCTAssertEqual(runs("$R/.fvm/flutter_sdk/bin/flutter test").map(\.identifiable), [true])
    }

    func testTheCommandAsWritten() {
        func written(_ command: String) -> [String?] {
            runs(command).map { run in run.written.map { $0.lead + "| " + $0.command } }
        }
        let cases = [
            "./gradlew assembleDebug": "| ./gradlew assembleDebug",
            "fvm flutter test --no-pub > log 2>&1": "| fvm flutter test --no-pub",
            "python3 -m pytest -q": "| python3 -m pytest -q",
            "TZ=UTC A='x y' flutter test>log": "TZ=UTC A='x y' | flutter test",
            "if time -p nice -n 10 flutter test; then :; fi": "time -p | nice -n 10 flutter test",
            "exec flutter test": "exec | flutter test",
            "env -C native flutter test": "| env -C native flutter test",
            #"flutter build apk --dart-define=T=$TOKEN --dart-define="N=a b""#:
                #"| flutter build apk --dart-define=T=$TOKEN --dart-define="N=a b""#,
            "T=x; flutter build apk --dart-define=T=$T # now": "| flutter build apk --dart-define=T=$T",
            "flutter test -j $(nproc --all)": "| flutter test -j $(nproc --all)",
            "flutter test -j `nproc --all`": "| flutter test -j `nproc --all`",
            "flutter \\\n  test": "| flutter test",
        ]
        for (command, expected) in cases { XCTAssertEqual(written(command).last, expected, command) }
        XCTAssertEqual(written("flutter build apk --dart-define='A=1\n2'"), [nil])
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

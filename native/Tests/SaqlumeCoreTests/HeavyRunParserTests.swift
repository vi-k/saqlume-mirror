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

    /// A place in a project's queue is none among the runs of the Mac (task
    /// 543), and the one among the runs is asked for inside it.
    func testARunInAProjectsQueueIsARunStill() {
        for wrapper in [
            "saqlume-run --queue landing --label show --", #""$SAQLUME_RUN_BIN" --label "a b" --queue=landing --"#,
            QueueWords.command("landing", ""),
        ] {
            let wrapper = wrapper.trimmingCharacters(in: .whitespaces)
            let found = runs(wrapper + " flutter test")
            XCTAssertEqual(found.count, 1, wrapper)
            XCTAssertEqual(found.first?.written, HeavyRun.Written(lead: wrapper + " ", command: "flutter test"))
            XCTAssertEqual(runs(wrapper + " saqlume-run -- flutter test"), [], wrapper)
        }
        XCTAssertEqual(runs("saqlume-run -- tool/x --queue landing"), [])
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

    /// `>|` writes over a file and is no pipe: what follows is its name (task
    /// 579).
    func testARedirectionOverAFileIsNoPipe() {
        XCTAssertEqual(runs("echo a >| flutter test"), [])
        XCTAssertEqual(runs("flutter test >| log").map(\.words), [["flutter", "test"]])
        XCTAssertEqual(listed("echo a > b | flutter test").count, 1)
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

    /// The run task 497 began with: the lists could not be read, and three
    /// whole suites went at once.
    func testFilesTheLineDoesNotShowMayBeNone() {
        let loop = "for p in aa ab ac; do (TZ=UTC flutter test $(cat $L/md_$p) > r_$p.log 2>&1) & done; wait"
        XCTAssertEqual(listed(loop), ["flutter test $"])
        for command in [
            loop, "flutter test $(cat list)", "flutter test `cat list`", "flutter test $FILES", "flutter test ${FILES}",
            "flutter test ${=FILES} 2>&1 | tail", "F=$(git diff --name-only); flutter test --no-pub $F",
            "flutter test -j 4 $(cat list | tr '\n' ' ')", "F=($(cat list)); flutter test \"${F[@]}\"",
            "flutter test -d $D $FILES", "pytest $(cat list)", "cargo test $NAMES", "flutter test $A $(cat b)",
            // A variable set to a substitution in quotes.
            "F=\"$(cat list)\"; flutter test $F", "export F=\"$(git diff --name-only)\"; flutter test $F",
            "F=\"`cat list`\"; flutter test $F", "F=\"$(cat \"a b\")\"; flutter test $F",
            // An array of such words alone, and one emptied.
            "F=($FILES); flutter test \"${F[@]}\"", "F=(test/a); F=(); flutter test \"${F[@]}\"",
            "F=(); F+=($(cat list)); flutter test \"${F[@]}\"",
            // A default that names nothing.
            "flutter test ${FILES:-}", "flutter test ${FILES-}", "pytest ${FILES:-\"\"}", "cargo test ${NAMES:-$MORE}",
            "flutter test ${FILES:-$(cat list)}", "flutter test ${FILES%-x}", "flutter test ${FILES?}",
            // Read once, not by a loop.
            "read -r FILES < list; flutter test $FILES", "F=test/a; read -r F < list; flutter test $F",
            "npm test -- $(cat list)", "npm test $(cat list)", "yarn test $FILES", "pnpm test $FILES",
            "npm run test -- --maxWorkers=4 $FILES", "npm test -- --runInBand $(cat list)", "npm test -- --coverage $FILES",
            "pnpm test --run $FILES",
            // Given by a loop that may not go round, or by a branch.
            "F=(); while IFS= read -r f; do F+=(\"$f\"); done < list; flutter test \"${F[@]}\"",
            "F=()\ncat list | while read -r f; do\n  F+=(\"$f\")\ndone\nflutter test \"${F[@]}\"",
            "F=(); for f in $(cat list); do F+=(\"$f\"); done; flutter test \"${F[@]}\"",
            "F=; for f in $(cat list); do F=\"$F $f\"; done; flutter test $F",
            "F=(); if [ -f a ]; then F+=(test/a); fi; flutter test \"${F[@]}\"",
            "if [ -f a ]; then F=(test/a); elif [ -f b ]; then F=(test/b); fi; flutter test \"${F[@]}\"",
            "if [ -f a ]; then F=(test/a); else F=($(cat list)); fi; flutter test \"${F[@]}\"",
            "F=(); while read -r d; do if [ -d $d ]; then F+=($d); else F+=(x); fi; done < l; flutter test \"${F[@]}\"",
            // A variable a branch or a loop may not have set.
            "F=; if [ -f a ]; then F=test/a_test.dart; fi; flutter test $F",
            "if [ -f a ]; then F=test/a_test.dart; fi; flutter test $F",
            "F=test/a; if [ -f b ]; then F=; fi; flutter test $F",
            "F=; if [ -f a ]; then F=test/a; elif [ -f b ]; then F=test/b; fi; flutter test $F",
            "F=; if [ -f a ]; then F=test/a; fi; G=$F; flutter test $G",
            // `for ((…))` may not go round.
            "files=($(cat list)); F=(); for ((i=0; i<${#files[@]}; i+=3)); do F+=(\"${files[i]}\"); done; flutter test \"${F[@]}\"",
            "F=(); for (( i = 0; i < n; i++ ))\ndo\n  F+=(\"test/$i\")\ndone\nflutter test \"${F[@]}\"",
            // Given behind `&&` and `||`.
            "F=(); for f in test/a test/b; do [ -f \"$f\" ] && F+=(\"$f\"); done; flutter test \"${F[@]}\"",
            "F=(); [ -f a ] && F+=(test/a); flutter test \"${F[@]}\"", "[ -f a ] && F=test/a; flutter test $F",
            "F=(); [ -f a ] &&\n  F+=(test/a)\nflutter test \"${F[@]}\"",
            "F=(); [ -f a ] || F+=(test/b); flutter test \"${F[@]}\"",
            "F=(); [ -f a ] && { echo x; F+=(test/a); }; flutter test \"${F[@]}\"",
            "F=(); [ -f a ] && [ -f b ] && F+=(test/a); flutter test \"${F[@]}\"",
            "F=(); for f in a b; do [ -f \"$f\" ] || continue; F+=(\"$f\"); done; flutter test \"${F[@]}\"",
            "F=(); for f in a b; do if [ ! -f $f ]; then continue; fi; F+=($f); done; flutter test \"${F[@]}\"",
            // Several at once.
            "A=(); B=(); if [ -f a ]; then A+=(test/a); fi; if [ -f b ]; then B+=(test/b); fi; flutter test \"${A[@]}\" \"${B[@]}\"",
            "[ -f a ] && A=test/a; [ -f b ] && B=test/b; flutter test $A $B",
            // `[ -n ]` of no word at all is so.
            "F=(); if [ -f a ]; then F+=(test/a); fi; [ -n \"${F[@]}\" ] && flutter test \"${F[@]}\"",
            "F=$(cat list); [ -n $F ] && flutter test $F", "F=$(cat list); test -n $F && flutter test $F",
            "F=$(cat list); [ ! -n $F ] || flutter test $F",
            // Asked whether it came out, a command may not have.
            "F=(); if wait \"$pid\"; then F+=(test/a); fi; flutter test \"${F[@]}\"",
            "F=(); wait $pid && F+=(test/a); flutter test \"${F[@]}\"",
            "F=(); if cp a test/a; then F+=(test/a); fi; flutter test \"${F[@]}\"",
            "F=(); cp a test/a && F+=(test/a); flutter test \"${F[@]}\"",
            "F=(); if mkdir lock; then F+=(test/a); fi; flutter test \"${F[@]}\"",
            "mkdir lock && F=(test/a); flutter test \"${F[@]}\"",
        ] {
            let found = runs(command).filter(\.listed)
            XCTAssertEqual(found.map(\.hidesFiles), [true], command)
        }
        for command in [
            "F='test/a test/b'; flutter test $F", "F='test/a test/b'; flutter test ${=F}", "flutter test test/a $MORE",
            "for f in test/*_test.dart; do flutter test $f; done", "while read -r f; do flutter test $f; done < list",
            "F=(test/a test/b); flutter test $F", "F=(test/a test/b); flutter test \"${F[@]}\"",
            "t() { flutter test \"$@\"; }; t test/a", "flutter test \"$f\"", "flutter test $DIR/a_test.dart",
            "flutter test ${F:-test/a}", "flutter test -d $D test/a test/b", "F=\"test/a $(cat list)\"; flutter test $F",
            "F=(\n  test/a\n  test/b\n)\nflutter test \"${F[@]}\"", "F=($MORE test/a); flutter test \"${F[@]}\"",
            "F=(); F+=(test/a); flutter test \"${F[@]}\"", "flutter test ${F:=test/a}", "flutter test ${F:?no files}",
            "flutter test ${F:-${G:-test/a}}", "cat list | while IFS= read -r f; do flutter test \"$f\"; done",
            "until ! read -r f; do flutter test $f; done", "npm test -- --filter $X", "npm test -- -t $NAME",
            "npm test -- src/a $MORE",
            "F=(); for f in a b; do F+=(\"test/$f\"); done; flutter test \"${F[@]}\"",
            "F=(); for f in test/*_test.dart; do F+=(\"$f\"); done; flutter test \"${F[@]}\"",
            "while read -r f; do F=(\"$f\"); flutter test \"${F[@]}\"; done < list",
            "if [ -f a ]; then F=(test/a); else F=(test/b); fi; flutter test \"${F[@]}\"",
            "F=(test/a); while read -r f; do F+=(\"$f\"); done < list; flutter test \"${F[@]}\"",
            "F=(test/a); if [ -f b ]; then F+=(test/b); fi; flutter test \"${F[@]}\"",
            "F=$(cat list); if [ -z \"$F\" ]; then F=test/a; fi; flutter test $F",
            // Given whichever way the line goes.
            "[ -f a ] && F=(test/a) || F=(test/b); flutter test \"${F[@]}\"",
            "F=(); [ -f a ] && F+=(test/a) && flutter test \"${F[@]}\"",
            "cd app && F=(test/a test/b) && flutter test \"${F[@]}\"", "cd app && F='test/a test/b'; flutter test $F",
            "F=test/a; [ -f b ] && F=test/b; flutter test $F", "F=(test/a); [ -f b ] && F+=(b); flutter test \"${F[@]}\"",
            "if [ -f a ]; then F=test/a; else F=test/b; fi; flutter test $F",
            "if [ -f a ]; then F=(test/a); else exit 0; fi; flutter test \"${F[@]}\"",
            // Asked whether it is empty.
            "F=$(cat list); [ -z \"$F\" ] && F=test/a; flutter test $F",
            "F=$(cat list); [ -n \"$F\" ] || exit 0; flutter test $F", "F=$(cat list); [ -n \"$F\" ] && flutter test $F",
            "F=$(cat list); [[ -z $F ]] && { echo none; exit 1; }; flutter test $F",
            "F=$(cat list); if ! [ -n \"${F}\" ]; then exit; fi; flutter test $F",
            "F=($(cat list)); if [ ${#F[@]} -gt 0 ]; then flutter test \"${F[@]}\"; fi",
            "F=(); for f in a b; do [ -f $f ] && F+=($f); done; [ ${#F[@]} -eq 0 ] || flutter test \"${F[@]}\"",
            "F=(test/a); [ ${#F[@]} -eq 0 ] && echo none; flutter test \"${F[@]}\"",
            "F=$(cat list); [[ -n $F ]] && flutter test $F", "F=($(cat list)); [ -n \"${F[*]}\" ] && flutter test \"${F[@]}\"",
            "F=($(cat list)); [[ -n ${F[@]} ]] && flutter test \"${F[@]}\"",
            "wait && F=(test/a); flutter test \"${F[@]}\"", "mkdir -p out && F=test/a; flutter test $F",
            "while true; do F=test/a; break; done; flutter test $F",
            "F=test/a; if [ -z \"$F\" ]; then echo none; fi; flutter test $F",
        ] {
            XCTAssertEqual(runs(command).map(\.listed).contains(true), false, command)
        }
        XCTAssertEqual(runs("flutter test -d $D").map(\.hidesFiles), [false], "the whole suite as it stands")
        // What either way of the line leaves is the whole suite, named or not.
        for command in [
            "J='-j 4'; [ -n \"$CI\" ] && J='-j 8'; flutter test $J", "if [ -f a ]; then exit 0; fi; flutter test",
            "[ -f a ] && flutter test", "[ -f a ] || flutter test",
        ] {
            XCTAssertEqual(runs(command).map(\.listed), [true], command)
        }
        let many = (0..<12).map { "[ -f a\($0) ] && F=\"$F test/a\($0)\"; " }.joined()
        XCTAssertEqual(listed("F=; " + many + "flutter test $F").count, 1, "the empty one of many values")
        let two = runs("F=; [ -f a ] && F=test/a; flutter test $F")
        XCTAssertEqual(two.map(\.identifiable), [false], "one of two runs")
        XCTAssertEqual(runs("F=(test/a test/b); flutter test $F").count, 1, "an array's words are no command")
        XCTAssertEqual(runs("F=(\n  a.sh\n  b.sh\n)").count, 0, "nor on lines of their own")
        XCTAssertEqual(listed("F=($(flutter test --machine)); echo"), ["flutter test --machine"])
        // An empty setting close to a subshell begins no array.
        for command in ["export CI=; (flutter test)", "CI=; (flutter test)", "CI=\n(flutter test)", "CI= && (flutter test)"] {
            XCTAssertEqual(listed(command), ["flutter test"], command)
        }
        // The array's name late in a long line that is not all ASCII.
        XCTAssertEqual(runs("echo \"копия удалена, сборка в Корзине\"; cd /x; F=(test/a); flutter test $F").count, 1)
    }

    // MARK: Functions of the line (task 609)

    /// The words of the runs, those of each joined.
    private func words(_ command: String) -> [String] { runs(command).map { $0.words.joined(separator: " ") } }

    /// The line task 609 began with, and the runs its calls make.
    func testARunByAFunctionIsTheRunItsCallMakes() {
        let found = runs(#"""
            J=/tmp/j
            run(){ TZ=UTC flutter test "${@:2}" > $J/$1.log 2>&1; echo "$1: $(tail -1 $J/$1.log)"; }
            run panel test/panel & run win test/window & wait
            run app test/app test/core
            """#)
        XCTAssertEqual(found.map(\.words), [
            ["flutter", "test", "test/panel"], ["flutter", "test", "test/window"], ["flutter", "test", "test/app", "test/core"],
        ])
        XCTAssertEqual(found.map(\.identifiable), [true, true, true])
        XCTAssertEqual(found[1].written, HeavyRun.Written(lead: "TZ=UTC ", command: "flutter test test/window"))
        XCTAssertEqual(found.map(\.words)[1], runs("TZ=UTC flutter test test/window")[0].words)
    }

    func testTheArgumentsOfACall() {
        let cases = [
            #"t(){ dart run "$@"; }; t a 'b c'"#: ["dart run a b c"],
            "t(){ dart run $@; }; t a b": ["dart run a b"],
            "t(){ dart run $*; }; t a b": ["dart run a b"],
            #"t(){ dart run "${@}" z; }; t a b"#: ["dart run a b z"],
            #"t(){ dart run "x/$1.dart" $2; }; t a b c"#: ["dart run x/a.dart b"],
            #"t(){ dart run "x $1"; }; t "a b""#: ["dart run x a b"],
            #"t(){ dart run "x $1"; }; t 'a $b'"#: ["dart run x a $b"],
            "t(){ dart run ${@:2:1}; }; t a b c": ["dart run b"],
            "t(){ dart run ${@:1}; }; t a b": ["dart run a b"],
            "t(){ dart run ${=1}; }; t a": ["dart run a"],
            "t(){ dart run ${1:-x} ${2:-y} ${3-z}; }; t a": ["dart run a y z"],
            "t(){ dart run a ${1:+--fast}; }; t; t 1": ["dart run a", "dart run a --fast"],
            "t(){ dart run a $#; }; t 1 2": ["dart run a 2"],
            "t(){ shift; dart run $@; }; t a b": ["dart run b"],
            "t(){ shift 2; dart run $@; }; t a b c": ["dart run c"],
            "t(){ local n=$1 m; shift; dart run $n $@; }; t a b": ["dart run a b"],
            #"t(){ set -- "$@" z; dart run "$@"; }; t a"#: ["dart run a z"],
            "t(){ dart run $1 > $2.log 2>&1; }; t a b": ["dart run a"],
            "t(){ dart run $1; }; t a > log; t b 2>&1 | tail": ["dart run a", "dart run b"],
            "t(){ perl -e 'print $1' $1; }; t a": ["perl -e print $1 a"],
            #"t(){ dart run "\$1"; }; t a"#: [#"dart run \$1"#],
            "t(){ bash -c 'dart run $1' _ x; }; t a": ["dart run $1"],
            // Each way of defining and of calling one.
            "function t { dart run $1; }; t a": ["dart run a"],
            "function t() { dart run $1; }; t a": ["dart run a"],
            "t ()\n{\n  dart run $1\n}\nt a": ["dart run a"],
            "t() (dart run $1); t a": ["dart run a"],
            "if true; then t(){ dart run $1; }; t a; fi": ["dart run a"],
            "t(){ dart run $1; } && t a || t b": ["dart run a", "dart run b"],
            "t(){ dart run $1; }; if ! t a; then A=1 t b; fi; time t c": ["dart run a", "dart run b", "dart run c"],
            "t(){ dart run $1; }; for x in a b; do t p/$x; done": ["dart run p/$x"],
            "t(){ dart run $1; }; X=$(t a); echo $X": ["dart run a"],
            "t(){ if [ -f a ]; then { dart run $1; }; fi; dart run b; }; t a": ["dart run a", "dart run b"],
            "a(){ dart run $1 $2; }; b(){ a $1 x; }; b y": ["dart run y x"],
            "t(){ dart run a; }; t(){ dart run b; }; t": ["dart run b"],
            // Not a call: a word of another command, a program of that name.
            "t(){ dart run $1; }; t a; echo t b; ls | xargs t c": ["dart run a", "t c"],
            "flutter(){ fvm flutter $@; }; flutter build web": ["flutter build web"],
            "flutter(){ command flutter $@; }; flutter build web": ["flutter build web"],
        ]
        for (command, expected) in cases { XCTAssertEqual(words(command), expected, command) }
    }

    func testAWholeSuiteThroughAFunctionIsListed() {
        for command in [
            "t(){ flutter test; }; t", #"t(){ flutter test "$@"; }; t"#, "t(){ flutter test $1; }; t", #"t(){ flutter test $1; }; t """#,
            #"t(){ flutter test "$@"; }; t $(cat list)"#, #"t(){ flutter test "$@"; }; t $FILES"#,
            #"t(){ flutter test "${@:2}" > $1.log; }; t all"#, #"t(){ shift; flutter test "$@"; }; t all"#,
            #"t(){ F=("$@"); flutter test "${F[@]}"; }; t"#, "t(){ cd $1 && flutter test; }; t app",
            #"t(){ F=(); for f in "$@"; do F+=(test/$f); done; flutter test "${F[@]}"; }; t"#,
            #"t(){ "$@"; }; t flutter test"#, #"t(){ "$@" 2>&1 | tail -3; }; t swift test --package-path native"#,
            "t(){ if [ -n \"$CI\" ]; then return; fi; flutter test; }; t",
            // One the line shows no call of is read as it stands.
            "t(){ flutter test; }; trap t EXIT", "t(){ flutter test; }; echo \"$(t)\"", "b(){ flutter test; }; a(){ b; }; trap a EXIT",
        ] {
            XCTAssertEqual(listed(command).count, 1, command)
        }
        XCTAssertEqual(runs("t(){ (cd $1 && flutter test); }; t app; t pkg").map(\.directory), ["/w/p/app", "/w/p/pkg"])
        XCTAssertEqual(runs("t(){ cd $1; }; t app; flutter test").map(\.directory), ["/w/p/app"])
        XCTAssertEqual(runs(#"t(){ flutter test "$@"; }; t $(cat list)"#).map(\.hidesFiles), [true])
    }

    func testAFunctionThatRunsNoWholeSuiteIsNotListed() {
        for command in [
            #"t(){ flutter test "$@"; }; t test/a"#, #"t(){ flutter test "$1"; }; t $F"#, #"t(){ local f=$1; flutter test $f; }; t test/a"#,
            #"t(){ F=("$@"); flutter test "${F[@]}"; }; t test/a"#, #"t(){ flutter test $1; }; for f in test/*; do t $f; done"#,
            #"t(){ for f in "$@"; do flutter test $f; done; }; t test/a"#, #"t(){ flutter test ${1:-test/a}; }; t"#,
            #"F=test/a; t(){ local F=; echo $F; }; t; flutter test $F"#, #"t(){ [ "$1" = -q ] && shift; flutter test "$@"; }; t test/a"#,
            #"t(){ set -- test/a "$@"; flutter test "$@"; }; t"#, #"t(){ return; }; t; flutter test test/a"#,
            #"t(){ "$SAQLUME_RUN_BIN" --label "$1" -- flutter test; }; t x"#, #"t(){ flutter test $F; }; F=test/a; t"#,
        ] {
            XCTAssertEqual(listed(command), [], command)
        }
        for command in [
            #"t(){ flutter test "$@" | tail; }; t test/a_test.dart"#, "t(){ flutter test --plain-name \"$1\"; }; t 'a b'",
            "t(){ swift test --filter $1; }; t A", "t(){ \"$@\"; }; t flutter analyze", "t(){ sed -n \"$2p\" $1; }; t a 1,2",
        ] {
            XCTAssertEqual(runs(command), [], command)
        }
    }

    /// The number of the arguments is known, so is what a condition on it
    /// comes to.
    func testAConditionOnTheNumberOfArguments() {
        for shift in [
            #"[ "$#" -gt 0 ] && shift"#, "[ $# -eq 0 ] || shift", "[[ $# -ge 1 ]] && shift", "test $# != 0 && shift",
            "if [ $# -gt 0 ]; then shift; fi", "if [ ! $# -lt 1 ]; then shift; fi", "if [ $# = 0 ]; then echo no; else shift; fi",
        ] {
            XCTAssertEqual(listed("t(){ \(shift); flutter test \"$@\"; }; t win"), ["flutter test"], shift)
            XCTAssertEqual(
                runs("t(){ \(shift); flutter test \"$@\"; }; t win test/window").map(\.words), [["flutter", "test", "test/window"]], shift)
        }
        XCTAssertEqual(listed("t(){ [ $# -gt 1 ] && shift; flutter test $@; }; t test/a"), [])
        // Not sure of the number: the first `shift` may not come.
        XCTAssertEqual(
            listed("t(){ [ $1 = $Q ] && shift; [ $# -eq 0 ] || exit; flutter test; }; t -q"), ["flutter test"])
        XCTAssertEqual(
            listed("t(){ [ $1 = $Q ] && shift; [ $# -gt 0 ] && exit; F=; flutter test $F; }; t -q"), ["flutter test"])
        // A loop comes out of its condition in the end.
        XCTAssertEqual(
            listed("t(){ while [ $# -gt 0 ]; do F=$1; shift; done; flutter test; }; t a b"), ["flutter test"])
    }

    func testWhatGoesOnAfterACall() {
        XCTAssertEqual(listed("t(){ return 1; }; t; flutter test"), ["flutter test"])
        XCTAssertEqual(runs("t(){ cd app; flutter pub get; }; t; flutter test").map(\.first), [false])
        XCTAssertEqual(runs("t(){ flutter test; }; t").map(\.first), [true])
        XCTAssertEqual(runs("bash -c 't(){ dart run a; }; ls; dart run b'; dart run c").map(\.first), [false, true, false])
        XCTAssertEqual(
            runs("t(){ flutter test $1; }; A=1 t test/a").first?.written, HeavyRun.Written(lead: "A=1 ", command: "flutter test test/a"))
        XCTAssertTrue(HeavyRunParser.isMarkedLight("t(){ flutter test; }; t # saqlume: light"))
    }

    /// A line whose functions call themselves and each other ends, and soon.
    func testFunctionsThatNeverEnd() {
        XCTAssertFalse(runs("t(){ dart run a; t; }; t").isEmpty)
        let names = (0..<12).map { "f\($0)" }
        let line = names.map { name in "\(name)(){ " + names.map { "\($0) x" }.joined(separator: "; ") + "; }; " }.joined()
        let clock = ContinuousClock()
        XCTAssertLessThan(clock.measure { _ = runs(line + "f0") }, .seconds(5))
        let deep = String(repeating: "$(", count: 5_000) + String(repeating: ")", count: 5_000)
        for command in ["t(){ dart run $1 \(deep); }; t a", "t(){ dart run a", "t()", "t(){", "function", "function t", "t() echo", "t(){ dart run $1 ${; }; t a", "}", "t(){ }; t"] {
            _ = runs(command)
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

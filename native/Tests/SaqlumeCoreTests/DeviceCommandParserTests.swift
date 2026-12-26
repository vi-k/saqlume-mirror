import Foundation
import XCTest
@testable import SaqlumeCore

/// The cases of `lease_guard_test.py`, the skill's guard this parser ports,
/// carried over at the level the parser answers for: which simple commands
/// touch a phone, which phone they name, whether they only install or remove
/// a package, and which file or id they name. The lease decisions those cases
/// also check belong to the helper and are pinned in its own tests.
final class DeviceCommandParserTests: XCTestCase {
    private let iPhone = "00008110-001600DE0E0B801E"
    private let a55 = "192.168.15.157:5555"
    private let cwd = URL(fileURLWithPath: "/work/project", isDirectory: true)
    private let home = ["HOME": "/Users/someone"]

    /// Every case goes through here, so every case also checks what leaves
    /// the bridge: each phrase is one of the parser's known phrases, and the
    /// touches pass the helper's own `check_device_command` decoder, as the
    /// bridge will send them.
    private func touches(
        _ command: String,
        useCwd: Bool = true,
        environment: [String: String] = [:],
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> [DeviceTouch] {
        let found = DeviceCommandParser.touches(
            in: command,
            cwd: useCwd ? cwd : nil,
            environment: home.merging(environment) { $1 }
        )
        for touch in found {
            XCTAssertTrue(
                DeviceCommandParser.phrases.contains(touch.what),
                "unknown phrase \(touch.what) for \(command)", file: file, line: line
            )
        }
        assertHelperAccepts(found, command, file: file, line: line)
        return found
    }

    /// Decodes the touches as the helper decodes a `check_device_command`
    /// line, and checks nothing was lost on the way.
    private func assertHelperAccepts(
        _ found: [DeviceTouch],
        _ command: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard !found.isEmpty else { return }
        let payload: [String: JSONValue] = [
            "vendor": .string("claude"),
            "session_id": .string("019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"),
            "touches": .array(found.map { touch in
                .object([
                    "what": .string(touch.what),
                    "device": touch.device.map(JSONValue.string) ?? .null,
                    "package_only": .bool(touch.packageOnly),
                    "app": touch.app.map(JSONValue.string) ?? .null,
                ])
            }),
        ]
        do {
            let request = try HelperRouteRequest.decode(kind: .checkDeviceCommand, payload: payload)
            guard case let .checkDeviceCommand(check) = request else {
                return XCTFail("not a device check for \(command)", file: file, line: line)
            }
            XCTAssertEqual(
                check.touches,
                found.map { DeviceCommandTouch(what: $0.what, device: $0.device, packageOnly: $0.packageOnly, app: $0.app) },
                command, file: file, line: line
            )
        } catch {
            XCTFail("the helper refuses the touches of \(command): \(error)", file: file, line: line)
        }
    }

    private func touch(
        _ what: String,
        _ device: String? = nil,
        package: Bool = false,
        artifact: String? = nil,
        app: String? = nil
    ) -> DeviceTouch {
        DeviceTouch(
            what: what,
            device: device,
            packageOnly: package,
            artifact: artifact.map { URL(fileURLWithPath: $0, isDirectory: false) },
            app: app
        )
    }

    private func assertNoTouch(_ command: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(touches(command), [], command, file: file, line: line)
    }

    // MARK: - lease_guard_test.py, one to one

    /// The case that made the guard: take answered "held by" and the install
    /// chained after it with `;` ran anyway. Only the install touches the phone.
    func testTakeChainedWithInstallFindsTheInstall() {
        let command = "python3 ~/.claude/skills/device-lease/lease.py take \(iPhone) --owner claude-70533f47; "
            + "flutter build ios --profile; xcrun devicectl device install app --device \(iPhone) build/Runner.app"
        XCTAssertEqual(touches(command), [
            touch("devicectl device install app", iPhone, package: true, artifact: "/work/project/build/Runner.app"),
        ])
    }

    func testOwnLeaseCommandsAreRead() {
        XCTAssertEqual(
            touches("xcrun devicectl device install app --device \(iPhone) build/Runner.app > log 2>&1"),
            [touch("devicectl device install app", iPhone, package: true, artifact: "/work/project/build/Runner.app")]
        )
        XCTAssertEqual(
            touches("cd app && rtk proxy flutter run -d \(iPhone) --profile"),
            [touch("flutter run", iPhone)]
        )
    }

    func testLaunchAndShellAndRunAreTouches() {
        XCTAssertEqual(
            touches("xcrun devicectl device process launch --device \(iPhone) com.example.a"),
            [touch("devicectl device process launch", iPhone)]
        )
        XCTAssertEqual(touches("adb shell am start -n x/y"), [touch("adb shell")])
        XCTAssertEqual(touches("flutter run -d \(iPhone)"), [touch("flutter run", iPhone)])
    }

    func testInstallsWithoutLaunchAreOnlyPackages() {
        XCTAssertEqual(
            touches("adb install -r app.apk"),
            [touch("adb install", package: true, artifact: "/work/project/app.apk")]
        )
        XCTAssertEqual(
            touches("xcrun devicectl device install app --device \(iPhone) x.app"),
            [touch("devicectl device install app", iPhone, package: true, artifact: "/work/project/x.app")]
        )
        XCTAssertEqual(touches("flutter install -d \(iPhone)"), [touch("flutter install", iPhone, package: true)])
        XCTAssertEqual(touches("./gradlew installDebug"), [touch("gradlew install", package: true)])
        XCTAssertEqual(
            touches("adb install-multiple a.apk b.apk"),
            [touch("adb install-multiple", package: true, artifact: "/work/project/a.apk")]
        )
    }

    func testInstallArtifactsResolveAgainstCwd() {
        XCTAssertEqual(
            touches("adb -s \(a55) install -r build/b.apk"),
            [touch("adb install", a55, package: true, artifact: "/work/project/build/b.apk")]
        )
        XCTAssertEqual(
            touches("adb install -r build/b.apk"),
            [touch("adb install", package: true, artifact: "/work/project/build/b.apk")]
        )
        XCTAssertEqual(
            touches("adb -s \(a55) install /elsewhere/build/b.apk"),
            [touch("adb install", a55, package: true, artifact: "/elsewhere/build/b.apk")]
        )
        XCTAssertEqual(
            touches("flutter install -d \(iPhone) --use-application-binary build/Runner.app"),
            [touch("flutter install", iPhone, package: true, artifact: "/work/project/build/Runner.app")]
        )
    }

    /// The commands the Python denies for want of an id: the parser still
    /// names the file (reading it is the bridge's next step), or names none.
    func testInstallsWhoseIdComesFromNowhere() {
        XCTAssertEqual(
            touches("adb -s \(a55) install missing.apk"),
            [touch("adb install", a55, package: true, artifact: "/work/project/missing.apk")]
        )
        XCTAssertEqual(
            touches("ANDROID_SERIAL=\(a55) ./gradlew installDebug"),
            [touch("gradlew install", a55, package: true)]
        )
        XCTAssertEqual(
            touches("cd nowhere && adb -s \(a55) install b.apk"),
            [touch("adb install", a55, package: true, artifact: "/work/project/nowhere/b.apk")]
        )
    }

    func testUninstallsNameTheirId() {
        XCTAssertEqual(
            touches("adb uninstall com.example.b"),
            [touch("adb uninstall", package: true, app: "com.example.b")]
        )
        XCTAssertEqual(
            touches("adb -s \(a55) uninstall -k --user 0 com.example.b"),
            [touch("adb uninstall", a55, package: true, app: "com.example.b")]
        )
        XCTAssertEqual(
            touches("xcrun devicectl device uninstall app --device \(iPhone) com.example.b"),
            [touch("devicectl device uninstall app", iPhone, package: true, app: "com.example.b")]
        )
        XCTAssertEqual(
            touches("xcrun devicectl device uninstall app -d \(iPhone) com.example.a"),
            [touch("devicectl device uninstall app", iPhone, package: true, app: "com.example.a")]
        )
        XCTAssertEqual(
            touches("flutter install -d \(iPhone) --uninstall-only"),
            [touch("flutter install", iPhone, package: true)]
        )
    }

    /// `pm uninstall` inside a shell is a shell, not a package-only command.
    func testUninstallThroughShellIsAShell() {
        XCTAssertEqual(
            touches("adb -s \(a55) shell pm uninstall com.example.b"),
            [touch("adb shell", a55)]
        )
    }

    func testInstallThenLaunchGivesBothTouches() {
        XCTAssertEqual(
            touches("adb -s \(a55) install b.apk && adb -s \(a55) shell am start -n com.example.b/.Main"),
            [
                touch("adb install", a55, package: true, artifact: "/work/project/b.apk"),
                touch("adb shell", a55),
            ]
        )
    }

    func testSerialComesFromEnvironmentPrefix() {
        XCTAssertEqual(
            touches("ANDROID_SERIAL=\(a55) adb shell input keyevent KEYCODE_SHIFT_LEFT"),
            [touch("adb shell", a55)]
        )
    }

    func testReadsAndDesktopAreNoTouches() {
        for command in [
            "adb devices", "xcrun devicectl list devices", "adb logcat -d | grep flutter",
            "flutter run -d macos", "flutter build ios --profile", "flutter test",
            "rtk proxy grep -c 'devicectl device install' log.txt",
            "python3 lease.py status", "idevicesyslog -n",
        ] {
            assertNoTouch(command)
        }
    }

    func testTouchingCommandsAreRecognised() {
        let cases: [(String, DeviceTouch)] = [
            ("adb shell am start -n x/y", touch("adb shell")),
            ("adb -s X push a /sdcard/", touch("adb push", "X")),
            ("adb exec-out screencap -p > s.png", touch("adb exec-out")),
            ("adb logcat -c", touch("adb logcat -c")),
            ("adb shell pm uninstall com.example.kokjai", touch("adb shell")),
            (
                "xcodebuild test -scheme R -destination id=00008110-001600DE0E0B801E",
                touch("xcodebuild -destination id=…", "00008110-001600DE0E0B801E")
            ),
            ("./gradlew connectedAndroidTest", touch("gradlew connected")),
            ("fvm flutter run", touch("flutter run")),
            // Task 463: what the queue of heavy runs sends to its wrapper.
            (#""$SAQLUME_RUN_BIN" --label "a b" -- ./gradlew connectedAndroidTest"#, touch("gradlew connected")),
            (#""${SAQLUME_RUN_BIN}" -- fvm flutter run"#, touch("flutter run")),
            (#""$SAQLUME_RUN_BIN" --label "build & test; a|b" -- fvm flutter run"#, touch("flutter run")),
            (#"saqlume-run --class idle --label 'it (a) & "b' -- adb logcat -c"#, touch("adb logcat -c")),
            (#"saqlume-run --label a\ \&\ b -- adb logcat -c"#, touch("adb logcat -c")),
            ("saqlume-run --queue stand adb logcat -c", touch("adb logcat -c")),
            // What a label runs is still read.
            (#"saqlume-run --label "`adb logcat -c`" -- make"#, touch("adb logcat -c")),
            (#"saqlume-run --label x$(adb logcat -c) -- make"#, touch("adb logcat -c")),
            (
                #""${SAQLUME_RUN_BIN:-$HOME/Library/Application Support/Saqlume/bin/saqlume-run}" -- adb logcat -c"#,
                touch("adb logcat -c")
            ),
            ("'/Users/me/Library/Application Support/Saqlume/bin/saqlume-run' adb logcat -c", touch("adb logcat -c")),
            (#""$SAQLUME_RUN_BIN" --class idle -- sh -c 'cd app && flutter run'"#, touch("flutter run")),
            (
                "echo hi && (cd app; xcrun devicectl device process launch --device X com.a)",
                touch("devicectl device process launch", "X")
            ),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(touches(command), [expected], command)
        }
    }

    func testHeredocBodyIsData() {
        assertNoTouch("python3 - <<'E'\ns = 'хук пропускает `adb shell` и adb install'\nE\necho done")
        assertNoTouch("git commit -F - <<EOF\nadb install в тексте\nEOF")
        XCTAssertEqual(touches("cat > x <<'E'\ntext\nE\nadb shell input tap 1 1"), [touch("adb shell")])
    }

    // MARK: - iOS simulators

    /// A simulator is leased like a phone since 2026-11-06, so its
    /// destination names it: by UDID, or by a name the helper may know.
    func testASimulatorDestinationNamesTheSimulator() {
        XCTAssertEqual(
            touches("xcodebuild test -destination 'platform=iOS Simulator,id=FA115A0C-AB98'"),
            [touch("xcodebuild -destination id=…", "FA115A0C-AB98")]
        )
        XCTAssertEqual(
            touches("xcodebuild test -destination 'platform=iOS Simulator,name=HisBible bench,OS=26.5'"),
            [touch("xcodebuild -destination name=…", "HisBible bench")]
        )
        XCTAssertEqual(
            touches("xcodebuild build -destination \"platform=iOS,name=Ivan's iPhone\""),
            [touch("xcodebuild -destination name=…", "Ivan's iPhone")]
        )
        assertNoTouch("xcodebuild build -destination 'generic/platform=iOS Simulator'")
    }

    /// `simctl <verb> <device>`: the device is the first word after the
    /// verb's options, `booted` among them, which the helper reads.
    func testSimctlNamesItsDevice() {
        let cases: [(String, DeviceTouch)] = [
            (
                "xcrun simctl install booted build/Runner.app",
                touch("simctl install", "booted", package: true, artifact: "/work/project/build/Runner.app")
            ),
            (
                "xcrun simctl uninstall FA115A0C com.example.app 2>&1",
                touch("simctl uninstall", "FA115A0C", package: true, app: "com.example.app")
            ),
            ("xcrun simctl launch --console -a arm64 FA115A0C com.example.app", touch("simctl launch", "FA115A0C")),
            ("simctl spawn -w booted log stream", touch("simctl spawn", "booted")),
            ("xcrun simctl boot \"iPhone 17\"", touch("simctl boot", "iPhone 17")),
            ("xcrun simctl io booted screenshot s.png", touch("simctl io", "booted")),
            ("xcrun simctl terminate booted com.example.app", touch("simctl terminate", "booted")),
            ("xcrun simctl openurl booted https://example.com", touch("simctl openurl", "booted")),
            ("xcrun simctl privacy booted grant photos com.example.app", touch("simctl privacy", "booted")),
            ("xcrun simctl status_bar booted override --time 9:41", touch("simctl status_bar", "booted")),
            (
                "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl "
                    + "shutdown FA115A0C",
                touch("simctl shutdown", "FA115A0C")
            ),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(touches(command), [expected], command)
        }
    }

    /// `all`, or several devices, is more than one simulator: the helper
    /// asks for one by name.
    func testSimctlOnSeveralDevicesNamesNone() {
        let unreadable = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(touches("xcrun simctl shutdown all"), [touch("simctl shutdown", unreadable)])
        XCTAssertEqual(touches("xcrun simctl erase A B"), [touch("simctl erase", unreadable)])
        XCTAssertEqual(touches("xcrun simctl delete all"), [touch("simctl delete", unreadable)])
    }

    func testSimctlReadsTouchNothing() {
        for command in [
            "xcrun simctl list devices --json", "xcrun simctl listapps booted", "xcrun simctl help launch",
            "xcrun simctl getenv booted HOME", "xcrun simctl get_app_container booted com.example.app data",
            "xcrun simctl pbpaste booted", "xcrun simctl appinfo booted com.example.app",
            "xcrun simctl delete unavailable", "xcrun simctl launch",
        ] {
            assertNoTouch(command)
        }
    }

    // MARK: - Added for the port

    func testQuotedWordsInCommitMessageAreNotCommands() {
        XCTAssertEqual(touches("git commit -m \"adb install x.apk\""), [])
    }

    func testGrepForAdbIsNotACommand() {
        assertNoTouch("grep adb install")
        assertNoTouch("grep -rn 'adb shell' docs")
    }

    func testRtkProxyAdbInstallIsSeen() {
        XCTAssertEqual(
            touches("rtk proxy adb install x.apk"),
            [touch("adb install", package: true, artifact: "/work/project/x.apk")]
        )
    }

    func testFlutterRunOnMacosIsNotAPhone() {
        assertNoTouch("flutter run -d macos")
        assertNoTouch("flutter run -d MacOS")
        assertNoTouch("flutter run --device-id=chrome")
        assertNoTouch("flutter attach -d web-server")
        XCTAssertEqual(touches("flutter drive -d \(iPhone)"), [touch("flutter drive", iPhone)])
    }

    func testCdMovesRelativeArtifact() {
        XCTAssertEqual(
            touches("cd build && adb -s \(a55) install b.apk"),
            [touch("adb install", a55, package: true, artifact: "/work/project/build/b.apk")]
        )
        XCTAssertEqual(
            touches("cd /other; cd out && adb install ./b.apk"),
            [touch("adb install", package: true, artifact: "/other/out/b.apk")]
        )
        XCTAssertEqual(
            touches("cd && adb install b.apk"),
            [touch("adb install", package: true, artifact: "/Users/someone/b.apk")]
        )
        XCTAssertEqual(
            touches("adb install ~/apps/b.apk"),
            [touch("adb install", package: true, artifact: "/Users/someone/apps/b.apk")]
        )
    }

    /// A `cd` the parser cannot follow, or no cwd at all, leaves later
    /// relative paths unknown rather than guessed; absolute ones stay.
    func testUnfollowableCdLeavesRelativeArtifactUnknown() {
        XCTAssertEqual(touches("cd - && adb install b.apk"), [touch("adb install", package: true)])
        XCTAssertEqual(touches("adb install b.apk", useCwd: false), [touch("adb install", package: true)])
        XCTAssertEqual(
            touches("adb install /abs/b.apk", useCwd: false),
            [touch("adb install", package: true, artifact: "/abs/b.apk")]
        )
    }

    /// The Python's hole kept on purpose: the line is cut at `; & |` before
    /// quotes are read, so a quoted `&& adb install` reads as a command.
    func testQuotedSeparatorStillCutsTheCommand() {
        let found = touches("for c in \"echo && adb -s X install b.apk\"; do sh -c \"$c\"; done")
        XCTAssertEqual(found.map(\.what), ["adb install"])
        XCTAssertEqual(found.first?.device, "X")
    }

    func testCommandSubstitutionIsACommand() {
        XCTAssertEqual(touches("echo $(adb shell getprop ro.serialno)"), [touch("adb shell")])
        XCTAssertEqual(touches("echo `adb -s X reboot`"), [touch("adb reboot", "X")])
    }

    /// `ANDROID_SERIAL=` set anywhere in the line names the phone of an adb
    /// that names none itself, as the Python's search of the whole command.
    /// The value runs to the next whitespace or the end of the simple
    /// command, quotes trimmed off its ends.
    func testSerialExportedEarlierInTheLineIsRead() {
        XCTAssertEqual(
            touches("export ANDROID_SERIAL='\(a55)' && adb shell ls"),
            [touch("adb shell", a55)]
        )
        XCTAssertEqual(touches("export ANDROID_SERIAL=X;adb shell ls"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("export ANDROID_SERIAL='X'|adb shell ls"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("adb -s \(iPhone) shell ls; ANDROID_SERIAL=Z true"), [touch("adb shell", iPhone)])
    }

    func testWrappersAndOptionsBeforeTheToolAreDropped() {
        XCTAssertEqual(touches("sudo -E nohup adb root"), [touch("adb root")])
        XCTAssertEqual(touches("FOO=1 BAR=2 env time adb remount"), [touch("adb remount")])
        XCTAssertEqual(
            touches("/opt/sdk/platform-tools/adb -s X install-multiple a.apk"),
            [touch("adb install-multiple", "X", package: true, artifact: "/work/project/a.apk")]
        )
    }

    /// The phrase the reason quotes names the tool, never the path it was
    /// called by: the phrase leaves the bridge, paths do not.
    func testDevicectlPathStaysOutOfThePhrase() {
        XCTAssertEqual(
            touches("/Applications/Xcode.app/Contents/Developer/usr/bin/devicectl device copy to --device X"),
            [touch("devicectl device copy to", "X")]
        )
    }

    // MARK: - What leaves the bridge

    /// A `devicectl device` subcommand outside the known forms keeps only
    /// its known words: the third word as written could be a path.
    func testDevicectlPhraseKeepsOnlyKnownWords() {
        let cases: [(String, String)] = [
            ("xcrun devicectl device install /Users/me/secret/x.app --device X", "devicectl device install"),
            ("xcrun devicectl device uninstall /Users/me/secret --device X", "devicectl device uninstall"),
            ("xcrun devicectl device copy /Users/me/secret --device X", "devicectl device copy"),
            ("xcrun devicectl device copy from --device X --source a", "devicectl device copy from"),
            ("xcrun devicectl device copy to --device X --source a", "devicectl device copy to"),
            ("xcrun devicectl device install app --device X b.app", "devicectl device install app"),
            ("xcrun devicectl device uninstall app --device X com.a", "devicectl device uninstall app"),
            ("xcrun devicectl device process launch --device X com.a", "devicectl device process launch"),
        ]
        for (command, phrase) in cases {
            XCTAssertEqual(touches(command).map(\.what), [phrase], command)
        }
        XCTAssertEqual(touches("xcrun devicectl device process /x --device X"), [])
    }

    /// Redirections are not the id: `2>&1` used to leave `2>` as the id,
    /// which no lease declares, and an uninstall of the held app went.
    func testUninstallIdIgnoresRedirections() {
        let cases: [(String, DeviceTouch)] = [
            ("adb -s \(a55) uninstall com.example.a 2>&1", touch("adb uninstall", a55, package: true, app: "com.example.a")),
            ("adb uninstall com.example.a > /dev/null", touch("adb uninstall", package: true, app: "com.example.a")),
            ("adb uninstall com.example.a >/tmp/out.txt", touch("adb uninstall", package: true, app: "com.example.a")),
            (
                "adb -s \(a55) uninstall --user 0 com.example.a 2>/dev/null",
                touch("adb uninstall", a55, package: true, app: "com.example.a")
            ),
            ("adb uninstall com.example.a >> log 2>> err", touch("adb uninstall", package: true, app: "com.example.a")),
            (
                "xcrun devicectl device uninstall app --device X com.example.a 2>&1",
                touch("devicectl device uninstall app", "X", package: true, app: "com.example.a")
            ),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(touches(command), [expected], command)
        }
    }

    /// An id of any other shape is no id: the helper then weighs an unknown
    /// id, the careful side.
    func testUninstallIdOfAnotherShapeIsUnknown() {
        for command in [
            "adb uninstall ../secret", "adb uninstall 'a b'", "adb uninstall /Users/me/x",
            "adb uninstall com.a\\$x", "adb uninstall \(String(repeating: "a", count: 201))",
        ] {
            XCTAssertEqual(touches(command), [touch("adb uninstall", package: true)], command)
        }
        XCTAssertEqual(
            touches("adb uninstall \(String(repeating: "a", count: 200))"),
            [touch("adb uninstall", package: true, app: String(repeating: "a", count: 200))]
        )
    }

    /// A phone name the helper would refuse, or one holding a path or shell
    /// syntax, leaves as the placeholder: never as written, never as `nil`,
    /// which any lease of the session would cover.
    func testPhoneTheHelperWouldRefuseIsUnreadable() {
        let unreadable = DeviceCommandParser.unreadablePhone
        let cases: [(String, DeviceTouch)] = [
            ("adb -s /Users/me/secret shell", touch("adb shell", unreadable)),
            ("ANDROID_SERIAL=$(</x) adb shell", touch("adb shell", unreadable)),
            ("flutter run -d 'x$y'", touch("flutter run", unreadable)),
            ("flutter run -d 'Ivan/2'", touch("flutter run", unreadable)),
            ("xcodebuild test -destination 'platform=iOS,id=a$b'", touch("xcodebuild -destination id=…", unreadable)),
            ("adb -s \(String(repeating: "s", count: 257)) shell", touch("adb shell", unreadable)),
            ("adb -s \"a\tb\" shell", touch("adb shell", unreadable)),
            ("flutter run -d \" iPhone 15\"", touch("flutter run", unreadable)),
            ("flutter run -d \"iPhone 15 \"", touch("flutter run", unreadable)),
            ("flutter run -d \"iPhone  15\"", touch("flutter run", unreadable)),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(touches(command), [expected], command)
        }
        XCTAssertEqual(touches("flutter run -d iPhone-15"), [touch("flutter run", "iPhone-15")])
        XCTAssertEqual(
            touches("adb shell", environment: ["ANDROID_SERIAL": "a\nb"]),
            [touch("adb shell", unreadable)]
        )
    }

    /// An iPhone's own name, single spaces and an apostrophe in it, goes as
    /// written: the helper takes it and knows the phone by it.
    func testIphoneNameWithSpacesGoesAsWritten() {
        XCTAssertEqual(touches("flutter run -d \"iPhone 15\""), [touch("flutter run", "iPhone 15")])
        XCTAssertEqual(
            touches("xcrun devicectl device process launch --device \"Ivan's iPhone\" com.a"),
            [touch("devicectl device process launch", "Ivan's iPhone")]
        )
        XCTAssertEqual(touches("flutter run -d 'Ivan\u{2019}s iPhone'"), [touch("flutter run", "Ivan\u{2019}s iPhone")])
        XCTAssertEqual(touches("ANDROID_SERIAL='a b' adb shell"), [touch("adb shell", "a b")])
    }

    /// Parentheses in a quoted or escaped name are the name's own, as in an
    /// iPhone called `iPhone (Ivan)`: the line is not cut there, and the
    /// phone goes as written, where a cut used to leave `"iPhone`, a name no
    /// phone goes by, which the guard lets pass.
    func testParenthesesInsideQuotesBelongToTheName() {
        XCTAssertEqual(touches("flutter run -d \"iPhone (Ivan)\""), [touch("flutter run", "iPhone (Ivan)")])
        XCTAssertEqual(touches("flutter run -d 'iPhone (Ivan)'"), [touch("flutter run", "iPhone (Ivan)")])
        XCTAssertEqual(touches("flutter run -d iPhone\\ \\(Ivan\\)"), [touch("flutter run", "iPhone (Ivan)")])
        XCTAssertEqual(
            touches("xcrun devicectl device process launch --device \"iPhone (Ivan)\" com.a; adb shell"),
            [touch("devicectl device process launch", "iPhone (Ivan)"), touch("adb shell")]
        )
        XCTAssertEqual(
            touches("echo 'a;b|c' && flutter run -d \"iPhone (Ivan)\""),
            [touch("flutter run", "iPhone (Ivan)")]
        )
        // A substitution inside double quotes still runs a command of its own.
        XCTAssertEqual(touches("echo \"$(adb shell getprop ro.serialno)\""), [touch("adb shell")])
    }

    /// The file an install names is picked after redirections are taken out:
    /// a redirection's target is no build.
    func testInstallArtifactIgnoresRedirections() {
        XCTAssertEqual(touches("adb install > x.apk"), [touch("adb install", package: true)])
        XCTAssertEqual(
            touches("adb install 2>err.apk b.apk"),
            [touch("adb install", package: true, artifact: "/work/project/b.apk")]
        )
        XCTAssertEqual(
            touches("adb -s X install >> log.apk b.apk 2>&1"),
            [touch("adb install", "X", package: true, artifact: "/work/project/b.apk")]
        )
        XCTAssertEqual(
            touches("xcrun devicectl device install app --device X > out.app b.app"),
            [touch("devicectl device install app", "X", package: true, artifact: "/work/project/b.app")]
        )
        XCTAssertEqual(
            touches("flutter install -d X > log --use-application-binary b.apk"),
            [touch("flutter install", "X", package: true, artifact: "/work/project/b.apk")]
        )
    }

    func testAdbSerialIsReadOnlyBeforeTheVerb() {
        XCTAssertEqual(touches("adb shell monkey -s 42 -p com.a 1"), [touch("adb shell")])
        XCTAssertEqual(
            touches("adb install -s x.apk"),
            [touch("adb install", package: true, artifact: "/work/project/x.apk")]
        )
        XCTAssertEqual(touches("adb -s X shell monkey -s 42"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("adb -s=X reboot"), [touch("adb reboot", "X")])
    }

    func testAdbOptionValuesBeforeTheVerbAreSkipped() {
        XCTAssertEqual(touches("adb -H host -P 5037 -s X shell"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("adb -t 3 shell"), [touch("adb shell", DeviceCommandParser.unreadablePhone)])
        XCTAssertEqual(touches("adb -L tcp:5037 reboot"), [touch("adb reboot")])
        XCTAssertEqual(touches("adb -a -H host install b.apk"), [
            touch("adb install", package: true, artifact: "/work/project/b.apk"),
        ])
        XCTAssertEqual(touches("adb -H host devices"), [])
    }

    /// The agent's own `ANDROID_SERIAL` names the phone adb would use when
    /// the line names none; anything the line says wins over it.
    func testAndroidSerialFromEnvironmentIsTheLastFallback() {
        let environment = ["ANDROID_SERIAL": "E"]
        XCTAssertEqual(touches("adb shell", environment: environment), [touch("adb shell", "E")])
        XCTAssertEqual(touches("adb -s X shell", environment: environment), [touch("adb shell", "X")])
        XCTAssertEqual(touches("ANDROID_SERIAL=P adb shell", environment: environment), [touch("adb shell", "P")])
        XCTAssertEqual(touches("export ANDROID_SERIAL=Q; adb shell", environment: environment), [touch("adb shell", "Q")])
        XCTAssertEqual(touches("ANDROID_SERIAL= adb shell", environment: environment), [touch("adb shell")])
        XCTAssertEqual(
            touches("adb shell", environment: ["ANDROID_SERIAL": "/tmp/x"]),
            [touch("adb shell", DeviceCommandParser.unreadablePhone)]
        )
        XCTAssertEqual(touches("adb shell", environment: ["ANDROID_SERIAL": ""]), [touch("adb shell")])
        XCTAssertEqual(touches("./gradlew connectedAndroidTest", environment: environment), [touch("gradlew connected")])
    }

    /// `--one-device` takes a value like the other server options, so the
    /// verb after it is still read.
    func testAdbOneDeviceValueIsSkipped() {
        XCTAssertEqual(touches("adb --one-device R5CX61 shell"), [touch("adb shell")])
        XCTAssertEqual(touches("adb --one-device R5CX61 -s X reboot"), [touch("adb reboot", "X")])
        XCTAssertEqual(touches("adb --one-device R5CX61 devices"), [])
    }

    /// The re-review's case: an output file after the id was the id, so the
    /// holder's app could be removed beside its lease.
    func testDevicectlUninstallSkipsOptionValues() {
        for command in [
            "xcrun devicectl device uninstall app --device \(iPhone) com.holder.app --json-output out.json",
            "xcrun devicectl device uninstall app --device \(iPhone) com.holder.app --timeout 30",
            "xcrun devicectl device uninstall app -d \(iPhone) -j out.json -l log.txt -t 30 com.holder.app",
            "xcrun devicectl device uninstall app --device \(iPhone) com.holder.app --log-output log.txt -q",
        ] {
            XCTAssertEqual(
                touches(command),
                [touch("devicectl device uninstall app", iPhone, package: true, app: "com.holder.app")],
                command
            )
        }
    }

    /// The re-review's hole, shared with the Python: devicectl's own options
    /// before `device` hid the whole command.
    func testDevicectlGlobalOptionsBeforeDeviceAreSkipped() {
        XCTAssertEqual(
            touches("xcrun devicectl -t 30 device uninstall app --device \(iPhone) com.holder.app"),
            [touch("devicectl device uninstall app", iPhone, package: true, app: "com.holder.app")]
        )
        XCTAssertEqual(
            touches("devicectl --json-output o.json device process launch --device \(iPhone) com.holder.app"),
            [touch("devicectl device process launch", iPhone)]
        )
        for command in [
            "devicectl --timeout 30 -j o.json --log-output l.txt device process launch --device \(iPhone) x",
            "devicectl -v -q -l l.txt device process launch --device \(iPhone) x",
            "devicectl --timeout=30 --verbose device process launch --device \(iPhone) x",
        ] {
            XCTAssertEqual(touches(command), [touch("devicectl device process launch", iPhone)], command)
        }
        // A value that happens to read `device` is still the option's.
        assertNoTouch("devicectl -j device list devices")
        assertNoTouch("devicectl -t 30 list devices")
        assertNoTouch("devicectl -t")
    }

    /// The re-review's case: `-d` and every other global option of flutter
    /// may stand before the verb, and the verb was then never read, so
    /// `flutter -d R5CX61 run` went as no touch at all.
    /// `-d all` is every device flutter sees, not a phone called `all`: it
    /// reaches the helper as a command naming no phone, which a lease of the
    /// session's covers and none can be taken under.
    func testFlutterAllDevicesNamesNoPhone() {
        XCTAssertEqual(touches("flutter run -d all"), [touch("flutter run")])
        XCTAssertEqual(touches("flutter -d all run"), [touch("flutter run")])
        XCTAssertEqual(touches("flutter drive --device-id=all"), [touch("flutter drive")])
        XCTAssertEqual(touches("flutter install -d all"), [touch("flutter install", package: true)])
        // A phone named after the verb still wins over `all` before it.
        XCTAssertEqual(touches("flutter -d all run -d X"), [touch("flutter run", "X")])
    }

    /// An empty name starts every name, and flutter takes a name by its
    /// start: `-d ""` is any device flutter sees, as `-d all` is, and so is
    /// `adb -s ""`, read as no serial. Each reaches the helper naming no
    /// phone, which the helper checks against every phone its tool reaches.
    func testAnEmptyNameNamesNoPhone() {
        XCTAssertEqual(touches("flutter run -d \"\""), [touch("flutter run")])
        XCTAssertEqual(touches("flutter run --device-id="), [touch("flutter run")])
        XCTAssertEqual(touches("flutter -d '' install"), [touch("flutter install", package: true)])
        XCTAssertEqual(touches("adb -s '' shell ls"), [touch("adb shell")])
    }

    func testFlutterGlobalOptionsBeforeTheVerbAreSkipped() {
        XCTAssertEqual(touches("flutter -d X run"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("flutter -v install -d X"), [touch("flutter install", "X", package: true)])
        XCTAssertEqual(touches("flutter --device-id=X run"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("flutter --device-id X attach"), [touch("flutter attach", "X")])
        XCTAssertEqual(touches("flutter --suppress-analytics run"), [touch("flutter run")])
        XCTAssertEqual(touches("flutter -d=X drive"), [touch("flutter drive", "X")])
        // Each value option takes the next word, even one that reads as a verb.
        for option in DeviceCommandParser.flutterGlobalOptionsWithValue.sorted() {
            XCTAssertEqual(touches("flutter \(option) run -v run -d X"), [touch("flutter run", "X")], option)
            assertNoTouch("flutter \(option) run")
        }
        XCTAssertEqual(
            touches("flutter --wrap-column 80 --no-color -v --local-engine host_debug install -d X"),
            [touch("flutter install", "X", package: true)]
        )
        // The phone after the verb wins over the one before it.
        XCTAssertEqual(touches("flutter -d X run -d Y"), [touch("flutter run", "Y")])
        XCTAssertEqual(touches("flutter --device-id=X install --device-id=Y"), [
            touch("flutter install", "Y", package: true),
        ])
        // A desktop target named before the verb is still no phone.
        assertNoTouch("flutter -d macos run")
        assertNoTouch("flutter -v --device-id=chrome run")
        // The install's file is read after the verb.
        XCTAssertEqual(
            touches("flutter -d X install --use-application-binary b.apk"),
            [touch("flutter install", "X", package: true, artifact: "/work/project/b.apk")]
        )
        assertNoTouch("flutter -v build apk")
        assertNoTouch("flutter -d")
    }

    /// A transport id picks a phone the helper has no name for, so the
    /// command names the placeholder, whatever its verb and whatever else
    /// the line names.
    func testAdbTransportIdIsAnUnreadablePhone() {
        let unreadable = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(touches("adb -t 3 shell"), [touch("adb shell", unreadable)])
        XCTAssertEqual(touches("adb -t 3 reboot"), [touch("adb reboot", unreadable)])
        XCTAssertEqual(touches("adb -t 3 install b.apk"), [
            touch("adb install", unreadable, package: true, artifact: "/work/project/b.apk"),
        ])
        XCTAssertEqual(touches("adb -t 3 uninstall com.a"), [touch("adb uninstall", unreadable, package: true, app: "com.a")])
        XCTAssertEqual(touches("adb -s X -t 3 shell"), [touch("adb shell", unreadable)])
        XCTAssertEqual(
            touches("adb -t 3 shell", environment: ["ANDROID_SERIAL": "E"]),
            [touch("adb shell", unreadable)]
        )
        XCTAssertEqual(touches("ANDROID_SERIAL=P adb -t 3 shell"), [touch("adb shell", unreadable)])
        XCTAssertEqual(touches("adb -t 3 devices"), [])
        // After the verb `-t` is the verb's.
        XCTAssertEqual(touches("adb shell -t 3"), [touch("adb shell")])
    }

    /// An uninstall's id is its one positional word: with none or several,
    /// which one goes is not the parser's to guess.
    func testUninstallWithOtherThanOneIdNamesNone() {
        for command in [
            "xcrun devicectl device uninstall app --device \(iPhone) com.a com.b",
            "xcrun devicectl device uninstall app --device \(iPhone)",
        ] {
            XCTAssertEqual(touches(command), [touch("devicectl device uninstall app", iPhone, package: true)], command)
        }
        XCTAssertEqual(touches("adb uninstall com.a com.b"), [touch("adb uninstall", package: true)])
        XCTAssertEqual(touches("adb uninstall"), [touch("adb uninstall", package: true)])
        XCTAssertEqual(touches("adb uninstall -k"), [touch("adb uninstall", package: true)])
    }

    /// A line of the same touch over and over is one touch.
    func testIdenticalTouchesAreSentOnce() {
        let line = Array(repeating: "adb -s X shell input tap 10 10; sleep 1", count: 100).joined(separator: "; ")
        XCTAssertEqual(touches(line), [touch("adb shell", "X")])
        XCTAssertEqual(
            touches("adb -s X shell; adb -s Y shell; adb -s X shell"),
            [touch("adb shell", "X"), touch("adb shell", "Y")]
        )
    }

    /// The re-review's case: 65 touches had the whole check refused, and the
    /// command went unchecked. Now the 64th stands for the rest, on a phone
    /// no lease covers, and the list passes the helper's decoder.
    func testMoreTouchesThanACheckCarriesEndInOneTheHelperDenies() {
        let limit = DeviceCommandCheck.maxTouches
        let line = (1...(limit + 1)).map { "adb -s P\($0) shell input tap 1 1" }.joined(separator: "; ")
        let found = touches(line)
        XCTAssertEqual(found.count, limit)
        XCTAssertEqual(Array(found.prefix(limit - 1)), (1...(limit - 1)).map { touch("adb shell", "P\($0)") })
        XCTAssertEqual(found.last, touch(DeviceCommandParser.overflowPhrase, DeviceCommandParser.unreadablePhone))

        let exactly = (1...limit).map { "adb -s P\($0) shell" }.joined(separator: "; ")
        XCTAssertEqual(touches(exactly), (1...limit).map { touch("adb shell", "P\($0)") })
    }

    /// The review's cases, sent through the helper's decoder in one line
    /// each, as the bridge will send them: none is refused, so none runs
    /// unchecked.
    func testReviewCasesPassTheHelpersCheck() {
        for command in [
            "flutter run -d \"iPhone 15\"", "xcrun devicectl device process launch --device \"Ivan's iPhone\" com.a",
            "adb -s /Users/me/secret shell", "ANDROID_SERIAL=$(</x) adb shell",
            "xcrun devicectl device install /Users/me/secret/x.app --device X",
            "adb -s \(a55) uninstall com.example.a 2>&1",
            "adb uninstall \(String(repeating: "a", count: 300))",
            "adb -s \(String(repeating: "s", count: 300)) shell",
        ] {
            let found = touches(command)
            XCTAssertEqual(found.count, 1, command)
            XCTAssertTrue(found.allSatisfy { DeviceCommandParser.phrases.contains($0.what) && $0.what.count <= 64 })
        }
    }

    func testDevicectlTerminateAndSignalAreTouches() {
        XCTAssertEqual(
            touches("xcrun devicectl device process terminate --device=X --pid 4"),
            [touch("devicectl device process terminate", "X")]
        )
        XCTAssertEqual(
            touches("xcrun devicectl device process signal -d X --signal 9"),
            [touch("devicectl device process signal", "X")]
        )
        assertNoTouch("xcrun devicectl device info details --device X")
    }

    func testGradlewTasksWithProjectPrefix() {
        XCTAssertEqual(
            touches("ANDROID_SERIAL=X ./gradlew :app:connectedDebugAndroidTest"),
            [touch("gradlew connected", "X")]
        )
        XCTAssertEqual(touches("cd android && ./gradlew :app:installRelease"), [touch("gradlew install", package: true)])
        assertNoTouch("./gradlew assembleDebug")
    }

    /// An unbalanced quote falls back to a plain split on whitespace, as
    /// `shlex` failing does in the Python.
    func testUnbalancedQuoteFallsBackToWhitespace() {
        XCTAssertEqual(touches("adb shell 'echo"), [touch("adb shell")])
    }

    func testQuotesAndEscapesJoinWords() {
        XCTAssertEqual(
            touches("adb install 'my builds'/b.apk"),
            [touch("adb install", package: true, artifact: "/work/project/my builds/b.apk")]
        )
        XCTAssertEqual(
            touches("adb install my\\ builds/\"b c\".apk"),
            [touch("adb install", package: true, artifact: "/work/project/my builds/b c.apk")]
        )
    }

    func testLogcatWithoutClearIsARead() {
        assertNoTouch("adb logcat -d")
        assertNoTouch("adb -s X logcat")
    }

    /// The bridge parses while the agent waits. Each `adb` that names no
    /// phone looks for `ANDROID_SERIAL=` in the line; looked for afresh each
    /// time, a 100 KB line of them took the release bridge 25 s. Once per
    /// line, it is linear.
    ///
    /// The parse is timed by this thread's CPU time, not by the clock: under
    /// a loaded `scripts/check.sh` (load average 45, 2026-11-28) the case took
    /// 7.2 s by the clock against 0.2 s when the Mac was quiet, and the clock
    /// said 0.506 s for a parse of about 0.1 s.
    func testALongLineOfPhonelessAdbParsesQuickly() {
        for separator in ["; ", " | "] {
            let unit = "adb shell ls" + separator
            let line = String(repeating: unit, count: 100_000 / unit.utf8.count)
            let started = Self.threadCPUTime()

            let found = DeviceCommandParser.touches(in: line, cwd: cwd, environment: [:])

            let elapsed = Self.threadCPUTime() - started
            XCTAssertEqual(found, [touch("adb shell")])
            XCTAssertLessThan(elapsed, 0.5, "separator `\(separator)`")
        }
    }

    /// The CPU time this thread has spent, in seconds: time spent waiting for
    /// a core is not in it.
    private static func threadCPUTime() -> TimeInterval {
        var spent = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spent)
        return TimeInterval(spent.tv_sec) + TimeInterval(spent.tv_nsec) / 1_000_000_000
    }

    /// The line-wide serial is still found, once, for every `adb` that
    /// names no phone, before it in the line or after.
    func testTheLineSerialIsFoundForEveryAdb() {
        XCTAssertEqual(
            touches("adb shell ls; ANDROID_SERIAL=X true; adb -s Y shell ls; adb reboot"),
            [touch("adb shell", "X"), touch("adb shell", "Y"), touch("adb reboot", "X")]
        )
    }

    // MARK: - Holes of the review, closed 2026-11-27

    /// A wrapper's own options, their values and the words it takes stand
    /// between it and the tool, and do not hide the tool.
    func testAWrappersOwnWordsDoNotHideTheTool() {
        XCTAssertEqual(touches("timeout 30 adb -s X shell ls"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("timeout -s KILL -k 5 30s adb shell ls"), [touch("adb shell")])
        XCTAssertEqual(touches("gtimeout --preserve-status 1m adb reboot"), [touch("adb reboot")])
        XCTAssertEqual(touches("sudo -u bob adb root"), [touch("adb root")])
        XCTAssertEqual(touches("env -u HOME adb shell"), [touch("adb shell")])
        XCTAssertEqual(touches("nice -n 5 adb shell"), [touch("adb shell")])
        XCTAssertEqual(touches("caffeinate -i -t 600 flutter run -d X"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("stdbuf -o L adb shell"), [touch("adb shell")])
        XCTAssertEqual(touches("/usr/bin/time -o times.txt adb shell"), [touch("adb shell")])
        XCTAssertEqual(touches("exec -a probe adb shell"), [touch("adb shell")])
        XCTAssertEqual(
            touches("xcrun --sdk iphoneos devicectl device install app --device \(iPhone) A.app"),
            [touch("devicectl device install app", iPhone, package: true, artifact: "/work/project/A.app")]
        )
    }

    /// `env NAME=value` sets the variable for the tool, as a prefix does.
    func testAssignmentsAfterAWrapperAreThePrefix() {
        XCTAssertEqual(touches("env ANDROID_SERIAL=X adb shell"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env -i ANDROID_SERIAL=X FOO=1 adb shell"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("sudo ANDROID_SERIAL=X adb shell"), [touch("adb shell", "X")])
        XCTAssertEqual(
            touches("env ANDROID_SERIAL=X ./gradlew installDebug"),
            [touch("gradlew install", "X", package: true)]
        )
    }

    /// The body of a loop or a condition is a command like any other.
    func testShellKeywordsBeforeTheToolAreDropped() {
        XCTAssertEqual(
            touches("for i in 1 2; do adb -s X shell input tap 1 1; done"), [touch("adb shell", "X")]
        )
        XCTAssertEqual(touches("while true; do adb shell ls; sleep 1; done"), [touch("adb shell")])
        XCTAssertEqual(
            touches("if adb shell ls; then adb -s X reboot; elif true; then adb -s Y root; fi"),
            [touch("adb shell"), touch("adb reboot", "X"), touch("adb root", "Y")]
        )
        XCTAssertEqual(touches("until adb -s X shell true; do sleep 1; done"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("! adb shell ls"), [touch("adb shell")])
        XCTAssertEqual(touches("{ adb shell ls; }"), [touch("adb shell")])
    }

    /// A command line handed to another shell, or to `eval`, is read as a
    /// command line: its phone, its file against the directory it runs in.
    func testACommandHandedToAShellIsRead() {
        XCTAssertEqual(touches("bash -c 'adb -s X shell ls'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("sh -c \"adb shell\""), [touch("adb shell")])
        XCTAssertEqual(touches("zsh -lc 'adb reboot'"), [touch("adb reboot")])
        XCTAssertEqual(touches("bash -o pipefail -ec 'adb -s X root'"), [touch("adb root", "X")])
        XCTAssertEqual(touches("/bin/bash --login -c 'adb shell'"), [touch("adb shell")])
        XCTAssertEqual(touches("timeout 30 bash -c 'adb -s X shell ls'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("bash -c 'flutter run -d \"iPhone 15\"'"), [touch("flutter run", "iPhone 15")])
        XCTAssertEqual(
            touches("bash -c 'adb install b.apk'"),
            [touch("adb install", package: true, artifact: "/work/project/b.apk")]
        )
        XCTAssertEqual(touches("ANDROID_SERIAL=X bash -c 'adb shell'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("eval \"adb -s X reboot\""), [touch("adb reboot", "X")])
        XCTAssertEqual(touches("sudo sh -c \"bash -c 'adb -s X root'\""), [touch("adb root", "X")])
        // A shell given a script, not a command line, is the gap of scripts.
        assertNoTouch("bash deploy.sh adb")
        assertNoTouch("bash -c 'echo adb shell'")
    }

    /// A command line handed to a shell with a separator in it: the
    /// commands before the separator and after it are both seen. The part
    /// after it runs in a directory the line does not show, so its file is
    /// known only by an absolute path, and its `cd` moves nothing outside.
    func testACommandLineCutInsideQuotesIsReadOnBothSides() {
        XCTAssertEqual(
            touches("bash -c \"adb -s X shell ls; echo done\""), [touch("adb shell", "X")]
        )
        XCTAssertEqual(
            touches("sh -c 'echo start && adb -s X shell'"), [touch("adb shell", "X")]
        )
        XCTAssertEqual(
            touches("bash -c 'cd build && adb install b.apk'"), [touch("adb install", package: true)]
        )
        XCTAssertEqual(
            touches("bash -c 'cd /abs && adb install /abs/b.apk'"),
            [touch("adb install", package: true, artifact: "/abs/b.apk")]
        )
        XCTAssertEqual(
            touches("sh -c 'cd build; true'; adb install b.apk"),
            [touch("adb install", package: true, artifact: "/work/project/b.apk")]
        )
    }

    /// `adb -sSERIAL` names the phone as `-s SERIAL` does; `-t3` is a
    /// transport id as `-t 3` is.
    func testAdbOptionsWithTheirValueInOneWord() {
        let unreadable = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(touches("adb -s\(a55) shell"), [touch("adb shell", a55)])
        XCTAssertEqual(touches("adb -sX install b.apk"), [
            touch("adb install", "X", package: true, artifact: "/work/project/b.apk"),
        ])
        XCTAssertEqual(touches("adb -t3 shell"), [touch("adb shell", unreadable)])
        // After the verb they are the verb's.
        XCTAssertEqual(touches("adb shell monkey -s42"), [touch("adb shell")])
    }

    /// `flutter -dX`: Dart's `args` reads the rest of a short option's word
    /// as its value, after the verb and before it.
    func testFlutterDeviceInTheOptionsOwnWord() {
        XCTAssertEqual(touches("flutter run -d\(iPhone)"), [touch("flutter run", iPhone)])
        XCTAssertEqual(touches("flutter -dX run"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("flutter -dX run -d Y"), [touch("flutter run", "Y")])
        XCTAssertEqual(touches("flutter install -dmacos"), [])
    }

    /// `adb -e` and `adb -d` pick the one emulator or the one USB phone,
    /// which the helper has no name for: the placeholder, as a transport id.
    func testAdbEmulatorAndUsbSelectorsAreAnUnreadablePhone() {
        let unreadable = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(touches("adb -e shell"), [touch("adb shell", unreadable)])
        XCTAssertEqual(touches("adb -d reboot"), [touch("adb reboot", unreadable)])
        XCTAssertEqual(touches("adb -d install b.apk"), [
            touch("adb install", unreadable, package: true, artifact: "/work/project/b.apk"),
        ])
        XCTAssertEqual(touches("ANDROID_SERIAL=X adb -e shell"), [touch("adb shell", unreadable)])
        XCTAssertEqual(touches("adb -e devices"), [])
        XCTAssertEqual(touches("adb shell ls -d /sdcard"), [touch("adb shell")])
    }

    /// `devicectl`'s output options may stand before each of its command
    /// words, not only before `device` (`devicectl device --help` and each
    /// subcommand's, Xcode 26.5): they hide no command.
    func testDevicectlOptionsBeforeEachCommandWordAreSkipped() {
        XCTAssertEqual(
            touches("xcrun devicectl device -t 30 uninstall app --device \(iPhone) com.holder.app"),
            [touch("devicectl device uninstall app", iPhone, package: true, app: "com.holder.app")]
        )
        XCTAssertEqual(
            touches("devicectl -q device process -j out.json terminate --device X --pid 5"),
            [touch("devicectl device process terminate", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device install -v app --device X A.app"),
            [touch("devicectl device install app", "X", package: true, artifact: "/work/project/A.app")]
        )
        XCTAssertEqual(
            touches("devicectl device copy --timeout 9 to --device X --source a --destination b"),
            [touch("devicectl device copy to", "X")]
        )
        assertNoTouch("devicectl device -q info apps --device X")
    }

    /// What `devicectl device --help` lists that changes the phone besides
    /// apps and files: a reboot, a suspended or resumed process, the
    /// orientation, a posted notification. Their reads touch nothing.
    func testDevicectlRebootOrientationAndNotificationsAreTouches() {
        XCTAssertEqual(
            touches("xcrun devicectl device reboot --device X"), [touch("devicectl device reboot", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device process suspend --device X --pid 5"),
            [touch("devicectl device process suspend", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device process resume --device X --pid 5"),
            [touch("devicectl device process resume", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device orientation set --device X landscapeLeft"),
            [touch("devicectl device orientation set", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device orientation rotate --device X left"),
            [touch("devicectl device orientation rotate", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device notification post --device X --name n"),
            [touch("devicectl device notification post", "X")]
        )
        assertNoTouch("devicectl device orientation get --device X")
        assertNoTouch("devicectl device notification observe --device X --name n")
        assertNoTouch("devicectl device sysdiagnose --device X")
    }

    /// `--help` or `-h` before a `--` prints help and touches nothing. After
    /// `--` the words are the app's, and so are the words after the app
    /// `devicectl device process launch` starts: there help counts only
    /// without a phone, which the command cannot run without.
    func testHelpTouchesNothing() {
        assertNoTouch("xcrun devicectl device process launch --help")
        assertNoTouch("devicectl device install app -h")
        assertNoTouch("flutter run --help")
        assertNoTouch("flutter install -h")
        assertNoTouch("flutter run -d X --help")
        XCTAssertEqual(
            touches("devicectl device process launch --device X com.a --help"),
            [touch("devicectl device process launch", "X")]
        )
        XCTAssertEqual(
            touches("devicectl device process launch --device X com.a -- --help"),
            [touch("devicectl device process launch", "X")]
        )
        XCTAssertEqual(touches("flutter run -d X -- --help"), [touch("flutter run", "X")])
    }

    /// A `<<` the shell does not read as a heredoc swallows no lines: one in
    /// quotes, an arithmetic shift, a here-string, a comment.
    func testALessLessThatIsNoHeredocKeepsTheLinesAfterIt() {
        for first in [
            "echo \"use << to append\"",
            "echo 'a <<b'",
            "echo $((1 << x))",
            "(( n = m << k ))",
            "cat <<< \"EOF\"",
            "true # see << below",
            "echo \"one\n<< two\"",
        ] {
            XCTAssertEqual(touches(first + "\nadb -s X reboot"), [touch("adb reboot", "X")], first)
        }
    }

    /// A heredoc stays one where the shell reads it: after a quoted word, and
    /// in a command substitution inside double quotes, the commit message an
    /// agent writes.
    func testAHeredocInsideASubstitutionIsStillOne() {
        assertNoTouch("git commit -m \"$(cat <<'EOF'\nfix: adb install x.apk\nEOF\n)\"")
        assertNoTouch("echo \"x\" && cat <<EOF\nadb install x.apk\nEOF")
        XCTAssertEqual(
            touches("git commit -m \"$(cat <<'EOF'\nadb shell\nEOF\n)\"\nadb -s X reboot"),
            [touch("adb reboot", "X")]
        )
    }

    // MARK: - Wrappers the table missed, closed 2026-11-27

    /// `fvm spawn` and `fvm flavor` hand flutter the words after their own
    /// (fvm 4.2.0, `spawn_command.dart`, `flavor_command.dart`); `fvm exec`
    /// runs any command; fvm's own commands touch nothing.
    func testFvmSpawnAndFlavorRunFlutter() {
        XCTAssertEqual(touches("fvm spawn 3.24.0 run -d X"), [touch("flutter run", "X")])
        XCTAssertEqual(
            touches("fvm --verbose flavor prod install -d X"), [touch("flutter install", "X", package: true)]
        )
        XCTAssertEqual(touches("fvm flutter run -d X"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("fvm exec adb -s X shell ls"), [touch("adb shell", "X")])
        assertNoTouch("fvm use 3.24.0")
        assertNoTouch("fvm spawn")
    }

    /// `watch` hands `sh -c` its command's words joined, as procps-ng does;
    /// with `-x` it runs them as they are.
    func testWatchRunsItsCommand() {
        XCTAssertEqual(touches("watch -n 1 adb -s X shell dumpsys battery"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("watch --interval=5 -d adb shell ls"), [touch("adb shell")])
        XCTAssertEqual(
            touches("watch 'adb -s X shell ls; adb -s Y reboot'"),
            [touch("adb shell", "X"), touch("adb reboot", "Y")]
        )
        XCTAssertEqual(touches("watch -x flutter run -d \"Ivan's iPhone\""), [touch("flutter run", "Ivan's iPhone")])
        XCTAssertEqual(touches("watch -n1 -x env ANDROID_SERIAL=X adb shell"), [touch("adb shell", "X")])
    }

    /// `env -S` splits its string into the command's first words, before
    /// the words after it.
    func testEnvSplitStringIsTheCommand() {
        XCTAssertEqual(touches("env -S 'adb -s X shell ls'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env -S'ANDROID_SERIAL=X adb' shell ls"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env --split-string='flutter run' -d X"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("/usr/bin/env -i -S 'adb reboot'"), [touch("adb reboot")])
    }

    /// `-S` among other letters is read as getopt reads it: the rest of
    /// its word, or the next word, is the string; a letter before it that
    /// takes a value takes the `S` instead.
    func testEnvSplitStringAmongOtherLetters() {
        XCTAssertEqual(touches("env -iS 'adb -s X shell ls'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env -ivS'adb -s X reboot'"), [touch("adb reboot", "X")])
        XCTAssertEqual(touches("env -vi -S 'flutter run' -d X"), [touch("flutter run", "X")])
        XCTAssertEqual(touches("env -iu ANDROID_SERIAL -S 'adb -s X shell'"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env -iuS ANDROID_SERIAL=X adb shell"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("env -iPS /usr/bin adb shell"), [touch("adb shell")])
    }

    /// An option the table does not list may take a value: of the two
    /// readings, every such option a flag or every one with the word after
    /// it, the one that reaches a word the parser reads wins.
    func testAWrappersUnlistedOptionDoesNotHideTheTool() {
        XCTAssertEqual(touches("sudo -h build-host adb -s X reboot"), [touch("adb reboot", "X")])
        XCTAssertEqual(touches("/usr/bin/time -f %e adb shell ls"), [touch("adb shell")])
        XCTAssertEqual(touches("sudo -E -h build-host -u bob adb root"), [touch("adb root")])
        XCTAssertEqual(touches("gtimeout --preserve-status 1m adb reboot"), [touch("adb reboot")])
        XCTAssertEqual(touches("env -i ANDROID_SERIAL=X adb shell"), [touch("adb shell", "X")])
    }

    /// `xargs` runs the command after its own words. What it reads from its
    /// input lands in place of a replace string (`-I`, `-J`, `-i`), else at
    /// the end: a phone named there, or by a replace string, is one the
    /// bridge cannot read, and so is an app id the input may add to. adb
    /// names its phone before its verb, simctl as the verb's first word and
    /// gradlew by `ANDROID_SERIAL`, so words at the end name none of theirs;
    /// flutter, devicectl and xcodebuild read their phone option anywhere.
    func testXargsRunsItsCommand() {
        let unreadable = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(touches("xargs -n 1 adb -s X shell rm"), [touch("adb shell", "X")])
        XCTAssertEqual(touches("ls *.apk | xargs -L1 adb install"), [touch("adb install", package: true)])
        XCTAssertEqual(
            touches("adb devices | cut -f1 | xargs -I SERIAL adb -s SERIAL reboot"),
            [touch("adb reboot", unreadable)]
        )
        XCTAssertEqual(
            touches("xargs -I{} adb -s {} install a.apk"),
            [touch("adb install", unreadable, package: true, artifact: "/work/project/a.apk")]
        )
        XCTAssertEqual(touches("xargs -J % flutter run -d %"), [touch("flutter run", unreadable)])
        XCTAssertEqual(touches("xargs -I{} sh -c 'adb -s {} reboot'"), [touch("adb reboot", unreadable)])
        XCTAssertEqual(touches("xargs -P4 -I@ watch -n5 adb -s @ shell ls"), [touch("adb shell", unreadable)])
        XCTAssertEqual(touches("xargs --replace adb -s {} root"), [touch("adb root", unreadable)])
        XCTAssertEqual(touches("xargs -I{} adb -s X push {} /sdcard/"), [touch("adb push", "X")])
        XCTAssertEqual(touches("xargs -I{} adb -s X install {}.apk"), [touch("adb install", "X", package: true)])
        XCTAssertEqual(touches("xargs -I APP adb -s X uninstall APP"), [touch("adb uninstall", "X", package: true)])
        XCTAssertEqual(touches("xargs adb -s X uninstall com.a"), [touch("adb uninstall", "X", package: true)])
        XCTAssertEqual(touches("xargs flutter run"), [touch("flutter run", unreadable)])
        XCTAssertEqual(touches("xargs -0 flutter run -d X"), [touch("flutter run", unreadable)])
        XCTAssertEqual(
            touches("xargs xcrun simctl install booted"), [touch("simctl install", "booted", package: true)]
        )
        XCTAssertEqual(
            touches("xargs env ANDROID_SERIAL=X ./gradlew installDebug"), [touch("gradlew install", "X", package: true)]
        )
    }
}

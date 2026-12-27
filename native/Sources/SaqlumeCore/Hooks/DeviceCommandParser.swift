import Foundation

/// One simple command of a command line that would touch a phone, as the
/// hook bridge reads it before the command runs.
///
/// It lives in the bridge's process only. What reaches the helper is a
/// `DeviceCommandTouch`: the artifact is read for its application id there
/// and dropped, so no path leaves the bridge.
struct DeviceTouch: Hashable, Sendable {
    /// `adb shell`, `flutter run`, `devicectl device install app`: the short
    /// phrase a denial quotes back to the agent.
    let what: String
    /// The phone the command names, in whichever spelling it used; `nil`
    /// when it names none and the tool picks one itself.
    let device: String?
    /// The command installs or uninstalls an application and does nothing
    /// else to the phone: `adb install` and `uninstall`, `devicectl device
    /// install app` and `uninstall app`, `flutter install`, `gradlew install*`.
    let packageOnly: Bool
    /// The file an install names, resolved against the hook's directory and
    /// the `cd`s before it; `nil` when it names none or the directory is
    /// unknown.
    let artifact: URL?
    /// The application id the command itself names: the package an
    /// uninstall removes.
    let app: String?
}

/// Finds the simple commands of a Bash command line that touch a phone.
///
/// A port of `found_in` and `touches` from the device-lease skill's
/// `lease_guard.py`, with its rules and word lists one to one. The line is cut
/// into simple commands at `; & | ( )`, newlines, backquotes and `$(`, after
/// heredoc bodies are dropped as data. Each piece is split into words with
/// POSIX quoting (single quotes, double quotes, backslash, as Python's `shlex`
/// in POSIX mode; an unbalanced quote falls back to a plain split on
/// whitespace). `VAR=value` prefixes, shell ``keywords``, the ``wrappers``
/// with their own options and words, and options standing before the tool
/// are dropped, in any order; what remains is matched against the tools that
/// reach a phone, and a command line handed to a shell is read as a line of
/// its own. A `cd` moves the directory later relative paths resolve against;
/// a `cd -`, or a `cd` from an unknown directory, makes them unknown.
///
/// Gaps left on purpose, as in the Python:
///
/// - Scripts that call `adb` or `devicectl` inside are not seen, and a command
///   that only greps for these words goes through: only command positions are
///   matched. A shell given a script file (`bash deploy.sh`), a command line
///   held in a variable (`bash -c "$cmd"`) and one handed on deeper than
///   ``maxNesting`` shells are scripts too.
/// - Reads touch nothing: `adb devices`, `devicectl list`, `logcat` without
///   `-c`, `idevicesyslog`.
/// - The opposite gap, a false deny: the line is cut at `; & |` before quotes
///   are read, so a quoted string holding `&& adb install x.apk` reads as a
///   command. On 2026-11-02 a test loop
///   `for c in "... && adb -s X install ...";` was denied this way. Such a
///   command belongs in a script file that is then run.
/// - `ANDROID_SERIAL=` anywhere in the line names the phone of an `adb` that
///   names none itself.
/// - A wrapper missing from ``wrappers`` still hides the tool. So does a
///   wrapper's option with a value missing from its list when the value is
///   itself a word the parser reads (``reads(_:)``), and `env -S` in a
///   cluster of options (`env -iS …`).
/// - The words `xargs` reads from its input may be the tool or its verb
///   (`xargs adb`, `xargs xcrun simctl boot`): such a command is not seen.
/// - A `devicectl` output option with a value that is not in
///   ``devicectlGlobalOptionsWithValue`` (one a later Xcode adds) still hides
///   the command.
///
/// Where the port differs from the Python, it differs on purpose: everything
/// in a `DeviceTouch` but the artifact leaves the bridge for the helper, so
/// what leaves is held to known words and to the shapes the helper accepts.
///
/// - The phrase is one of ``phrases``, never a word of the command: a
///   `devicectl device` subcommand the Python would quote verbatim is cut to
///   the known part.
/// - A phone name the helper would refuse (`LeasablePhone.isPhoneName`:
///   tabs, newlines, doubled spaces or spaces at either end, over 256 bytes),
///   or one holding a path or shell syntax (`/`, `$`, `;`, a backquote),
///   becomes ``unreadablePhone``: no lease of the session covers
///   it, where `nil` would let any cover it, so the helper denies the
///   command and asks for the phone by name; an install or uninstall on it
///   is checked against every lease someone else holds. An iPhone's own name with single spaces
///   (`flutter run -d "Ivan's iPhone"`) goes as written. An empty serial
///   (`ANDROID_SERIAL= adb shell`) names no phone.
/// - An `ANDROID_SERIAL=` value found in the line ends where a simple command
///   ends (`;`, `&`, `|`, a parenthesis, a backquote), not only at whitespace.
/// - A wrapper's own options and words are skipped (`timeout 30 adb …`,
///   `sudo -u bob adb …`, `xcrun --sdk iphoneos devicectl …`), a
///   `VAR=value` after a wrapper is the command's prefix
///   (`env ANDROID_SERIAL=X adb …`), and a shell keyword before a command
///   (`do`, `then`, `!`) is dropped: the Python sees none of these commands.
///   An option missing from a wrapper's list takes the word after it when
///   only that reading reaches a word the parser reads
///   (`sudo -h host adb …`).
/// - `fvm spawn <version>` and `fvm flavor <flavor>` run flutter, `fvm exec`
///   the command after it; `watch` and `env -S` hand on a command line, read
///   as a shell's `-c` is; `xargs` runs its command, and a phone the words
///   it reads may name, in place of its replace string or at the end of a
///   tool of ``phoneAnywhere``, is ``unreadablePhone``, an app id they may
///   add to is unknown, and so is a file named by its replace string
///   (`Feed`). The Python sees none of these commands.
/// - A command line handed to `sh`, `bash`, `zsh`, `dash` or `ksh` with
///   `-c`, or to `eval`, is read as a line, with the shell's prefixes and
///   the line's `ANDROID_SERIAL=` as its environment. A piece the line was
///   cut into inside quotes, most likely a part of such a command line,
///   runs where the line does not show: its relative paths are unknown,
///   and its `cd` moves nothing. A piece split on whitespace has the quotes
///   at its words' ends trimmed off.
/// - `adb` reads `-s` only before its verb (`adb shell monkey -s 42` names no
///   phone), `-sSERIAL` as `-s SERIAL`, and skips the values of
///   ``adbOptionsWithValue`` there; with no phone in the line,
///   `ANDROID_SERIAL` from `environment` names it. A transport id there
///   (`adb -t 3 shell`, `-t3`), `-e` (the one emulator) or `-d` (the one USB
///   phone) picks a phone the helper has no name for, so the phone is
///   ``unreadablePhone``.
/// - `flutter`'s global options before its verb are skipped, with the
///   values of ``flutterGlobalOptionsWithValue``, and `-d`/`--device-id`
///   among them names the phone: `flutter -d X run` is seen. `-dX` names it
///   too, as Dart's `args` reads a short option. A `-d` after the verb wins
///   over one before it. `-d all` is every device flutter sees, so the
///   command names no phone, not one called `all`.
/// - Shell redirections (`2>&1`, `> /dev/null`) are dropped before an
///   install's file or an uninstall's id is picked, and the id must have the
///   shape of an application id
///   (``AppIdentifierReader/isAppIdentifier(_:)``); anything else is unknown.
/// - `devicectl`'s output options before each of its command words are
///   skipped, with the values of ``devicectlGlobalOptionsWithValue``:
///   `xcrun devicectl -t 30 device uninstall app …` and
///   `devicectl device -t 30 uninstall app …` are seen, where the Python
///   sees no command. A reboot, a suspended or resumed process, a set or
///   rotated orientation and a posted notification are touches too.
/// - `--help` or `-h` before a `--` is help and touches nothing: anywhere
///   for `flutter`, as Dart's `args` reads it, and for `devicectl` only on a
///   command that names no phone, as `process launch` hands the words after
///   its app to the app.
/// - A heredoc is read only where the shell reads one, among commands: a
///   `<<` in quotes, in arithmetic (`$((1 << n))`), after a comment's `#`
///   or as a here-string's `<<<` drops no lines. Quotes and substitutions
///   open on one line carry over to the next.
/// - An uninstall's id is its one word left after options and their values
///   (`--user`, ``devicectlOptionsWithValue``): with none or several left the
///   id is unknown, where the Python takes the last.
/// - The same touch twice is sent once, and a line is held to
///   `DeviceCommandCheck.maxTouches` touches (``touches(in:cwd:environment:)``).
/// - `~` and a bare `cd` read `HOME` from `environment`, not from the
///   process; without it, and for `~user`, the path is unknown. The parser
///   never touches the file system.
/// - iOS simulators, leased since 2026-11-06 and absent from the Python:
///   `simctl <verb> <device>` for each verb of ``simctlTouch``, the device
///   being the first word after the verb's options (`booted` goes as
///   written, and the helper reads it); `all`, or several devices, is
///   ``unreadablePhone``. An `xcodebuild -destination` names its phone by
///   `id=` or `name=`, a simulator's as a phone's.
enum DeviceCommandParser {
    /// Every phrase a touch may carry: the only words of the command that
    /// leave the bridge.
    static let phrases: Set<String> = ([
        "devicectl device install app", "devicectl device uninstall app",
        "devicectl device copy to", "devicectl device copy from",
        "devicectl device process launch", "devicectl device process terminate",
        "devicectl device process signal", "devicectl device process suspend", "devicectl device process resume",
        "devicectl device reboot", "devicectl device orientation set", "devicectl device orientation rotate",
        "devicectl device notification post",
        "devicectl device install", "devicectl device uninstall", "devicectl device copy",
        "flutter run", "flutter install", "flutter drive", "flutter attach",
        "adb install", "adb install-multiple", "adb uninstall", "adb shell", "adb push", "adb exec-out",
        "adb reboot", "adb root", "adb remount", "adb logcat -c",
        "xcodebuild -destination id=…", "xcodebuild -destination name=…",
        "gradlew connected", "gradlew install",
        overflowPhrase,
    ] as Set<String>).union(simctlTouch.map { "simctl \($0)" })
    /// The phrase of the touch that stands for every touch past the first
    /// `DeviceCommandCheck.maxTouches - 1` of a line, on ``unreadablePhone``,
    /// so no lease covers it and the line is denied whole rather than sent
    /// in part. The denial quotes it back: the agent splits the line.
    static let overflowPhrase = "too many phone commands in one line"
    /// The phone a command names when its name cannot leave the bridge as
    /// written. It is a valid phone name that no phone has.
    static let unreadablePhone = "unreadable-phone"

    /// A word that runs the command after it, and what of its own stands
    /// between them: options, each one of ``optionsWithValue`` with the
    /// word after it, and then ``operands`` words (`timeout`'s duration).
    struct Wrapper: Sendable {
        let optionsWithValue: Set<String>
        let operands: Int

        init(_ optionsWithValue: Set<String> = [], operands: Int = 0) {
            self.optionsWithValue = optionsWithValue
            self.operands = operands
        }

        /// The index of the first word after this wrapper's own, its
        /// options starting at `start`. An option missing from
        /// ``optionsWithValue`` is read as one taking no value, unless only
        /// reading every such option with the word after it as its value
        /// reaches a word the parser reads (``reads(_:)``): `sudo -h host adb`.
        func end(in words: [String], from start: Int) -> Int {
            let flags = end(in: words, from: start, unlistedTakeValues: false)
            guard flags < words.count, !DeviceCommandParser.reads(words[flags]) else { return flags }
            let valued = end(in: words, from: start, unlistedTakeValues: true)
            return valued < words.count && DeviceCommandParser.reads(words[valued]) ? valued : flags
        }

        private func end(in words: [String], from start: Int, unlistedTakeValues: Bool) -> Int {
            var index = start
            while index < words.count, words[index].hasPrefix("-"), words[index] != "-" {
                let word = words[index]
                if word == "--" {
                    index += 1
                    break
                }
                let unlisted = unlistedTakeValues && !word.contains("=")
                    && index + 1 < words.count && !words[index + 1].hasPrefix("-")
                index += optionsWithValue.contains(word) || unlisted ? 2 : 1
            }
            return min(index + operands, words.count)
        }
    }

    /// Words that run the command after them, by their basename, with the
    /// options that take a value: from `man` on macOS 26 (`env`, `time`,
    /// `nice`, `caffeinate`, `stdbuf`, `arch`, `sudo` with its long forms)
    /// and `xcrun --help`, and from GNU coreutils for `timeout`, which macOS
    /// lacks, and for GNU's `env` and `nice`. `sudo`'s `-r` and `-t` are
    /// SELinux's. `xargs` has the options of macOS's and of GNU findutils',
    /// whose `-e`, `-i` and `-l` take a value only in their own word; `watch`
    /// those of procps-ng, which macOS lacks. `fvm`, `watch` and `env -S` are
    /// read further in ``segments(_:)``.
    static let wrappers: [String: Wrapper] = [
        "xargs": Wrapper([
            "-E", "-I", "-J", "-L", "-n", "-P", "-R", "-S", "-s", "-a", "-d",
            "--arg-file", "--delimiter", "--max-args", "--max-procs", "--max-chars", "--process-slot-var",
        ]),
        "watch": Wrapper(["-n", "--interval", "-q", "--equexit"]),
        "rtk": Wrapper(), "proxy": Wrapper(), "fvm": Wrapper(), "command": Wrapper(), "nohup": Wrapper(),
        "xcrun": Wrapper(["--sdk", "-sdk", "--toolchain", "-toolchain"]),
        "env": Wrapper(["-u", "--unset", "-C", "--chdir", "-P", "-S", "--split-string"]),
        "time": Wrapper(["-o"]),
        "exec": Wrapper(["-a"]),
        "sudo": Wrapper([
            "-u", "--user", "-g", "--group", "-C", "--close-from", "-D", "--chdir", "-p", "--prompt",
            "-R", "--chroot", "-T", "--command-timeout", "-U", "--other-user", "-r", "--role", "-t", "--type",
        ]),
        "timeout": Wrapper(["-s", "--signal", "-k", "--kill-after"], operands: 1),
        "gtimeout": Wrapper(["-s", "--signal", "-k", "--kill-after"], operands: 1),
        "nice": Wrapper(["-n", "--adjustment"]),
        "caffeinate": Wrapper(["-t", "-w"]),
        "stdbuf": Wrapper(["-e", "-i", "-o", "--error", "--input", "--output"]),
        "gstdbuf": Wrapper(["-e", "-i", "-o", "--error", "--input", "--output"]),
        "arch": Wrapper(["-arch", "-d", "-e"]),
        // The queue of heavy runs sends a command that touches a phone here
        // itself: its refusal says to repeat it under `saqlume-run`.
        LoadRunWatch.wrapperName: Wrapper([
            "--label", "--class", "--owner", "--ready", "--notes", "--log", "--command", "--queue",
        ]),
    ]

    /// Whether `word` runs `saqlume-run`: by its name, or by the variable
    /// its sessions are given for it.
    static func isRunWrapper(_ word: String) -> Bool {
        basename(word) == LoadRunWatch.wrapperName || word == "$SAQLUME_RUN_BIN" || word == "${SAQLUME_RUN_BIN}"
            || word.hasPrefix("${SAQLUME_RUN_BIN:")
    }

    /// Where the command begins in `raw`, words with their quotes left on,
    /// when they start with `saqlume-run --queue`; nil when they do not.
    static func queueWrapperEnd(_ raw: [String]) -> Int? {
        guard let first = raw.first, let word = shellWords(first)?.first, isRunWrapper(word),
              let end = wrappers[LoadRunWatch.wrapperName]?.end(in: raw, from: 1), end < raw.count,
              LoadRunWatch.namesAQueue(raw[1..<end])
        else { return nil }
        return end
    }

    /// The name `word` stands under in ``wrappers``.
    private static func wrapperName(_ word: String) -> String {
        isRunWrapper(word) ? LoadRunWatch.wrapperName : basename(word)
    }

    /// Shell words that stand before a command in a loop, a condition or a
    /// group.
    static let keywords: Set<String> = ["if", "then", "elif", "else", "while", "until", "do", "!", "{"]
    /// Shells whose `-c` runs the first word after their options as a
    /// command line.
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh"]
    /// The tools ``rawTouch(_:prefix:lineSerial:environment:)`` reads, by
    /// their basename.
    static let tools: Set<String> = ["adb", "flutter", "devicectl", "xcodebuild", "simctl", "gradlew"]
    /// The tools of ``tools`` that read their phone option anywhere among
    /// their words, so words `xargs` adds at the end may name the phone:
    /// adb names its phone before its verb, simctl in the verb's first word
    /// and gradlew by `ANDROID_SERIAL`.
    static let phoneAnywhere: Set<String> = ["flutter", "devicectl", "xcodebuild"]

    /// Whether `word`, where a command starts, is one this parser does
    /// something with: a tool of ``tools``, a wrapper, a shell, `eval` or a
    /// `VAR=value`.
    static func reads(_ word: String) -> Bool {
        let name = basename(word)
        return tools.contains(name) || wrappers[wrapperName(word)] != nil || shells.contains(name) || word == "eval"
            || assignmentSplit(word) != nil
    }
    /// Their long options that take a value; `-o` and `-O`, alone or in a
    /// cluster, take one too.
    static let shellOptionsWithValue: Set<String> = ["--rcfile", "--init-file"]
    /// How many shells deep a command line handed on (`bash -c`, `eval`)
    /// is read; deeper ones are not.
    static let maxNesting = 4
    /// `flutter -d` targets that are this Mac or a browser, not a phone.
    static let desktop: Set<String> = ["macos", "linux", "windows", "chrome", "web-server", "edge"]
    /// `adb` verbs that change something on the phone.
    static let adbTouch: Set<String> = [
        "install", "install-multiple", "uninstall", "shell", "push", "exec-out", "reboot", "root", "remount",
    ]
    /// `simctl` verbs that do something to a simulator or in it, from
    /// `simctl help` (Xcode 26.5). Its reads (`list`, `listapps`, `appinfo`,
    /// `get_app_container`, `getenv`, `pbpaste`, `diagnose`, `help`) are not
    /// here, nor what makes, pairs or upgrades simulators rather than uses
    /// one (`create`, `clone`, `pair`, `runtime`, `upgrade`).
    static let simctlTouch: Set<String> = [
        "addmedia", "boot", "delete", "erase", "icloud_sync", "install", "install_app_data", "io",
        "keychain", "launch", "location", "logverbose", "openurl", "pbcopy", "privacy", "push",
        "rename", "shutdown", "spawn", "status_bar", "terminate", "ui", "uninstall",
    ]
    /// `simctl` verbs that take several devices or `all`.
    static let simctlSeveral: Set<String> = ["delete", "erase", "shutdown"]
    /// `adb`'s own options that take a value, besides `-s`: server host and
    /// port, transport id, server socket, the one device a server serves.
    static let adbOptionsWithValue: Set<String> = ["-H", "-P", "-t", "-L", "--one-device"]
    /// `devicectl device uninstall app`'s options that take a value
    /// (`xcrun devicectl device uninstall app --help`, Xcode 26): the device,
    /// the timeout and the two output files.
    static let devicectlOptionsWithValue: Set<String> = [
        "--device", "-d", "--timeout", "-t", "--json-output", "-j", "--log-output", "-l",
    ]
    /// `devicectl`'s output options that take a value, which may stand
    /// before each of its command words (`xcrun devicectl --help`,
    /// `devicectl device --help` and each subcommand's, Xcode 26.5): the
    /// timeout and the two output files. Its other such options (`-v`, `-q`,
    /// `--version`, `-h`) are flags.
    static let devicectlGlobalOptionsWithValue: Set<String> = [
        "--timeout", "-t", "--json-output", "-j", "--log-output", "-l",
    ]
    /// `devicectl device process` verbs that do something to a process,
    /// from `devicectl device process --help` (Xcode 26.5).
    static let devicectlProcessTouch: Set<String> = ["launch", "terminate", "signal", "suspend", "resume"]
    /// `flutter`'s global options that take a value, which may stand before
    /// its verb (`flutter --help -v`, Flutter 3.47): the device, the wrap
    /// column, the package config, the local engine and web SDK, the debug
    /// log directory. Its other global options are flags.
    static let flutterGlobalOptionsWithValue: Set<String> = [
        "-d", "--device-id", "--wrap-column", "--packages",
        "--local-engine-src-path", "--local-engine", "--local-engine-host", "--local-web-sdk",
        "--debug-logs-dir",
    ]

    /// The phone-touching simple commands of `command`, in order, each
    /// distinct one once.
    ///
    /// `cwd` is the directory the hook fired in; `environment` supplies
    /// `HOME` for `~` and a bare `cd`, and `ANDROID_SERIAL` for an `adb` whose
    /// line names no phone. Never more than `DeviceCommandCheck.maxTouches`:
    /// past that, the first `maxTouches - 1` and one ``overflowPhrase`` touch
    /// on ``unreadablePhone``, which the helper denies, where a longer list
    /// would have the whole check refused and the command let go.
    static func touches(in command: String, cwd: URL?, environment: [String: String] = [:]) -> [DeviceTouch] {
        var seen = Set<DeviceTouch>()
        let distinct = allTouches(in: command, directory: cwd?.path, environment: environment, depth: 0)
            .filter { seen.insert($0).inserted }
        let limit = DeviceCommandCheck.maxTouches
        guard distinct.count > limit else { return distinct }
        return Array(distinct.prefix(limit - 1)) + [DeviceTouch(
            what: overflowPhrase, device: unreadablePhone, packageOnly: false, artifact: nil, app: nil
        )]
    }

    /// The touches of `command` run in `start`. A command line it hands to
    /// a shell or to `eval` is read the same way, in the directory of the
    /// command that hands it on and with that command's environment, its
    /// `cd`s moving nothing outside it, and no deeper than ``maxNesting``.
    private static func allTouches(
        in command: String, directory start: String?, environment: [String: String], depth: Int
    ) -> [DeviceTouch] {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 }
        var directory = start
        var found: [DeviceTouch] = []
        // The line's `ANDROID_SERIAL=`, looked for once and only when an
        // `adb` names no phone: looked for afresh per `adb`, a long line of
        // them was quadratic in the line, and the agent waits on the parse.
        var lineSerial: String??
        let serialOfLine: () -> String? = {
            if let known = lineSerial { return known }
            let value = serialAssignment(in: command)
            lineSerial = .some(value)
            return value
        }
        for segment in segments(command) {
            let words = segment.words
            // A piece of a string runs where the line does not show: its
            // relative paths are unknown, and its `cd` moves nothing here.
            let here = segment.inString ? nil : directory
            if let script = segment.script {
                guard depth < maxNesting else { continue }
                // The shell inherits the line's serial as its environment,
                // under the variables its own command sets.
                var inner = environment
                if let serial = serialOfLine() { inner["ANDROID_SERIAL"] = serial }
                inner.merge(segment.prefix) { $1 }
                let inside = allTouches(in: script, directory: here, environment: inner, depth: depth + 1)
                found += segment.feed.map { feed in inside.map { fed($0, by: feed) } } ?? inside
                continue
            }
            if words[0] == "cd" {
                guard !segment.inString else { continue }
                let target = words.count > 1 ? words[1] : home
                if let current = directory, let target, target != "-", let expanded = expandUser(target, home: home) {
                    directory = join(current, expanded)
                } else {
                    directory = nil
                }
                continue
            }
            guard let raw = rawTouch(
                words, prefix: segment.prefix, lineSerial: serialOfLine, environment: environment
            ) else {
                continue
            }
            var artifact: URL?
            if let path = raw.artifact, !path.isEmpty, let expanded = expandUser(path, home: home) {
                if expanded.hasPrefix("/") {
                    artifact = URL(fileURLWithPath: normalize(expanded), isDirectory: false)
                } else if let here {
                    artifact = URL(fileURLWithPath: join(here, expanded), isDirectory: false)
                }
            }
            let touch = DeviceTouch(
                what: raw.what,
                device: raw.device.flatMap(phoneName),
                packageOnly: raw.packageOnly,
                artifact: artifact,
                app: raw.app.flatMap { AppIdentifierReader.isAppIdentifier($0) ? $0 : nil }
            )
            found.append(segment.feed.map { fed(touch, by: $0) } ?? touch)
        }
        return found
    }

    /// The phone as it may leave the bridge: `nil` for an empty name,
    /// ``unreadablePhone`` for one the helper would refuse
    /// (`LeasablePhone.isPhoneName`, the check every phone route holds a name
    /// to) or one holding a path or shell syntax. `Ivan's iPhone`,
    /// `iPhone 15` and `iPhone (Ivan)` go as written: a parenthesis that
    /// reaches a name was quoted or escaped, as ``pieces(_:)`` cuts at a
    /// bare one.
    private static func phoneName(_ name: String) -> String? {
        if name.isEmpty { return nil }
        let refused = !LeasablePhone.isPhoneName(name) || name.contains(where: { "/$;`".contains($0) })
        return refused ? unreadablePhone : name
    }

    // MARK: - Cutting the line

    /// `strip_heredocs`: drops heredoc bodies. They are data (a script, a
    /// commit message, a file), and their words would otherwise read as
    /// commands.
    static func stripHeredocs(_ command: String) -> String {
        takeHeredocs(command, marked: false).command
    }

    /// What stands between a heredoc's tag and the number of its body in a
    /// command ``takeHeredocs(_:marked:)`` read.
    static let heredocMark: Character = "\u{1}"

    /// [command] without its heredoc bodies, and the bodies in order. With
    /// [marked] each tag is followed by ``heredocMark`` and its body's number:
    /// the commands are read in another order than their bodies stand in, and
    /// two bodies of one tag are common.
    static func takeHeredocs(_ command: String, marked: Bool = true) -> (command: String, bodies: [String]) {
        let lines = split(command, at: "\n")
        var out: [String] = []
        var bodies: [String] = []
        var context: [ShellContext] = []
        var index = 0
        while index < lines.count {
            let tags = heredocTags(in: lines[index], context: &context)
            var line = Array(lines[index].unicodeScalars)
            if marked {
                for (number, tag) in tags.enumerated().reversed() {
                    let mark = "\(heredocMark)\(bodies.count + number)"
                    line.insert(contentsOf: mark.unicodeScalars, at: min(tag.end, line.count))
                }
            }
            out.append(marked && !tags.isEmpty ? String(String.UnicodeScalarView(line)) : lines[index])
            index += 1
            for (tag, _) in tags {
                let start = index
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespacesAndNewlines) != tag {
                    index += 1
                }
                bodies.append(lines[start..<index].joined(separator: "\n"))
                // Past the closing tag; a tag that never closes takes the rest.
                index = min(index + 1, lines.count)
            }
        }
        return (out.joined(separator: "\n"), bodies)
    }

    /// What the shell is inside at a point of the line, innermost last; an
    /// empty stack is the line's own commands.
    private enum ShellContext {
        /// `$(…)` or `(…)`: commands again.
        case substitution
        /// `` `…` ``: commands again.
        case backquote
        /// `'…'`: no escapes.
        case single
        /// `$'…'`: a backslash escapes.
        case ansiC
        /// `"…"`: a backslash escapes, `$(` and `` ` `` open commands.
        case double
        /// `$((…))` or `((…))`: `<<` is a shift.
        case arithmetic
        /// A `(` inside arithmetic.
        case arithmeticParenthesis
    }

    /// The tags of the heredocs `line` opens, left to right, each with where
    /// it ends in the line's scalars: each
    /// `<<-?\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\1` that stands among commands,
    /// where the shell reads a heredoc. One in quotes, in arithmetic, after
    /// a comment's `#` or a here-string's `<<<` is none. `context` is what
    /// the line starts inside, and on return what the next line does.
    private static func heredocTags(
        in line: String, context: inout [ShellContext]
    ) -> [(tag: String, end: Int)] {
        let scalars = Array(line.unicodeScalars)
        func at(_ index: Int) -> Unicode.Scalar? { index < scalars.count ? scalars[index] : nil }
        var tags: [(tag: String, end: Int)] = []
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            switch context.last {
            case .single:
                if scalar == "'" { context.removeLast() }
                index += 1
            case .ansiC:
                if scalar == "\\" {
                    index += 2
                    continue
                }
                if scalar == "'" { context.removeLast() }
                index += 1
            case .double:
                if scalar == "\\" {
                    index += 2
                } else if scalar == "\"" {
                    context.removeLast()
                    index += 1
                } else if scalar == "$", at(index + 1) == "(" {
                    let arithmetic = at(index + 2) == "("
                    context.append(arithmetic ? .arithmetic : .substitution)
                    index += arithmetic ? 3 : 2
                } else if scalar == "`" {
                    context.append(.backquote)
                    index += 1
                } else {
                    index += 1
                }
            case .arithmetic, .arithmeticParenthesis:
                if scalar == "(" {
                    context.append(.arithmeticParenthesis)
                    index += 1
                } else if scalar == ")", context.last == .arithmeticParenthesis {
                    context.removeLast()
                    index += 1
                } else if scalar == ")" {
                    context.removeLast()
                    index += at(index + 1) == ")" ? 2 : 1
                } else {
                    index += 1
                }
            case nil, .substitution, .backquote:
                let wordStart = index == 0 || " \t;&|(".unicodeScalars.contains(scalars[index - 1])
                if scalar == "\\" {
                    index += 2
                } else if scalar == "#", wordStart {
                    return tags // a comment, to the end of the line
                } else if scalar == "'" {
                    context.append(.single)
                    index += 1
                } else if scalar == "$", at(index + 1) == "'" {
                    context.append(.ansiC)
                    index += 2
                } else if scalar == "\"" {
                    context.append(.double)
                    index += 1
                } else if scalar == "`" {
                    if context.last == .backquote { context.removeLast() } else { context.append(.backquote) }
                    index += 1
                } else if scalar == "$", at(index + 1) == "(" {
                    let arithmetic = at(index + 2) == "("
                    context.append(arithmetic ? .arithmetic : .substitution)
                    index += arithmetic ? 3 : 2
                } else if scalar == "(" {
                    let arithmetic = at(index + 1) == "("
                    context.append(arithmetic ? .arithmetic : .substitution)
                    index += arithmetic ? 2 : 1
                } else if scalar == ")" {
                    if context.last == .substitution { context.removeLast() }
                    index += 1
                } else if scalar == "<", at(index + 1) == "<", at(index + 2) == "<" {
                    index += 3 // a here-string
                } else if scalar == "<", at(index + 1) == "<" {
                    if let (tag, end) = heredocTag(scalars, after: index + 2) {
                        tags.append((tag, end))
                        index = end
                    } else {
                        index += 2
                    }
                } else {
                    index += 1
                }
            }
        }
        return tags
    }

    /// The tag of `-?\s*(['"]?)([A-Za-z_][A-Za-z0-9_]*)\1` from `start`, and
    /// where it ends.
    private static func heredocTag(_ scalars: [Unicode.Scalar], after start: Int) -> (String, Int)? {
        var position = start
        if position < scalars.count, scalars[position] == "-" { position += 1 }
        while position < scalars.count, scalars[position].properties.isWhitespace { position += 1 }
        var quote: Unicode.Scalar?
        if position < scalars.count, scalars[position] == "'" || scalars[position] == "\"" {
            quote = scalars[position]
            position += 1
        }
        let tagStart = position
        guard position < scalars.count, isTagHead(scalars[position]) else { return nil }
        position += 1
        while position < scalars.count, isTagHead(scalars[position]) || ("0"..."9").contains(scalars[position]) {
            position += 1
        }
        let tagEnd = position
        if let quote {
            guard position < scalars.count, scalars[position] == quote else { return nil }
            position += 1
        }
        var tag = String.UnicodeScalarView()
        tag.append(contentsOf: scalars[tagStart..<tagEnd])
        return (String(tag), position)
    }

    private static func isTagHead(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || scalar == "_"
    }

    /// One simple command of a line, as ``segments(_:)`` reads it.
    struct Segment {
        /// Its words from the tool on.
        let words: [String]
        /// The `VAR=value` prefixes it set, those after a wrapper among
        /// them, in order: a shell sets each before it reads the next, as in
        /// `D=/tmp F="$D/x"`.
        let assignments: [(name: String, value: String)]
        /// What ``assignments`` leave set, by name.
        var prefix: [String: String] {
            Dictionary(assignments.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        }
        /// The line was cut inside quotes before it: it is a piece of a
        /// string, most likely a command line handed to a shell, and runs in
        /// a directory the line does not show.
        let inString: Bool
        /// The command line it hands to a shell (`bash -c`), to `eval`, to
        /// `watch` or as `env -S`, to be read as a line of its own.
        let script: String?
        /// What an `xargs` before it adds to its words from its input.
        var feed: Feed?
        /// Whether it runs under `saqlume-run`, with a place of its own.
        var queued = false
        /// The folders its wrappers go to before they run it (`env -C`,
        /// `sudo -D`), in order, as written.
        var folders: [String] = []
    }

    /// The words `xargs` reads from its input and adds to its command's:
    /// in place of each of `replace` (`-I`, `-J`, `-i`), or at the end when
    /// there is none.
    struct Feed: Equatable {
        let replace: [String]
    }

    /// `segments`: the simple commands, each as its words after `VAR=value`
    /// prefixes, shell ``keywords``, ``wrappers`` with their own words, and
    /// leading options, in any order, with the prefixes it set. `fvm spawn`
    /// and `fvm flavor` become the `flutter` they run; `watch` and `env -S`
    /// hand on a command line, as a shell's `-c` does.
    static func segments(_ command: String) -> [Segment] {
        pieces(withoutRunLabels(stripHeredocs(command))).compactMap { part, inString in
            let segment = segment(part, inString: inString)
            return segment.words.isEmpty ? nil : segment
        }
    }

    /// `command` with each `--label` of `saqlume-run` made a plain word. A
    /// label is free text, and ``pieces(_:)`` cuts inside quotes too: the `&`
    /// of `--label "build & test"` parted the command from its wrapper. One
    /// with a substitution is left, for that runs a command.
    private static func withoutRunLabels(_ command: String) -> String {
        guard command.contains(LoadRunWatch.wrapperName) || command.contains("SAQLUME_RUN_BIN") else { return command }
        var out = ""
        var rest = Substring(command)
        while let option = rest.range(of: "--label") {
            out += rest[..<option.upperBound]
            rest = rest[option.upperBound...]
            let blank = rest.prefix { $0 == " " || $0 == "\t" }
            guard !blank.isEmpty else { continue }
            let label = labelWord(rest.dropFirst(blank.count))
            guard !label.isEmpty, !label.contains("`"), !label.contains("$(") else { continue }
            out += blank + "label"
            rest = rest[label.endIndex...]
        }
        return out + rest
    }

    /// The word `text` starts with, its quotes and escapes in it; empty when
    /// a quote in it does not end.
    private static func labelWord(_ text: Substring) -> Substring {
        var quote: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "\\", quote != "'" {
                index = text.index(after: index)
                guard index < text.endIndex else { break }
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character.isWhitespace || ";&|()".contains(character) {
                break
            }
            index = text.index(after: index)
        }
        return quote == nil ? text[..<index] : text.prefix(0)
    }

    /// One piece of a line as a simple command; no words for one that only
    /// sets variables or holds nothing. ``HeavyRunParser`` cuts its lines
    /// otherwise and reads their pieces by this too.
    static func segment(_ part: String, inString: Bool) -> Segment {
        let quoted = shellWords(part)
        var words = quoted ?? whitespaceWords(part)
        var assignments: [(name: String, value: String)] = []
        var script: String?
        var feed: Feed?
        var queued = false
        var folders: [String] = []
        var index = 0
        reading: while index < words.count {
            let word = words[index]
            let name = wrapperName(word)
            if let equals = assignmentSplit(word) {
                assignments.append((String(word[..<equals]), String(word[word.index(after: equals)...])))
                index += 1
            } else if keywords.contains(word) || (word.hasPrefix("-") && word != "-") {
                index += 1
            } else if name == "fvm" {
                index = fvmEnd(&words, from: index + 1)
            } else if name == "watch", let watch = wrappers[name] {
                let end = watch.end(in: words, from: index + 1)
                script = watchScript(own: words[(index + 1)..<end], command: words[end...])
                break reading
            } else if name == "env", let split = envSplit(words, from: index + 1) {
                folder(of: name, own: words[(index + 1)..<split.end]).map { folders.append($0) }
                script = ([split.string] + words[split.end...].map(quotedWord)).joined(separator: " ")
                break reading
            } else if let wrapper = wrappers[name] {
                let end = wrapper.end(in: words, from: index + 1)
                if name == "xargs" {
                    feed = Feed(replace: replaceStrings(Array(words[(index + 1)..<end])) + (feed?.replace ?? []))
                }
                // In a project's queue it is in no queue of heavy runs.
                if name == LoadRunWatch.wrapperName, !LoadRunWatch.namesAQueue(words[(index + 1)..<end]) { queued = true }
                folder(of: name, own: words[(index + 1)..<end]).map { folders.append($0) }
                index = end
            } else {
                break
            }
        }
        words.removeFirst(index)
        if script == nil, words.first == "eval" {
            let rest = words.dropFirst()
            script = (rest.first == "--" ? rest.dropFirst() : rest).joined(separator: " ")
        } else if script == nil, let tool = words.first, shells.contains(basename(tool)) {
            script = shellScript(words, whole: quoted != nil)
        }
        return Segment(
            words: words, assignments: assignments, inString: inString, script: script, feed: feed, queued: queued,
            folders: folders)
    }

    /// The folder `env` or `sudo` goes to before it runs its command, among
    /// its `own` words: `-C dir`, `-Cdir`, `--chdir=dir` or `--chdir dir`,
    /// `-D` for `sudo`. The letters are read as getopt reads them.
    private static func folder(of name: String, own: ArraySlice<String>) -> String? {
        guard let letter: Character = ["env": "C", "sudo": "D"][name], let wrapper = wrappers[name] else { return nil }
        var found: String?
        var index = own.startIndex
        while index < own.endIndex, own[index] != "--" {
            let word = own[index]
            index += 1
            let next = index < own.endIndex ? own[index] : nil
            if word == "--chdir" {
                found = next
                index += 1
            } else if word.hasPrefix("--chdir=") {
                found = String(word.dropFirst("--chdir=".count))
            } else if word.hasPrefix("--") {
                index += wrapper.optionsWithValue.contains(word) ? 1 : 0
            } else if let at = word.dropFirst().firstIndex(where: { wrapper.optionsWithValue.contains("-\($0)") }) {
                let rest = word[word.index(after: at)...]
                if word[at] == letter { found = rest.isEmpty ? next : String(rest) }
                index += rest.isEmpty ? 1 : 0
            }
        }
        return found
    }

    /// The index of the word fvm runs, its options starting at `start`.
    /// `fvm spawn <version>` and `fvm flavor <flavor>` hand flutter the words
    /// after the version or the flavor, and that word becomes `flutter`;
    /// `fvm exec` runs the command after it; anything else is fvm's own
    /// command, `fvm flutter` among them.
    private static func fvmEnd(_ words: inout [String], from start: Int) -> Int {
        var index = start
        while index < words.count, words[index].hasPrefix("-"), words[index] != "-" {
            index += 1
        }
        guard index < words.count else { return index }
        switch words[index] {
        case "spawn", "flavor":
            guard index + 1 < words.count else { return words.count }
            words[index + 1] = "flutter"
            return index + 1
        case "exec":
            return index + 1
        default:
            return index
        }
    }

    /// The command line `watch` runs: procps-ng joins its command's words
    /// for `sh -c`, and with `-x` runs them as they are, here quoted back.
    /// `nil` when there is none.
    private static func watchScript(own: ArraySlice<String>, command: ArraySlice<String>) -> String? {
        guard !command.isEmpty else { return nil }
        let exec = own.contains { word in
            word == "--exec" || (word.hasPrefix("-") && !word.hasPrefix("--") && word.dropFirst().contains("x"))
        }
        return exec ? command.map(quotedWord).joined(separator: " ") : command.joined(separator: " ")
    }

    /// `env -S`'s string, among env's options from `start`, and the index of
    /// the word after it: `-S string`, `-Sstring`, `--split-string string`
    /// or `--split-string=string`, and `-S` among other letters (`-iS
    /// string`). env splits the string into the command's first words,
    /// before the words after it.
    ///
    /// Letters are read as getopt reads them, in env on macOS 26 and in GNU's:
    /// one that takes a value (``envLettersWithValue``) takes the rest of its
    /// word, or the next word when nothing is left, so `-uS` unsets `S` and
    /// splits nothing.
    private static func envSplit(_ words: [String], from start: Int) -> (string: String, end: Int)? {
        let others = wrappers["env"]?.optionsWithValue ?? []
        var index = start
        while index < words.count, words[index].hasPrefix("-"), words[index] != "-", words[index] != "--" {
            let word = words[index]
            if word == "--split-string" {
                return index + 1 < words.count ? (words[index + 1], index + 2) : nil
            }
            if word.hasPrefix("--split-string=") {
                return (String(word.dropFirst("--split-string=".count)), index + 1)
            }
            if word.hasPrefix("--") {
                index += others.contains(word) ? 2 : 1
                continue
            }
            var letters = word.dropFirst()
            var step = 1
            while let letter = letters.first {
                letters = letters.dropFirst()
                guard envLettersWithValue.contains(letter) else { continue }
                if letter == "S" {
                    if !letters.isEmpty { return (String(letters), index + 1) }
                    return index + 1 < words.count ? (words[index + 1], index + 2) : nil
                }
                if letters.isEmpty { step = 2 }
                break
            }
            index += step
        }
        return nil
    }

    /// The letters of env that take a value: `-u`, `-C`, `-P` and `-S`.
    private static let envLettersWithValue: Set<Character> = ["u", "C", "P", "S"]

    /// `word` as the shell reads it back as one word: as written when it
    /// holds nothing the shell reads, else in single quotes.
    static func quotedWord(_ word: String) -> String {
        let plain = !word.isEmpty && word.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
                || "@%+=:,./_-".unicodeScalars.contains(scalar)
        }
        return plain ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The replace strings among `xargs`'s own words: `-I` and `-J` with
    /// the word after them or in their own word, GNU's `-i` and `--replace`
    /// with theirs or `{}`.
    private static func replaceStrings(_ own: [String]) -> [String] {
        let withValue = wrappers["xargs"]?.optionsWithValue ?? []
        var found: [String] = []
        var index = 0
        while index < own.count {
            let word = own[index]
            if word == "-I" || word == "-J" {
                if index + 1 < own.count { found.append(own[index + 1]) }
            } else if word == "-i" || word == "--replace" {
                found.append("{}")
            } else if word.hasPrefix("--replace=") {
                found.append(String(word.dropFirst("--replace=".count)))
            } else if word.hasPrefix("-I") || word.hasPrefix("-J") || word.hasPrefix("-i") {
                found.append(String(word.dropFirst(2)))
            }
            index += withValue.contains(word) ? 2 : 1
        }
        return found.filter { !$0.isEmpty }
    }

    /// `touch` as `xargs` runs it, `feed` adding words: a phone named by a
    /// replace string, or by words at the end of a tool of
    /// ``phoneAnywhere``, is one the bridge cannot read; a file named by a
    /// replace string is unknown, and so is an app id the input may stand in
    /// or add to.
    private static func fed(_ touch: DeviceTouch, by feed: Feed) -> DeviceTouch {
        let replaced: (String) -> Bool = { value in feed.replace.contains { value.contains($0) } }
        let atEnd = feed.replace.isEmpty
        let tool = String(touch.what.prefix { $0 != " " })
        let unreadable = (atEnd && phoneAnywhere.contains(tool)) || touch.device.map(replaced) == true
        return DeviceTouch(
            what: touch.what,
            device: unreadable ? unreadablePhone : touch.device,
            packageOnly: touch.packageOnly,
            artifact: touch.artifact.map(\.path).map(replaced) == true ? nil : touch.artifact,
            app: atEnd || touch.app.map(replaced) == true ? nil : touch.app
        )
    }

    /// The command line a shell runs with `-c`: the first word after its
    /// options, `nil` with no `-c` (the shell runs a script file or reads
    /// its input). When the piece was split on whitespace, the quoted line
    /// was split too, and every word after the options is taken, `whole`
    /// being false.
    private static func shellScript(_ words: [String], whole: Bool) -> String? {
        var index = 1
        var command = false
        while index < words.count {
            let word = words[index]
            if word == "--" || word == "-" {
                index += 1
                break
            }
            if word.hasPrefix("--") {
                index += shellOptionsWithValue.contains(word) ? 2 : 1
            } else if word.count > 1, let sign = word.first, sign == "-" || sign == "+" {
                let letters = word.dropFirst()
                if sign == "-", letters.contains("c") { command = true }
                index += letters.contains("o") || letters.contains("O") ? 2 : 1
            } else {
                break
            }
        }
        guard command, index < words.count else { return nil }
        return whole ? words[index] : words[index...].joined(separator: " ")
    }

    /// Cuts at `[;&|()\n`]` and at `$(`, the pattern `re.split` uses, in
    /// quotes too, so that `sh -c "… && adb install …"` is still seen, but a
    /// parenthesis only where the shell reads one: not inside quotes, not
    /// after a backslash. A name like `"iPhone (Ivan)"` stays whole, where a
    /// cut there left `"iPhone`, a name no phone goes by. Each piece says
    /// whether it begins inside quotes.
    private static func pieces(_ command: String) -> [(text: String, inString: Bool)] {
        enum Quote { case none, single, double }
        let scalars = Array(command.unicodeScalars)
        var parts: [(text: String, inString: Bool)] = []
        var current = String.UnicodeScalarView()
        var quote = Quote.none
        var inString = false
        var index = 0
        func cut() {
            parts.append((String(current), inString))
            current = String.UnicodeScalarView()
            inString = quote != .none
        }
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "$", index + 1 < scalars.count, scalars[index + 1] == "(" {
                cut()
                index += 1
            } else if ";&|\n`".unicodeScalars.contains(scalar) {
                cut()
            } else if scalar == "(" || scalar == ")" {
                if quote == .none { cut() } else { current.append(scalar) }
            } else if scalar == "\\", quote != .single, index + 1 < scalars.count {
                current.append(scalar)
                current.append(scalars[index + 1])
                index += 1
            } else {
                if scalar == "'", quote != .double { quote = quote == .single ? .none : .single }
                if scalar == "\"", quote != .single { quote = quote == .double ? .none : .double }
                current.append(scalar)
            }
            index += 1
        }
        parts.append((String(current), inString))
        return parts
    }

    /// The index of `=` when `word` is `NAME=value` with a shell name.
    static func assignmentSplit(_ word: String) -> String.Index? {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return nil }
        let name = word[..<equals].unicodeScalars
        guard let head = name.first, isTagHead(head) else { return nil }
        guard name.allSatisfy({ isTagHead($0) || ("0"..."9").contains($0) }) else { return nil }
        return equals
    }

    /// `shlex.split(part, posix=True)`: single quotes keep everything,
    /// double quotes let a backslash escape only `"` and `\`, a backslash
    /// outside quotes escapes any character. `nil` for an unclosed quote or a
    /// trailing backslash, where `shlex` raises.
    static func shellWords(_ part: String) -> [String]? {
        enum State { case outside, single, double }
        let scalars = Array(part.unicodeScalars)
        var words: [String] = []
        var token = String.UnicodeScalarView()
        var inWord = false
        var state = State.outside
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            switch state {
            case .outside:
                if " \t\r\n".unicodeScalars.contains(scalar) {
                    if inWord {
                        words.append(String(token))
                        token = String.UnicodeScalarView()
                        inWord = false
                    }
                } else if scalar == "\\" {
                    guard index + 1 < scalars.count else { return nil }
                    index += 1
                    token.append(scalars[index])
                    inWord = true
                } else if scalar == "'" {
                    state = .single
                    inWord = true
                } else if scalar == "\"" {
                    state = .double
                    inWord = true
                } else {
                    token.append(scalar)
                    inWord = true
                }
            case .single:
                if scalar == "'" { state = .outside } else { token.append(scalar) }
            case .double:
                if scalar == "\"" {
                    state = .outside
                } else if scalar == "\\" {
                    guard index + 1 < scalars.count else { return nil }
                    index += 1
                    let next = scalars[index]
                    if next != "\"", next != "\\" { token.append("\\") }
                    token.append(next)
                } else {
                    token.append(scalar)
                }
            }
            index += 1
        }
        guard state == .outside else { return nil }
        if inWord { words.append(String(token)) }
        return words
    }

    /// `str.split()`: words between runs of whitespace, the quotes at their
    /// ends trimmed off. Such a piece is mostly a part of a quoted command
    /// line the line was cut in (`bash -c "adb shell; …"`), and its first
    /// and last words carry that line's quotes.
    private static func whitespaceWords(_ part: String) -> [String] {
        part.unicodeScalars
            .split(whereSeparator: { $0.properties.isWhitespace })
            .map { String(String.UnicodeScalarView($0)).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Reading one command

    private struct RawTouch {
        let what: String
        let device: String?
        let packageOnly: Bool
        let artifact: String?
        let app: String?
    }

    /// The words of a `devicectl` command from its subcommand on: every
    /// dashed word before it is dropped, and so is the value after one of
    /// ``devicectlGlobalOptionsWithValue``.
    private static func afterDevicectlOptions(_ words: [String]) -> [String] {
        var index = 0
        while index < words.count, words[index].hasPrefix("-") {
            index += devicectlGlobalOptionsWithValue.contains(words[index]) ? 2 : 1
        }
        return Array(words.dropFirst(index))
    }

    /// A `devicectl` command's first three command words (`device`, its
    /// subcommand and that one's verb: `install app`, `process launch`),
    /// each found after the options standing before it, and the words after
    /// them.
    private static func devicectlCommand(_ words: [String]) -> (path: [String], leaf: [String]) {
        var path: [String] = []
        var leaf = words
        while path.count < 3 {
            leaf = afterDevicectlOptions(leaf)
            guard let word = leaf.first else { break }
            path.append(word)
            leaf.removeFirst()
        }
        return (path, leaf)
    }

    /// The words of a `flutter` command split at its verb: the global
    /// options before it, each with the value after one of
    /// ``flutterGlobalOptionsWithValue``, and the verb with what follows.
    static func afterFlutterOptions(_ words: [String]) -> (global: [String], command: [String]) {
        var index = 0
        while index < words.count, words[index].hasPrefix("-") {
            index += flutterGlobalOptionsWithValue.contains(words[index]) ? 2 : 1
        }
        let cut = min(index, words.count)
        return (Array(words[..<cut]), Array(words[cut...]))
    }

    /// The phone `flutter`'s words name: `-d X`, `--device-id X`, either
    /// with `=`, or `-dX`, the rest of a short option's word being its value
    /// as Dart's `args` reads it.
    private static func flutterDevice(_ words: [String]) -> String? {
        for (index, word) in words.enumerated() {
            if word == "-d" || word == "--device-id" {
                if index + 1 < words.count { return words[index + 1] }
            } else if word.hasPrefix("--device-id=") {
                return String(word.dropFirst("--device-id=".count))
            } else if word.hasPrefix("-d=") {
                return String(word.dropFirst(3))
            } else if word.hasPrefix("-d") {
                return String(word.dropFirst(2))
            }
        }
        return nil
    }

    /// `touches`: `nil` if the simple command leaves phones alone.
    /// `lineSerial` is the line's `ANDROID_SERIAL=` (`serialAssignment`).
    private static func rawTouch(
        _ words: [String],
        prefix: [String: String],
        lineSerial: () -> String?,
        environment: [String: String]
    ) -> RawTouch? {
        let tool = basename(words[0])
        let rest = Array(words.dropFirst())
        // `--help` or `-h` before a `--` prints help and touches nothing:
        // Dart's `args` stops at it anywhere before `--`. devicectl's
        // `process launch` hands the words after the app to the app, so
        // there help counts only on a command that names no phone, which
        // devicectl's touching commands cannot run without.
        let help = rest.prefix(while: { $0 != "--" }).contains(where: { $0 == "--help" || $0 == "-h" })
        if help, tool == "flutter" || (tool == "devicectl" && option(rest, "--device", "-d") == nil) {
            return nil
        }
        // devicectl's output options may stand before each of its command
        // words: they are skipped, and a first word that is not `device` is
        // no touch.
        let (path, leaf) = tool == "devicectl" ? devicectlCommand(rest) : ([], [])
        if tool == "devicectl", path.first == "device", path.count > 1 {
            let device = option(rest, "--device", "-d")
            let subcommand = path[1]
            let third = path.count > 2 ? path[2] : nil
            if subcommand == "install", third == "app" {
                return RawTouch(
                    what: "devicectl device install app", device: device, packageOnly: true,
                    artifact: first(withoutRedirections(leaf), suffixes: [".app", ".ipa"]), app: nil
                )
            }
            if subcommand == "uninstall", third == "app" {
                let ids = positional(leaf, withValue: devicectlOptionsWithValue)
                return RawTouch(
                    what: "devicectl device uninstall app", device: device, packageOnly: true,
                    artifact: nil, app: ids.count == 1 ? ids[0] : nil
                )
            }
            // The phrase keeps only words this parser knows, never the third
            // word as written: the Python's `words[:4]` could carry a path.
            if subcommand == "copy" {
                let what = third == "to" || third == "from" ? "devicectl device copy \(third!)" : "devicectl device copy"
                return RawTouch(what: what, device: device, packageOnly: false, artifact: nil, app: nil)
            }
            if subcommand == "install" || subcommand == "uninstall" {
                return RawTouch(
                    what: "devicectl device \(subcommand)", device: device, packageOnly: false,
                    artifact: nil, app: nil
                )
            }
            if subcommand == "process", let verb = third, devicectlProcessTouch.contains(verb) {
                return RawTouch(
                    what: "devicectl device process \(verb)", device: device, packageOnly: false,
                    artifact: nil, app: nil
                )
            }
            if subcommand == "reboot" {
                return RawTouch(
                    what: "devicectl device reboot", device: device, packageOnly: false, artifact: nil, app: nil
                )
            }
            if subcommand == "orientation", let verb = third, verb == "set" || verb == "rotate" {
                return RawTouch(
                    what: "devicectl device orientation \(verb)", device: device, packageOnly: false,
                    artifact: nil, app: nil
                )
            }
            if subcommand == "notification", third == "post" {
                return RawTouch(
                    what: "devicectl device notification post", device: device, packageOnly: false,
                    artifact: nil, app: nil
                )
            }
        }
        // flutter's global options may stand before its verb, `-d` among
        // them; the one after the verb wins when both name a phone.
        let (global, flutterWords) = tool == "flutter" ? afterFlutterOptions(rest) : ([], [])
        if tool == "flutter", let verb = flutterWords.first, ["run", "install", "drive", "attach"].contains(verb) {
            let named = flutterDevice(flutterWords) ?? flutterDevice(global)
            // flutter takes `all` as written, before matching any device.
            let device = named == "all" ? nil : named
            if let device, desktop.contains(device.lowercased()) {
                return nil
            }
            if verb == "install" {
                return RawTouch(
                    what: "flutter install", device: device, packageOnly: true,
                    artifact: option(withoutRedirections(flutterWords), "--use-application-binary"), app: nil
                )
            }
            return RawTouch(what: "flutter \(verb)", device: device, packageOnly: false, artifact: nil, app: nil)
        }
        if tool == "adb" {
            // adb's own options stand before its verb; after it, `-s` belongs
            // to the verb (`shell monkey -s 42`, `install -s`).
            var named: String?
            var unnamed = false
            var verbIndex: Int?
            var index = 0
            while index < rest.count {
                let word = rest[index]
                if word == "-t", index + 1 < rest.count {
                    // A transport id picks a phone the helper has no name
                    // for: the placeholder, whatever else the line names.
                    unnamed = true
                    index += 2
                } else if word == "-e" || word == "-d" || (word.hasPrefix("-t") && word.count > 2) {
                    // So do the one emulator, the one USB phone and a
                    // transport id in the option's own word (`-t3`).
                    unnamed = true
                    index += 1
                } else if word == "-s" {
                    if named == nil, index + 1 < rest.count { named = rest[index + 1] }
                    index += 2
                } else if word.hasPrefix("-s=") {
                    if named == nil { named = String(word.dropFirst(3)) }
                    index += 1
                } else if word.hasPrefix("-s"), word.count > 2 {
                    // `-sSERIAL`: the value in the option's own word.
                    if named == nil { named = String(word.dropFirst(2)) }
                    index += 1
                } else if adbOptionsWithValue.contains(word) {
                    index += 2
                } else if word.hasPrefix("-") {
                    index += 1
                } else {
                    verbIndex = index
                    break
                }
            }
            var serial = (named?.isEmpty == false ? named : nil) ?? prefix["ANDROID_SERIAL"]
            if serial == nil {
                serial = lineSerial()
            }
            if serial == nil {
                serial = environment["ANDROID_SERIAL"]
            }
            if unnamed {
                serial = unreadablePhone
            }
            let verbs = verbIndex.map { at in [rest[at]] + rest[(at + 1)...].filter { !$0.hasPrefix("-") } } ?? []
            if let verb = verbs.first, verb == "install" || verb == "install-multiple", let at = verbIndex {
                let files = withoutRedirections(Array(rest[(at + 1)...])).filter { !$0.hasPrefix("-") }
                return RawTouch(
                    what: "adb \(verb)", device: serial, packageOnly: true,
                    artifact: first(files, suffixes: [".apk"]), app: nil
                )
            }
            if verbs.first == "uninstall", let at = verbIndex {
                let ids = positional(Array(rest[(at + 1)...]), withValue: ["--user"])
                return RawTouch(
                    what: "adb uninstall", device: serial, packageOnly: true, artifact: nil,
                    app: ids.count == 1 ? ids[0] : nil
                )
            }
            if let verb = verbs.first, adbTouch.contains(verb) {
                return RawTouch(what: "adb \(verb)", device: serial, packageOnly: false, artifact: nil, app: nil)
            }
            if verbs.first == "logcat", rest.contains("-c") {
                return RawTouch(what: "adb logcat -c", device: serial, packageOnly: false, artifact: nil, app: nil)
            }
        }
        if tool == "xcodebuild" {
            let destination = option(rest, "-destination") ?? ""
            if let id = destinationID(in: destination) {
                return RawTouch(
                    what: "xcodebuild -destination id=…", device: id, packageOnly: false, artifact: nil, app: nil
                )
            }
            if let name = destinationName(in: destination) {
                return RawTouch(
                    what: "xcodebuild -destination name=…", device: name, packageOnly: false, artifact: nil, app: nil
                )
            }
        }
        if tool == "simctl", let verb = rest.first, simctlTouch.contains(verb) {
            return simctlTouch(verb: verb, Array(rest.dropFirst()))
        }
        // `(\./)?gradlew` against the basename, which never keeps the `./`.
        if tool == "gradlew" {
            let tasks = rest.filter { !$0.hasPrefix("-") }.map { task in
                task.lastIndex(of: ":").map { String(task[task.index(after: $0)...]) } ?? task
            }
            if tasks.contains(where: { $0.hasPrefix("connected") }) {
                return RawTouch(
                    what: "gradlew connected", device: prefix["ANDROID_SERIAL"], packageOnly: false,
                    artifact: nil, app: nil
                )
            }
            if tasks.contains(where: { $0.hasPrefix("install") }) {
                return RawTouch(
                    what: "gradlew install", device: prefix["ANDROID_SERIAL"], packageOnly: true,
                    artifact: nil, app: nil
                )
            }
        }
        return nil
    }

    /// A `simctl` verb's touch: its device is the first word after the
    /// dashed options (`-a` takes a value), and none is no touch — `simctl`
    /// refuses such a command itself.
    private static func simctlTouch(verb: String, _ words: [String]) -> RawTouch? {
        var index = 0
        while index < words.count, words[index].hasPrefix("-") {
            index += words[index] == "-a" ? 2 : 1
        }
        let rest = withoutRedirections(Array(words.dropFirst(index)))
        guard let device = rest.first else { return nil }
        if verb == "delete", device == "unavailable" { return nil }
        let several = simctlSeveral.contains(verb) && (device == "all" || rest.count > 1)
        let named = several ? unreadablePhone : device
        switch verb {
        case "install":
            return RawTouch(
                what: "simctl install", device: named, packageOnly: true,
                artifact: first(Array(rest.dropFirst()), suffixes: [".app"]), app: nil
            )
        case "uninstall":
            return RawTouch(
                what: "simctl uninstall", device: named, packageOnly: true, artifact: nil,
                app: rest.count == 2 ? rest[1] : nil
            )
        default:
            return RawTouch(what: "simctl \(verb)", device: named, packageOnly: false, artifact: nil, app: nil)
        }
    }

    /// `option`: the value of the first of `names` among `words`, as
    /// `name value` or `name=value`.
    static func option(_ words: [String], _ names: String...) -> String? {
        for (index, word) in words.enumerated() {
            for name in names {
                if word == name, index + 1 < words.count {
                    return words[index + 1]
                }
                if word.hasPrefix(name + "=") {
                    return String(word.dropFirst(name.count + 1))
                }
            }
        }
        return nil
    }

    /// `first`: the first word ending in one of `suffixes`, trailing slashes
    /// off.
    private static func first(_ words: [String], suffixes: [String]) -> String? {
        for word in words {
            var trimmed = Substring(word)
            while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
            if suffixes.contains(where: { trimmed.hasSuffix($0) }) {
                return String(trimmed)
            }
        }
        return nil
    }

    /// `positional`: words that are neither options nor the values of the
    /// `withValue` options, after ``withoutRedirections(_:)``.
    static func positional(_ words: [String], withValue: Set<String>) -> [String] {
        operands(withoutRedirections(words), withValue: withValue)
    }

    /// ``positional(_:withValue:)`` of words that hold no redirection: one
    /// that reads as such was in quotes.
    static func operands(_ words: [String], withValue: Set<String>) -> [String] {
        var out: [String] = []
        var skip = false
        for word in words {
            if skip {
                skip = false
            } else if withValue.contains(word) {
                skip = true
            } else if !word.hasPrefix("-") {
                out.append(word)
            }
        }
        return out
    }

    /// `words` with shell redirections taken out: `2>` and `>` with the word
    /// after them, their target; `>/tmp/out` and `2>&1` on their own.
    static func withoutRedirections(_ words: [String]) -> [String] {
        var out: [String] = []
        var skip = false
        for word in words {
            if skip {
                skip = false
            } else if let bare = redirection(word) {
                skip = bare
            } else {
                out.append(word)
            }
        }
        return out
    }

    /// `nil` when `word` is no redirection; otherwise whether it is a bare
    /// operator (`>`, `2>`, `&>`, `>&`), whose target is the next word.
    /// Matches `^\d*[<>]`, `&>…` and `>&…`.
    private static func redirection(_ word: String) -> Bool? {
        let operators: Set<Character> = ["<", ">", "&", "|"]
        let body = word.drop(while: { $0.isASCII && $0.isNumber })
        guard body.hasPrefix("<") || body.hasPrefix(">") || word.hasPrefix("&>") else { return nil }
        return body.allSatisfy { operators.contains($0) }
    }

    /// `re.search(r"\bANDROID_SERIAL=(\S+)", command)`, quotes stripped off
    /// both ends of the value. The value also ends where the shell ends a
    /// simple command, so `ANDROID_SERIAL=X;adb shell` names `X`.
    private static func serialAssignment(in command: String) -> String? {
        guard let value = firstValue(
            after: "ANDROID_SERIAL=",
            in: command,
            stoppingAt: { $0.properties.isWhitespace || ";&|()`".unicodeScalars.contains($0) }
        ) else { return nil }
        var trimmed = Substring(value)
        while let head = trimmed.first, head == "'" || head == "\"" { trimmed = trimmed.dropFirst() }
        while let tail = trimmed.last, tail == "'" || tail == "\"" { trimmed = trimmed.dropLast() }
        return String(trimmed)
    }

    /// `re.search(r"\bid=([^,\s]+)", destination)`.
    private static func destinationID(in destination: String) -> String? {
        firstValue(after: "id=", in: destination, stoppingAt: { $0 == "," || $0.properties.isWhitespace })
    }

    /// The `name=` of a destination, up to the next comma: a simulator's or
    /// an iPhone's name has spaces in it (`name=iPhone 17,OS=26.5`).
    private static func destinationName(in destination: String) -> String? {
        firstValue(after: "name=", in: destination, stoppingAt: { $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The first non-empty run after `key` where `key` starts at a word
    /// boundary, up to the first scalar `stop` accepts.
    private static func firstValue(
        after key: String,
        in text: String,
        stoppingAt stop: (Unicode.Scalar) -> Bool
    ) -> String? {
        let scalars = Array(text.unicodeScalars)
        let keyScalars = Array(key.unicodeScalars)
        guard scalars.count > keyScalars.count else { return nil }
        for start in 0...(scalars.count - keyScalars.count) {
            // Compared in place: a slice copied out per position was an
            // allocation per scalar of the line.
            guard scalars[start..<(start + keyScalars.count)].elementsEqual(keyScalars) else { continue }
            if start > 0, isWordScalar(scalars[start - 1]) { continue }
            var end = start + keyScalars.count
            while end < scalars.count, !stop(scalars[end]) { end += 1 }
            if end > start + keyScalars.count {
                var value = String.UnicodeScalarView()
                value.append(contentsOf: scalars[(start + keyScalars.count)..<end])
                return String(value)
            }
        }
        return nil
    }

    /// Python's `\w` for text: letters, digits and the underscore.
    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    // MARK: - Paths

    /// `os.path.basename`.
    static func basename(_ word: String) -> String {
        word.lastIndex(of: "/").map { String(word[word.index(after: $0)...]) } ?? word
    }

    /// `expanduser` for `~` and `~/…`; `nil` when `HOME` is unknown or the
    /// path names another user's home.
    static func expandUser(_ path: String, home: String?) -> String? {
        guard path.hasPrefix("~") else { return path }
        guard let home else { return nil }
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return nil
    }

    /// `base / path` as `pathlib` joins them: an absolute `path` replaces
    /// `base`.
    private static func join(_ base: String, _ path: String) -> String {
        normalize(path.hasPrefix("/") ? path : base + "/" + path)
    }

    /// The spelling `pathlib` gives an absolute path: no empty or `.`
    /// components, `..` kept as written.
    private static func normalize(_ path: String) -> String {
        "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }

    private static func split(_ text: String, at separator: Unicode.Scalar) -> [String] {
        text.unicodeScalars
            .split(separator: separator, omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
    }
}

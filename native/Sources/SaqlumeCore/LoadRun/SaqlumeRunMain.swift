#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The program `saqlume-run` (task 148), as its `main.swift` calls it.
public enum SaqlumeRunMain {
    /// Where the place files are, for the cases alone: the helper's desk
    /// looks at the file queue's own folder, and a run that locks files
    /// anywhere else takes no part in the machine's queue.
    static let placesDirectoryVariable = "SAQLUME_LOAD_PLACES_DIR"

    /// Where the places of the projects' queues are, and how many seconds a
    /// helper that is not there is looked for, for the cases alone; a case
    /// that says how long has the rest of the waits short too.
    static let queuePlacesVariable = "SAQLUME_QUEUE_PLACES_DIR"
    static let queuePatienceVariable = "SAQLUME_QUEUE_HELPER_PATIENCE"

    static let keep = "--keep"
    /// `--terminal=<ru|en> <project's digest>/<key>/<run id>`: the keeper of a
    /// routine's command in the owner's terminal (task 522).
    static let terminal = "--terminal="
    /// Where the runs' folders are, for the cases alone.
    static let runsDirectoryVariable = "SAQLUME_ROUTINE_RUNS_DIR"

    /// Runs the program with the arguments after its name; its exit code.
    public static func run(_ arguments: [String]) -> Int32 {
        // The helper's own: the keeper of a periodic command (task 357). Not
        // in the usage, and no run of the queue.
        if arguments.count == 2, arguments[0] == keep { return RoutineKeeper.run(arguments[1]) }
        if arguments.count == 2, arguments[0].hasPrefix(terminal) {
            let named = ProcessInfo.processInfo.environment[runsDirectoryVariable].flatMap { $0.isEmpty ? nil : $0 }
            return RoutineTerminalKeeper(
                root: named ?? LiveHelperDaemon.routineLogs(baseDirectory: HelperPlaces.current.data),
                language: String(arguments[0].dropFirst(terminal.count))
            ).run(arguments[1])
        }
        if arguments == [LoadRunOptions.places] {
            print(settingsNow()[.runsAtOnce])
            return 0
        }
        if arguments == [LoadRunOptions.memoryShare] {
            print(settingsNow()[.memoryShare])
            return 0
        }
        let options: LoadRunOptions
        do {
            options = try LoadRunOptions.parse(arguments)
        } catch {
            say("saqlume-run: \(error.message)\n\(LoadRunOptions.usage)")
            return 2
        }

        var watched: [Int32] = []
        var defaults: [Int32] = []
        // The command gets back what the wrapper was given: a signal ignored
        // by whoever started the wrapper (`cmd &` in a script ignores INT)
        // stays ignored in the command, and is not acted on here either.
        if ignore(SIGPIPE) { defaults.append(SIGPIPE) }
        switch options.mode {
        case .run:
            for signal in [SIGINT, SIGTERM, SIGHUP] where ignore(signal) {
                watched.append(signal)
                defaults.append(signal)
            }
        case .hold:
            // As the perl holder: INT, TERM or HUP sent to the script's whole
            // group must not let the place go while the script still stops
            // what it started. USR1 is `release_check_slot`'s word. Seen all
            // the same: a script that stands hears them only once the holder
            // lets it go on (task 152).
            for signal in [SIGINT, SIGTERM, SIGHUP] where ignore(signal) { watched.append(signal) }
            _ = ignore(SIGUSR1)
            watched.append(SIGUSR1)
        }

        let environment = ProcessInfo.processInfo.environment
        func queueSettings() -> QueueRunSettings {
            var settings = QueueRunSettings(
                socketPath: socketPath(), store: QueueStore(data: HelperPlaces.current.data), environment: environment,
                cwd: FileManager.default.currentDirectoryPath, say: say)
            if let directory = environment[queuePlacesVariable], !directory.isEmpty { settings.placesRoot = directory }
            if let seconds = environment[queuePatienceVariable].flatMap(Double.init) {
                settings.helperFor = seconds
                settings.retryEvery = 0.05
                settings.tryEvery = 0.05
            }
            settings.watchedSignals = watched
            settings.defaultSignals = defaults
            settings.tell = { write($0, to: STDOUT_FILENO) }
            return settings
        }
        if let land = options.land {
            return LandingRun.run(land, label: options.label, settings: queueSettings())
        }
        if let queue = options.queue, case let .run(command) = options.mode {
            let settings = queueSettings()
            if let branch = LandingBranch.branch(of: queue), let end = LandingRun.refusal(of: branch, settings: settings) {
                say("saqlume-run: \(end.words)")
                return end.code
            }
            return QueueRunClient(
                queue: queue, label: options.label, command: command, waits: options.waits, settings: settings
            ).run()
        }
        var settings = LoadRunSettings(
            socketPath: socketPath(),
            environment: environment,
            cwd: FileManager.default.currentDirectoryPath,
            say: say)
        if let directory = environment[placesDirectoryVariable], !directory.isEmpty {
            settings.placesDirectory = directory
        }
        settings.settingsNow = settingsNow
        if let seconds = environment[queuePatienceVariable].flatMap(Double.init) {
            settings.reconnectFor = seconds
            settings.retryEvery = 0.05
        }
        settings.watchedSignals = watched
        settings.defaultSignals = defaults
        return LoadRunClient(options: options, settings: settings).run()
    }

    /// The settings by their file, no helper asked.
    private static func settingsNow() -> SettingValues {
        SettingsReading.effective(data: HelperPlaces.current.data)
    }

    /// The helper's socket, where `saqlume-mcp` finds it (`HelperPlaces`).
    static func socketPath() -> String {
        HelperPlaces.current.socketURL.path
    }

    /// Ignores `signal`; whether it was not ignored before.
    private static func ignore(_ signal: Int32) -> Bool {
        let previous = Libc.signal(signal, SIG_IGN)
        return unsafeBitCast(previous, to: Int.self) != unsafeBitCast(SIG_IGN, to: Int.self)
    }

    private static func say(_ line: String) { write(line, to: STDERR_FILENO) }

    /// Whoever read it may be gone, `… | head`: that ends no landing half way,
    /// as `FileHandle` would.
    private static func write(_ line: String, to descriptor: Int32) {
        var left = Array((line + "\n").utf8)[...]
        while !left.isEmpty {
            let count = left.withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return }
            left = left.dropFirst(count)
        }
    }
}

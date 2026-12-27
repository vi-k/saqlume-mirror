#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Where `saqlume-run` asks, how long it waits for what, and where it
/// speaks. `main` fills it from the process; a case sets every wait short.
struct LoadRunSettings {
    /// The helper's socket, as `saqlume-mcp` finds it.
    var socketPath: String
    /// How the socket is reached; a case puts a sandbox's refusal here.
    var connect: (String) throws -> LoadRunLine = { try LoadRunLine.connect(to: $0) }
    /// The file queue's folder (`scripts/check_queue.sh`): the files the
    /// desk hands out are locked here.
    var placesDirectory: String = DirectoryLoadPlaceFiles.defaultDirectory
    /// The settings now, read with no helper, for how many places there are;
    /// nil keeps the number told with the place.
    var settingsNow: (() -> SettingValues)? = nil
    /// The wrapper's own environment: the command's, with the run's
    /// variables set over it.
    var environment: [String: String]
    var cwd: String
    /// How long the helper may take to answer a request.
    var answerPatience: Double = 5
    /// How often a refused «try again» or a broken connection is tried again.
    var retryEvery: Double = 1
    /// How long a helper still starting is asked again before the run goes
    /// without the queue.
    var retryFor: Double = 30
    /// How long a lost helper is looked for.
    var reconnectFor: Double = 60
    /// How often a helper that owes no answer, to a run that waits or stands
    /// paused, is asked for one all the same: one that hung keeps the
    /// connection open, and the run waited for good (task 498).
    var checkEvery: Double = 60
    /// A waiter says it still waits at least this often.
    var noteEvery: Double = 60
    /// How often a holder looks whether its owner is still its parent.
    var ownerEvery: Double = 1
    /// The signals the event loop sees: set to be ignored by the caller, so
    /// only the loop acts on them.
    var watchedSignals: [Int32] = []
    /// The signals put back to their default in the command.
    var defaultSignals: [Int32] = []
    var parentPID: () -> pid_t = { getppid() }
    /// Lets a run that stands go on when no helper is there to do it (task
    /// 152): CONT to every stopped process of the tree under the pid; false
    /// when only the pid itself could be told.
    var wakeTree: (pid_t) -> Bool = { LoadRunCommand.wakeTree($0) }
    /// How long the tree of a run told to end, and one that could not be
    /// woken whole, is woken again: as long as a stopped tree has till its
    /// KILL.
    var endFor: Double = RunTreeStop.grace
    /// How long after a run was told to end a pause is taken for one that
    /// was on its way. A later one is a pause as any: the command outlived
    /// the signal.
    var overtakenFor: Double = 5
    /// A line for whoever started the wrapper: its stderr.
    var say: (String) -> Void
}

/// `saqlume-run` itself (task 148): takes a place at the helper's load desk,
/// locks the place's file, and runs a command in it, or holds it for the
/// script that started it. The design is task 148's, «Обёртка» and «Сбои».
///
/// Everything happens on the calling thread, in one event loop
/// (`LoadRunEvents`): the socket, the signals and the command's end. A run
/// never fails for want of the queue: no helper, an older one, or one that
/// says the caller is no session of its window, and the command runs at
/// once with `SAQLUME_RUN_STATE` saying why.
final class LoadRunClient {
    enum State: String {
        /// The run holds a place of its own.
        case held
        /// The run is inside a run that holds a place.
        case nested
        /// The helper said the run is none of the queue's: not a session of
        /// the window, or monitoring off.
        case outside
        /// No helper could be asked, or a sandbox kept the run off its socket.
        case unqueued
    }

    struct Place: Equatable {
        var number: Int
        var token: String
        var places: Int
        var share: LoadShare
        /// When its lock was taken, counted by the desk or not: a helper
        /// that comes back is told it.
        var heldSince: Date?
    }

    private enum Obtained {
        case held(Place)
        case nested(LoadShare, outer: String)
        case outside(String)
        /// Why in words for stderr, and in a word for the command
        /// (`SAQLUME_RUN_WHY`, task 150).
        case unqueued(String, SaqlumeRunWhy)
        /// The wrapper ends before its command started, with this code.
        case quit(Int32)
    }

    private enum LockTry {
        case locked(Int32)
        /// The folder or the file cannot be had: the desk hands such places
        /// out without files, and the run goes on without a lock.
        case fileless
        /// Somebody outside the desk holds the file.
        case busy
    }

    static let stoppedCode: Int32 = 143

    private let options: LoadRunOptions
    private let settings: LoadRunSettings
    private let events: LoadRunEvents
    private var line: LoadRunLine?
    private var lockDescriptor: Int32 = -1
    private var privateQueue: String?
    /// When the request first stood in the queue, sent again with every
    /// request after a lost connection.
    private var since: Date?
    private var firstAsked: Date?
    private var stopped = false
    /// Why the run was stopped, as its log says it.
    private var stopWords = "stopped by the owner"
    private var readyWritten = false
    /// What came with the answer that gave the place, or just before it: a
    /// pause told before the lock was counted is `keep`'s to hear.
    private var unread: [LoadRunLine.Message] = []
    private let startedAt = loadRunNow()

    init(options: LoadRunOptions, settings: LoadRunSettings) {
        self.options = options
        self.settings = settings
        events = LoadRunEvents(signals: settings.watchedSignals)
    }

    deinit {
        cleanUp()
    }

    /// The wrapper's exit code: the command's, `128 + n` for a command a
    /// signal ended, 143 for a run the owner stopped; a holder's is 0.
    func run() -> Int32 {
        defer { cleanUp() }
        switch options.mode {
        case let .run(command): return runCommand(command)
        case let .hold(hold): return holdPlace(hold)
        }
    }

    // MARK: - A run

    private func runCommand(_ argv: [String]) -> Int32 {
        var environment = settings.environment
        var place: Place?
        let state: State
        switch obtain() {
        case let .quit(code):
            return code
        case let .held(given):
            if stopped { return Self.stoppedCode }
            place = given
            state = .held
            environment["SAQLUME_RUN_PLACE"] = given.token
            environment["SAQLUME_RUN_CPUS"] = String(given.share.cpus)
            environment["SAQLUME_RUN_MEMORY_MB"] = String(given.share.memoryMB)
            privateQueue = makePrivateQueue(named: given.token)
            let place = given.number > given.places
                ? "place \(given.number), beyond the usual \(given.places): the computer is free;"
                : "place \(given.number) of \(given.places)"
            note("\(place) after \(Self.span(loadRunNow() - startedAt)), "
                + "share: \(given.share.cpus) cpus, \(given.share.memoryMB) MB")
        case let .nested(share, outer):
            state = .nested
            environment["SAQLUME_RUN_PLACE"] = outer
            environment["SAQLUME_RUN_CPUS"] = String(share.cpus)
            environment["SAQLUME_RUN_MEMORY_MB"] = String(share.memoryMB)
            privateQueue = makePrivateQueue(named: "\(outer).\(getpid())")
        case let .outside(reason):
            state = .outside
            note("outside the queue (\(reason)): running at once")
        case let .unqueued(reason, why):
            state = .unqueued
            environment[SaqlumeRunWhy.variable] = why.rawValue
            note("not queued (\(reason)): running at once")
        }
        environment["SAQLUME_RUN_STATE"] = state.rawValue
        if let privateQueue { environment["CHECK_QUEUE_DIR"] = privateQueue }
        if place == nil {
            line?.close()
            line = nil
        }

        let pid: pid_t
        do {
            pid = try LoadRunCommand.spawn(argv, environment: environment, defaultSignals: settings.defaultSignals)
        } catch {
            guard case let .failed(code, message) = error else { return 127 }
            note(message)
            return code
        }
        var code: Int32? = events.watch(child: pid) ? nil : LoadRunCommand.reap(pid, wait: true)
        if code == nil {
            keep(place, root: pid) { wakes in
                for case let .signal(signal) in wakes { kill(pid, signal) }
                code = LoadRunCommand.reap(pid, wait: false)
                return code != nil
            }
        }
        // The owner's stop is written to the socket before the signals go
        // (`LiveHelperDaemon.stopLoadRun`): what the command's end brought is
        // already there to read.
        if let current = line {
            for message in current.drain() { heardStop(message) }
        }
        return stopped ? Self.stoppedCode : (code ?? 0)
    }

    // MARK: - A holder

    private func holdPlace(_ hold: LoadRunOptions.Hold) -> Int32 {
        switch obtain() {
        case let .quit(code):
            return code
        case let .outside(reason):
            _ = LoadRunReadyFile.write(LoadRunReadyFile.without("outside", reason: reason), to: hold.ready)
        case let .unqueued(reason, _):
            _ = LoadRunReadyFile.write(LoadRunReadyFile.without("unqueued", reason: reason), to: hold.ready)
        case let .nested(share, outer):
            _ = LoadRunReadyFile.write(LoadRunReadyFile.nested(token: outer, share: share), to: hold.ready)
        case let .held(given):
            guard LoadRunReadyFile.write(
                LoadRunReadyFile.place(given.number, token: given.token, share: given.share), to: hold.ready)
            else {
                note("cannot write \(hold.ready)")
                return 1
            }
            readyWritten = true
            if stopped { note(stopWords) }
            var ownerAt = loadRunNow()
            keep(given, root: hold.owner) { wakes in
                if wakes.contains(.signal(SIGUSR1)) { return true }
                let now = loadRunNow()
                guard now >= ownerAt else { return false }
                ownerAt = now + settings.ownerEvery
                return settings.parentPID() != hold.owner
            }
        }
        return 0
    }

    // MARK: - Taking a place

    /// Asks the desk for a place and waits for it: the first answer, then
    /// the desk's events, until a place is granted and its file locked and
    /// counted, or the run goes without the queue.
    private func obtain() -> Obtained {
        var asking: (id: String, by: Double)?
        var confirming: (id: String, by: Double)?
        /// The question whether the helper still answers, and when the next
        /// is due: only while the run waits in the queue.
        var checking: (id: String, by: Double)?
        var checkAt: Double?
        /// A place whose file is locked and whose lock the desk has not
        /// counted yet: asked back with `holding` after a lost connection.
        var granted: Place?
        /// A holder inside a place of a project's queue looks for a helper that
        /// is not there as for one it lost (the review of task 543, round 2,
        /// finding 2): in the file queue its script would wait where no helper
        /// sees it, for runs that may wait for the very place it is inside.
        /// None found, and it goes at once, as a command of the wrapper's own
        /// does with no helper; a sandbox alone leaves it to the file queue.
        let isPatient = if case .hold = options.mode {
            !QueueInside(environment: settings.environment).places.isEmpty
        } else {
            false
        }
        var answered = isPatient
        var askAt: Double? = loadRunNow()
        var retryUntil: Double?
        var reconnectUntil: Double?
        var queuedAt: Double?
        var noteAt: Double?
        var said: String?
        var ownerAt = loadRunNow()
        let owner: Int32? = if case let .hold(hold) = options.mode { hold.owner } else { nil }

        func giveUp(_ reason: String, _ why: SaqlumeRunWhy = .noAnswer) -> Obtained {
            if let granted {
                note("lost the helper (\(reason)); the place's lock is held all the same")
                line?.close()
                line = nil
                return .held(granted)
            }
            line?.close()
            line = nil
            if isPatient, why == .noAnswer {
                // The file queue has no end to a wait for runs that wait for
                // the place this one is inside, and a helper back later does
                // not see it (the review of task 543, round 3, finding 1).
                note("no helper to tell a wait from a circle (\(reason)): going at once, with no place")
                let machine = ProcessInfo.processInfo
                let values = settings.settingsNow?()
                let share = LoadShare.of(
                    ncpu: machine.processorCount, memsize: machine.physicalMemory,
                    places: values?[.runsAtOnce] ?? LoadBook.defaultPlaces,
                    memoryPercent: values?[.memoryShare] ?? LoadShare.memoryPercent)
                return .nested(share, outer: LoadToken.random())
            }
            return .unqueued(reason, why)
        }

        func lost(_ reason: String) -> Obtained? {
            line?.close()
            line = nil
            unread = []
            asking = nil
            confirming = nil
            checking = nil
            checkAt = nil
            guard answered else { return giveUp(reason) }
            let now = loadRunNow()
            let until = reconnectUntil ?? now + settings.reconnectFor
            reconnectUntil = until
            guard now < until else { return giveUp("lost the helper") }
            askAt = now + settings.retryEvery
            return nil
        }

        /// What came after the answer that ends this is `keep`'s; a stop
        /// among it is heard now, or its command would start all the same.
        func leaving(_ result: Obtained, _ rest: ArraySlice<LoadRunLine.Message>) -> Obtained {
            guard case .held = result, line != nil else {
                releaseLockUnlessHeld(result)
                return result
            }
            for message in rest { heardStop(message) }
            unread += rest
            return result
        }

        func releaseLockUnlessHeld(_ result: Obtained) {
            if case .quit = result { releaseLock() }
        }

        func handle(_ payload: [String: JSONValue], event: Bool) -> Obtained? {
            guard case let .string(outcome)? = payload["outcome"] else {
                return event ? nil : giveUp("an answer with no outcome")
            }
            // A run holding its lock asked with `holding`, and only `holding`
            // takes it back: anything else, and it goes on on its lock alone
            // rather than wait for a grant it already has.
            if !event, granted != nil, outcome != "holding" {
                return giveUp("the helper did not take the lock back (\(outcome))")
            }
            let now = loadRunNow()
            switch outcome {
            case "queued":
                guard granted == nil else { return nil }
                if since == nil { since = firstAsked }
                if queuedAt == nil { queuedAt = now }
                if checking == nil { checkAt = now + settings.checkEvery }
                let text = Self.waitingLine(payload)
                if text != said {
                    note(text)
                    said = text
                    noteAt = now + settings.noteEvery
                }
            case "granted":
                guard granted == nil, confirming == nil, let given = Self.place(payload) else { return nil }
                if since == nil { since = firstAsked }
                noteAt = nil
                checking = nil
                checkAt = nil
                switch lock(given.number) {
                case .busy:
                    // A run outside the desk took the file in the gap: the desk
                    // puts the request back first and grants again.
                    _ = line?.send("load_place_missed", ["token": .string(given.token)])
                case let .locked(descriptor):
                    lockDescriptor = descriptor
                    fallthrough
                case .fileless:
                    granted = given
                    granted?.heldSince = Date()
                    guard let id = line?.send("load_place_locked", ["token": .string(given.token)]) else {
                        return lost("the helper closed the connection")
                    }
                    confirming = (id, now + settings.answerPatience)
                }
            case "holding":
                guard !event, var held = granted else { return nil }
                if case let .string(token)? = payload["token"] { held.token = token }
                if let share = Self.share(payload["share"]) { held.share = share }
                return .held(held)
            case "nested":
                guard !event else { return nil }
                guard granted == nil, let share = Self.share(payload["share"]), let outer = outerToken else {
                    return giveUp("an answer of nesting that names no place")
                }
                line?.close()
                line = nil
                return .nested(outerShare ?? share, outer: outer)
            case "beside":
                // Inside a project's queue, and whoever holds the places waits
                // for it (task 543): the run goes at once.
                guard granted == nil, case let .string(token)? = payload["token"], let share = Self.share(payload["share"])
                else { return nil }
                line?.close()
                line = nil
                note("beside the queue: the runs in it wait for the place this one is inside")
                return .nested(share, outer: token)
            case "outside":
                guard !event else { return nil }
                if granted != nil { return giveUp("the helper said outside") }
                line?.close()
                line = nil
                let reason: String = if case let .string(reason)? = payload["reason"] { reason } else { "unknown" }
                return .outside(reason)
            case "stop":
                heardStop(.event(type: LoadPlaceWire.type, payload: payload))
                // Its place is no longer its own, and nobody signals a
                // command that has not started: it never does. A holder's
                // script is signalled, and the holder goes with it.
                if case .run = options.mode, stopped { return .quit(Self.stoppedCode) }
            case "pause":
                guard event, granted != nil else { return event ? nil : giveUp("a pause of no run") }
                unread.append(.event(type: LoadPlaceWire.type, payload: payload))
            default:
                return event ? nil : giveUp("an answer of an unknown kind, \(outcome)")
            }
            return nil
        }

        while true {
            let now = loadRunNow()
            if let at = askAt, now >= at {
                askAt = nil
                if line == nil {
                    do {
                        let opened = try openLine()
                        events.watch(socket: opened.descriptor)
                        line = opened
                    } catch {
                        let reason = switch error {
                        case .noHelper: "no helper at \(settings.socketPath)"
                        case .denied:
                            Self.sandboxReason(environment: settings.environment, socketPath: settings.socketPath)
                        default: "cannot reach the helper: \(error)"
                        }
                        let why: SaqlumeRunWhy = if case .denied = error { .sandbox } else { .noAnswer }
                        if isPatient, reconnectUntil == nil, why == .noAnswer {
                            note("inside a project's queue: waiting for the helper (\(reason))")
                            reconnectUntil = now + settings.reconnectFor
                        }
                        if let until = reconnectUntil, now < until {
                            askAt = now + settings.retryEvery
                        } else if reconnectUntil == nil {
                            return giveUp(reason, why)
                        } else {
                            return giveUp("lost the helper")
                        }
                    }
                }
                if let current = line {
                    if firstAsked == nil { firstAsked = Date() }
                    if let id = current.send("take_load_place", takeRequest(holding: granted)) {
                        asking = (id, now + settings.answerPatience)
                    } else if let gone = lost("the helper closed the connection") {
                        return gone
                    }
                }
            }

            if let at = checkAt, now >= at {
                checkAt = nil
                if let id = line?.askWhetherItAnswers() {
                    checking = (id, now + settings.answerPatience)
                } else if let gone = lost("the helper closed the connection") {
                    return gone
                }
            }

            let deadline = [
                asking?.by, confirming?.by, checking?.by, askAt, checkAt, noteAt, owner == nil ? nil : ownerAt,
            ]
                .compactMap { $0 }.min()
            let wakes = events.wait(deadline.map { $0 - loadRunNow() })
            for case let .signal(signal) in wakes {
                if let code = quitting(on: signal) {
                    releaseLock()
                    line?.close()
                    line = nil
                    return .quit(code)
                }
            }

            if let current = line {
                var messages = current.drain()[...]
                while let message = messages.popFirst() {
                    switch message {
                    case let .answer(id, payload, error) where id == asking?.id:
                        asking = nil
                        if let error {
                            guard Self.asksLater(error.code) else { return giveUp(error.code) }
                            let now = loadRunNow()
                            let until = retryUntil ?? now + settings.retryFor
                            retryUntil = until
                            guard now < until else { return giveUp("the helper is still starting") }
                            askAt = now + settings.retryEvery
                        } else if let payload {
                            answered = true
                            retryUntil = nil
                            reconnectUntil = nil
                            if let result = handle(payload, event: false) { return leaving(result, messages) }
                        }
                    case let .answer(id, payload, _) where id == confirming?.id:
                        confirming = nil
                        if payload?["counted"] == .bool(true), let granted {
                            return leaving(.held(granted), messages)
                        }
                        // Not a grant the desk knows: the lock goes, and the
                        // request is made afresh on a new connection.
                        releaseLock()
                        granted = nil
                        if let gone = lost("the desk did not count the lock") { return gone }
                    case let .answer(id, _, _) where id == checking?.id:
                        checking = nil
                        checkAt = loadRunNow() + settings.checkEvery
                    case let .event(type, payload) where type == LoadPlaceWire.type:
                        if let result = handle(payload, event: true) { return leaving(result, messages) }
                    default:
                        break
                    }
                    if line == nil { break }
                }
                if current.closed, line === current, let gone = lost("the helper closed the connection") {
                    return gone
                }
            }

            let later = loadRunNow()
            if let pending = asking, later >= pending.by {
                if !answered {
                    return giveUp("no answer from the helper in \(Int(settings.answerPatience)) s")
                }
                if let gone = lost("no answer from the helper") { return gone }
            }
            if let pending = confirming, later >= pending.by, let gone = lost("no answer from the helper") {
                return gone
            }
            if let pending = checking, later >= pending.by, let gone = lost("no answer from the helper") {
                return gone
            }
            if let at = noteAt, later >= at, let queuedAt {
                note("still waiting for a place, \(Int((later - queuedAt) / 60)) min")
                noteAt = later + settings.noteEvery
            }
            if let owner, later >= ownerAt {
                ownerAt = later + settings.ownerEvery
                if settings.parentPID() != owner {
                    releaseLock()
                    return .quit(0)
                }
            }
        }
    }

    /// Holds the place while `finished` says the run goes on: reads the
    /// owner's stop and the desk's pauses, and finds the helper again when
    /// the connection breaks, with `holding`, or `parked` for a run that
    /// stands, so a new helper counts it as it is. The lock stays the whole
    /// while but for a pause: the command goes on whatever the helper does.
    /// `root` is the process whose tree the run is.
    private func keep(_ start: Place?, root: pid_t, until finished: ([LoadRunEvents.Wake]) -> Bool) {
        let keeper = Keeper(client: self, place: line == nil ? nil : start, root: root)
        let before = unread
        unread = []
        for message in before { keeper.hear(message) }
        let tick = min(1, settings.ownerEvery)
        while true {
            keeper.act()
            let now = loadRunNow()
            let deadline = min(keeper.deadline ?? .infinity, now + tick)
            let wakes = events.wait(deadline - loadRunNow())
            if let current = line {
                for message in current.drain() { keeper.hear(message) }
                if current.closed, line === current { keeper.lost() }
            }
            keeper.expire()
            if finished(wakes) { return }
            if wakes.contains(where: { if case .signal = $0 { true } else { false } }) { keeper.toldToEnd() }
            if keeper.stands, keeper.isEnding {
                // The run is told to end: its tree goes on to hear it, with
                // no place and no helper to stop it again. The word of a
                // pause may come after the signal: the tree stood by then.
                keeper.leave()
                if case .hold = options.mode { return }
            }
        }
    }

    // MARK: - Parts

    /// The helper's socket. A sandbox's refusal of it (`EPERM`, `EACCES`) is
    /// `denied`: the run goes at once, as with no helper, and is not tried
    /// again, for a process's sandbox does not change (task 149).
    private func openLine() throws(LoadRunLine.Failure) -> LoadRunLine {
        do {
            return try settings.connect(settings.socketPath)
        } catch let failure as LoadRunLine.Failure {
            throw failure
        } catch {
            throw .unreachable(String(describing: error))
        }
    }

    /// Why a run a sandbox keeps off the socket goes at once, said to the
    /// agent that started it: which setting of the owner's lets it queue.
    /// A non-empty `CODEX_SANDBOX`, set by Codex on every command of its
    /// sandbox, picks Codex's words; whether the run goes at once is
    /// `connect`'s to say, never the variable's.
    static func sandboxReason(environment: [String: String], socketPath: String) -> String {
        if let sandbox = environment["CODEX_SANDBOX"], !sandbox.isEmpty {
            return "Codex sandbox; to queue, the owner sets sandbox_workspace_write.network_access = true, "
                + "all network, or the narrower, experimental unix_sockets: saqlume's README"
        }
        let socket = LiveHelperDaemon.homeRelative(socketPath, home: NSHomeDirectory())
        return "a sandbox keeps it off \(socket); to queue, the owner allows that socket: saqlume's README"
    }

    /// The owner's stop, from a message of any kind; marked before the
    /// command's end is seen, so the run ends as stopped whatever its code.
    private func heardStop(_ message: LoadRunLine.Message) {
        guard case let .event(type, payload) = message, type == LoadPlaceWire.type,
              payload["outcome"] == .string("stop"), !stopped
        else { return }
        stopped = true
        stopWords = Self.stopWords(payload["by"])
        note(stopWords)
    }

    /// The words of a stop by its `by` (task 152): a reason a newer helper
    /// adds is the helper's, never the owner's.
    static func stopWords(_ by: JSONValue?) -> String {
        switch by {
        case .string("owner"): "stopped by the owner"
        case .string("yield"): "stopped to make room for a run that cannot wait"
        case .string("owner_back"): "stopped: the owner is back"
        case .string("on_battery"): "stopped: \(HostWords.current.theMachine) is on battery"
        case .string("hot"): "stopped: \(HostWords.current.theMachine) is too hot"
        // The first helpers sent no reason with the owner's stop.
        case nil: "stopped by the owner"
        default: "stopped by the helper"
        }
    }

    /// The words of a pause by its `by` (task 152).
    static func pauseWords(_ by: String) -> String {
        switch by {
        case "owner": "paused by the owner"
        case "yield": "paused to make room for a run that cannot wait"
        case "owner_back": "paused: the owner is back"
        case "on_battery": "paused: \(HostWords.current.theMachine) is on battery"
        case "hot": "paused: \(HostWords.current.theMachine) is too hot"
        default: "paused by the helper"
        }
    }

    static let waitWords = "may go on, waiting for a place"

    static func goneOnWords(after seconds: Double) -> String { "went on after " + span(seconds) }

    /// A run that waits ends on INT, TERM or HUP as its command would; a
    /// holder ends only on USR1, the word of `release_check_slot`.
    private func quitting(on signal: Int32) -> Int32? {
        switch options.mode {
        case .run: 128 + signal
        case .hold: signal == SIGUSR1 ? 0 : nil
        }
    }

    /// `runtime_stage_unavailable` is the helper still starting or not yet
    /// knowing the caller's session (`stageUnavailable`, `sessionUnsettled`);
    /// `runtime_unavailable` a router whose runtime is not up yet.
    private static func asksLater(_ code: String) -> Bool {
        code == "runtime_stage_unavailable" || code == "runtime_unavailable"
    }

    private func takeRequest(holding: Place?, parked: Standing? = nil) -> [String: JSONValue] {
        var payload: [String: JSONValue] = [
            "label": .string(String(label.prefix(LoadPlaceRequest.wordCharacters))),
            "command": .array(commandWords.map { .string($0) }),
            "cwd": .string(String(settings.cwd.prefix(4_096))),
            "pauses": .bool(true),
        ]
        if let thread = settings.environment["CODEX_THREAD_ID"], thread.count == 36, UUID(uuidString: thread) != nil {
            payload["thread"] = .string(thread)
        }
        if let since { payload["since"] = .string(ProtocolCodec.wireMoment(since)) }
        if let parked {
            payload["parked"] = .object([
                "token": .string(parked.token), "by": .string(parked.by),
                "since": .string(ProtocolCodec.wireMoment(parked.since)),
                "share": holding.map { Self.wire($0.share) } ?? .null,
            ].filter { $0.value != .null })
        } else if let holding {
            var held: [String: JSONValue] = [
                "place": .number(Double(holding.number)), "token": .string(holding.token),
            ]
            held["share"] = Self.wire(holding.share)
            held["held_since"] = holding.heldSince.map { .string(ProtocolCodec.wireMoment($0)) }
            payload["holding"] = .object(held)
        } else if let outerToken {
            payload["inside"] = .string(outerToken)
        }
        let within = QueueInside(environment: settings.environment).places
        if !within.isEmpty { payload["within"] = .array(within.map { .string($0.token) }) }
        if case let .hold(hold) = options.mode { payload["owner"] = .number(Double(hold.owner)) }
        if let asked = options.loadClass ?? settings.environment["SAQLUME_RUN_CLASS"], !asked.isEmpty {
            payload["class"] = .string(String(asked.prefix(64)))
        }
        return payload
    }

    /// The token of the place the wrapper runs inside, as the run around it
    /// exported it.
    private var outerToken: String? {
        guard let token = settings.environment["SAQLUME_RUN_PLACE"], !token.isEmpty, token.count <= 128 else {
            return nil
        }
        return token
    }

    /// The share of the run around this one, as its environment has it: the
    /// desk tells the share of a run given a place now, and the outer one may
    /// have begun with another (task 558).
    private var outerShare: LoadShare? {
        func number(_ name: String) -> Int? {
            settings.environment[name].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        }
        guard let cpus = number("SAQLUME_RUN_CPUS"), let memory = number("SAQLUME_RUN_MEMORY_MB") else { return nil }
        return LoadShare(cpus: cpus, memoryMB: memory)
    }

    private var label: String {
        if let label = options.label, !label.isEmpty { return label }
        return commandWords.joined(separator: " ")
    }

    private var commandWords: [String] {
        let words: [String] = switch options.mode {
        case let .run(command): command
        case let .hold(hold): hold.command.split(whereSeparator: \.isWhitespace).map(String.init)
        }
        return words.prefix(LoadPlaceRequest.commandWords).map { String($0.prefix(LoadPlaceRequest.wordCharacters)) }
    }

    /// The line a place's file holds, as `_check_slot_holders` shows it: a
    /// holder's label is its script's, which names its pid already.
    private var fileLabel: String {
        switch options.mode {
        case .hold: label
        case .run:
            "\(label) (pid \(getpid()), since \(Self.clockTime()))"
        }
    }

    /// `date +%H:%M`, as `check.sh` names the start of its run.
    static func clockTime() -> String {
        var now = time(nil)
        var parts = tm()
        localtime_r(&now, &parts)
        return String(format: "%02d:%02d", parts.tm_hour, parts.tm_min)
    }

    /// Locks file `place` of the file queue as the perl holder does: the
    /// label written in it for `_check_slot_holders`, the descriptor
    /// close-on-exec.
    private func lock(_ place: Int) -> LockTry {
        let directory = settings.placesDirectory
        if mkdir(directory, 0o700) != 0, errno != EEXIST { return .fileless }
        let descriptor = open("\(directory)/\(place)", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return .fileless }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            close(descriptor)
            return busy ? .busy : .fileless
        }
        ftruncate(descriptor, 0)
        let text = Array((fileLabel + "\n").utf8)
        _ = text.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) }
        return .locked(descriptor)
    }

    private func releaseLock() {
        guard lockDescriptor >= 0 else { return }
        close(lockDescriptor)
        lockDescriptor = -1
    }

    /// An empty folder of this run's own for `CHECK_QUEUE_DIR`: a check or a
    /// copy of the file queue under the wrapper takes its place there at
    /// once, rather than waiting for a second file of the shared queue (н.11).
    private func makePrivateQueue(named name: String) -> String? {
        let base = (settings.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp")
        let parent = (base as NSString).appendingPathComponent("saqlume-run-\(getuid())")
        if mkdir(parent, 0o700) != 0, errno != EEXIST { return nil }
        let folder = (parent as NSString).appendingPathComponent(name.replacingOccurrences(of: "/", with: "_"))
        try? FileManager.default.removeItem(atPath: folder)
        guard mkdir(folder, 0o700) == 0 else { return nil }
        return folder
    }

    private func cleanUp() {
        if let privateQueue {
            try? FileManager.default.removeItem(atPath: privateQueue)
            self.privateQueue = nil
        }
        releaseLock()
        line?.close()
        line = nil
    }

    /// A line for whoever waits on the wrapper: a run's stderr; a holder's
    /// notes until its script has the place, then its stderr and its log.
    private func note(_ text: String) {
        let line = "saqlume-run: \(text)"
        switch options.mode {
        case .run:
            settings.say(line)
        case let .hold(hold):
            if readyWritten {
                settings.say(line)
                if let log = hold.log { Self.append(line, to: log) }
            } else {
                Self.append(line, to: hold.notes)
            }
        }
    }

    private static func append(_ line: String, to path: String) {
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        let bytes = Array((line + "\n").utf8)
        _ = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
    }

    // MARK: - Keeping a place

    /// A run that stands without a place (task 152).
    private struct Standing {
        var token: String
        /// The last reason heard, as the desk spelled it: a helper that
        /// comes back is told it.
        var by: String
        let since: Date
        let at: Double
        /// Its log is the desk of periodic tasks' to write.
        var silent: Bool
    }

    /// What `keep` knows of the place, between one wait and the next. The
    /// helper stops the run's tree and lets it go on; here is only the lock:
    /// let go on `pause`, taken again on `granted`. Where no helper is left
    /// to do it, the run takes a place and goes on by itself: for want of
    /// the queue no run stands for good.
    private final class Keeper {
        private unowned let client: LoadRunClient
        private let root: pid_t
        /// The place held, or held last; nil once the desk is let go.
        private var place: Place?
        private var standing: Standing?
        /// The tree was stopped, and this run did not wake it itself: the
        /// helper that counted the lock may be gone before it did.
        private var asleep = false
        /// The run left the desk to end: nobody stops its tree by right.
        private var left = false
        /// Till when a signal heard says the run is to end.
        private var endingUntil: Double?
        /// When the tree is woken again, and till when: a pause on its way
        /// as the run left may stop it after, with the helper gone from it,
        /// or the table could not be read (#465).
        private var wakeAt: Double?
        private var wakeUntil = 0.0
        /// The helper knows of pauses and wakes what it lets go on.
        private var helperWakes = true
        private var asking: (id: String, by: Double)?
        private var parking: (id: String, by: Double)?
        /// A lock taken after a pause and not counted yet.
        private var confirming: (id: String, by: Double, place: Place)?
        /// The question whether the helper still answers, and when the next
        /// is due: only while the run stands.
        private var checking: (id: String, by: Double)?
        private var checkAt: Double?
        private var askAt: Double?
        /// When the places are tried without the helper.
        private var lockAt: Double?
        private var reconnectUntil: Double?
        private var retryUntil: Double?

        init(client: LoadRunClient, place: Place?, root: pid_t) {
            self.client = client
            self.place = place
            self.root = root
        }

        var stands: Bool { standing != nil }

        var isEnding: Bool { endingUntil.map { loadRunNow() < $0 } ?? false }

        func toldToEnd() { endingUntil = loadRunNow() + settings.overtakenFor }

        var deadline: Double? {
            [asking?.by, parking?.by, confirming?.by, checking?.by, askAt, checkAt, lockAt, wakeAt]
                .compactMap { $0 }.min()
        }

        private var settings: LoadRunSettings { client.settings }

        // MARK: What is due

        func act() {
            let now = loadRunNow()
            if let at = lockAt, now >= at { lockAlone(now) }
            if let at = wakeAt, now >= at { wakeWhole() }
            check(now)
            guard let at = askAt, now >= at, let held = place else { return }
            askAt = nil
            if client.line == nil {
                guard let opened = try? client.openLine() else {
                    if let until = reconnectUntil, now < until || keepsLooking {
                        askAt = now + settings.retryEvery
                    } else {
                        stopLooking("lost the helper")
                    }
                    return
                }
                client.events.watch(socket: opened.descriptor)
                client.line = opened
            }
            let request = client.takeRequest(holding: held, parked: standing)
            if let id = client.line?.send("take_load_place", request) {
                asking = (id, now + settings.answerPatience)
            } else {
                lost()
            }
        }

        /// Asks a helper that owes a standing run nothing whether it is there.
        private func check(_ now: Double) {
            guard standing != nil, client.line != nil, asking == nil, parking == nil, confirming == nil else {
                checking = nil
                checkAt = nil
                return
            }
            guard checking == nil else { return }
            guard let at = checkAt else {
                checkAt = now + settings.checkEvery
                return
            }
            guard now >= at else { return }
            checkAt = nil
            if let id = client.line?.askWhetherItAnswers() {
                checking = (id, now + settings.answerPatience)
            } else {
                lost()
            }
        }

        func expire() {
            let now = loadRunNow()
            if [asking?.by, parking?.by, confirming?.by, checking?.by].contains(where: { $0.map { now >= $0 } ?? false }) { lost() }
        }

        // MARK: What is heard

        func hear(_ message: LoadRunLine.Message) {
            switch message {
            case let .answer(id, payload, error) where id == asking?.id:
                asking = nil
                if let error {
                    refused(error.code)
                } else {
                    answered(payload ?? [:])
                }
            case let .answer(id, payload, _) where id == parking?.id:
                parking = nil
                if payload?["counted"] != .bool(true), !client.stopped { takeBack() }
            case let .answer(id, payload, _) where id == confirming?.id:
                guard let taken = confirming?.place else { return }
                confirming = nil
                if payload?["counted"] == .bool(true) {
                    goOn(in: taken, waking: !helperWakes)
                } else if !client.stopped {
                    client.releaseLock()
                    lost()
                }
            case let .answer(id, _, _) where id == checking?.id:
                checking = nil
            case let .event(type, payload) where type == LoadPlaceWire.type:
                switch payload["outcome"] {
                case .string("pause"): paused(payload)
                case .string("granted"): granted(payload)
                default: client.heardStop(message)
                }
            default:
                break
            }
        }

        private func refused(_ code: String) {
            let now = loadRunNow()
            let until = retryUntil ?? now + settings.retryFor
            retryUntil = until
            if LoadRunClient.asksLater(code), now < until || mustWaitForHelper {
                askAt = now + settings.retryEvery
            } else {
                stopLooking("the helper refused the place back (\(code))")
            }
        }

        private func answered(_ payload: [String: JSONValue]) {
            let outcome: String = if case let .string(word)? = payload["outcome"] { word } else { "" }
            switch (outcome, standing != nil) {
            case ("holding", false):
                // A new helper may give a token of its own; the command
                // keeps the one it started with.
                if case let .string(token)? = payload["token"] { place?.token = token }
                wake()
            case ("pause", true):
                helperWakes = true
                if case let .string(token)? = payload["token"] { standing?.token = token }
                paused(payload)
            case ("queued", true):
                // A helper from before the pauses: it gives a place, and
                // the tree is this run's own to wake.
                helperWakes = false
            case ("granted", true):
                helperWakes = false
                granted(payload)
            default:
                return stopLooking("the helper did not take the place back")
            }
            reconnectUntil = nil
            retryUntil = nil
        }

        /// The tree is stopped by the helper already: the lock goes, and the
        /// desk is told. Told again, only the reason is new.
        private func paused(_ payload: [String: JSONValue]) {
            guard !client.stopped, let held = place else { return }
            let by: String = if case let .string(word)? = payload["by"] { word } else { "" }
            let silent = payload["silent"] == .bool(true)
            // Paused again before the last lock was said to be counted.
            if let taken = confirming?.place {
                confirming = nil
                goOn(in: taken, waking: false)
            }
            if var now = standing {
                if now.by != by, !silent {
                    client.note(by == "yield" ? LoadRunClient.waitWords : LoadRunClient.pauseWords(by))
                }
                now.by = by
                now.silent = silent
                standing = now
                return
            }
            client.releaseLock()
            asleep = true
            wakeAt = nil
            standing = Standing(
                token: held.token, by: by, since: Date(), at: loadRunNow(), silent: silent)
            if !silent { client.note(LoadRunClient.pauseWords(by)) }
            if let id = client.line?.send("load_place_paused", ["token": .string(held.token)]) {
                parking = (id, loadRunNow() + settings.answerPatience)
            } else {
                lost()
            }
        }

        private func granted(_ payload: [String: JSONValue]) {
            guard standing != nil, confirming == nil, !client.stopped, var given = LoadRunClient.place(payload)
            else { return }
            switch client.lock(given.number) {
            case .busy:
                _ = client.line?.send("load_place_missed", ["token": .string(given.token)])
                return
            case let .locked(descriptor):
                client.lockDescriptor = descriptor
            case .fileless:
                break
            }
            given.heldSince = Date()
            // Its command has the share it was started with.
            if let share = place?.share { given.share = share }
            if let id = client.line?.send("load_place_locked", ["token": .string(given.token)]) {
                confirming = (id, loadRunNow() + settings.answerPatience, given)
            } else {
                confirming = ("", loadRunNow(), given)
                lost()
            }
        }

        /// The desk did not count the pause: to it the run goes on in its
        /// place. The lock is taken again, or the desk asked afresh.
        private func takeBack() {
            guard standing != nil, let held = place else { return }
            switch client.lock(held.number) {
            case .busy: return lost()
            case let .locked(descriptor): client.lockDescriptor = descriptor
            case .fileless: break
            }
            goOn(in: held, waking: true)
        }

        // MARK: Going on

        private func goOn(in taken: Place, waking: Bool) {
            if let standing, !standing.silent {
                client.note(LoadRunClient.goneOnWords(after: loadRunNow() - standing.at))
            }
            place = taken
            standing = nil
            lockAt = nil
            if waking { wake() }
        }

        private func wake() {
            guard asleep else { return }
            asleep = false
            wakeUntil = loadRunNow() + settings.endFor
            wakeWhole()
        }

        private func wakeWhole() {
            let whole = settings.wakeTree(root)
            let next = loadRunNow() + settings.retryEvery
            wakeAt = (left || !whole) && next < wakeUntil ? next : nil
        }

        /// The run is told to end: off the desk first, so nobody stops its
        /// tree again, and then it goes on.
        func leave() {
            forget()
            standing = nil
            lockAt = nil
            left = true
            wake()
        }

        /// No helper: the place files are the queue, as they are for the
        /// runs outside the desk. A free file is a place only while fewer
        /// runs go than there are places, those in files past the last one
        /// among them: looked at with the lock in hand, or two that came at
        /// once would each count the other out.
        private func lockAlone(_ now: Double) {
            guard standing != nil, let held = place else { return }
            let places = max(1, settings.settingsNow?()[.runsAtOnce] ?? held.places)
            let files = DirectoryLoadPlaceFiles(directory: settings.placesDirectory)
            for number in 1...places {
                switch client.lock(number) {
                case .busy: continue
                case let .locked(descriptor):
                    let others = (Array(1...places) + files.beyond(places)).filter { $0 != number }
                    guard files.probe(others).taken.count < places else {
                        close(descriptor)
                        // Not in step with another that let its own go.
                        lockAt = now + settings.retryEvery * Double.random(in: 1...2)
                        return
                    }
                    client.lockDescriptor = descriptor
                case .fileless: break
                }
                goOn(in: held, waking: true)
                place = nil
                return
            }
            lockAt = now + settings.retryEvery
        }

        // MARK: The helper gone

        /// A periodic command is the helper's, this one or the next, which
        /// takes the run up (task 357): no one else lets one that stands go
        /// on.
        private var mustWaitForHelper: Bool { standing?.silent == true && !client.stopped }

        /// With no helper there to answer, one inside a periodic command looks
        /// for the next for as long as it takes: let go, its place would be
        /// nobody's to pause or to give up.
        private var keepsLooking: Bool { mustWaitForHelper || insideRoutine && !client.stopped }

        /// Under either name of the run's variable (task 393).
        private var insideRoutine: Bool {
            RoutineCommandRunner.variableFamilies.contains { !(settings.environment[$0 + "RUN"] ?? "").isEmpty }
        }

        private func forget() {
            client.line?.close()
            client.line = nil
            asking = nil
            parking = nil
            confirming = nil
            checking = nil
            checkAt = nil
            askAt = nil
        }

        func lost() {
            // A lock taken and not counted is held all the same, and asked
            // back with `holding`; the tree goes on once the helper said so.
            if let taken = confirming?.place {
                goOn(in: taken, waking: false)
            }
            forget()
            guard place != nil else { return }
            // Stopped while it stood: the helper that said so ends it, and
            // one that went before it could is not waited for.
            if client.stopped, standing != nil {
                place = nil
                return leave()
            }
            let now = loadRunNow()
            let until = reconnectUntil ?? now + settings.reconnectFor
            reconnectUntil = until
            guard now < until || keepsLooking else { return stopLooking("lost the helper") }
            askAt = now + settings.retryEvery
        }

        private func stopLooking(_ why: String) {
            forget()
            if mustWaitForHelper {
                askAt = loadRunNow() + settings.retryEvery
                return
            }
            if standing != nil {
                client.note("\(why); taking a place without it")
                lockAt = loadRunNow()
                return
            }
            if place != nil { client.note("\(why); the place is held until the end all the same") }
            place = nil
            wake()
        }
    }

    // MARK: - Reading the desk

    private static func place(_ payload: [String: JSONValue]) -> Place? {
        guard case let .string(token)? = payload["token"], let number = integer(payload["place"]), number > 0,
              let share = share(payload["share"])
        else { return nil }
        return Place(number: number, token: token, places: integer(payload["places"]) ?? number, share: share)
    }

    private static func wire(_ share: LoadShare) -> JSONValue {
        .object(["cpus": .number(Double(share.cpus)), "memory_mb": .number(Double(share.memoryMB))])
    }

    private static func share(_ value: JSONValue?) -> LoadShare? {
        guard case let .object(fields)? = value, let cpus = integer(fields["cpus"]),
              let memory = integer(fields["memory_mb"])
        else { return nil }
        return LoadShare(cpus: cpus, memoryMB: memory)
    }

    static func integer(_ value: JSONValue?) -> Int? {
        guard case let .number(number)? = value, number.rounded() == number, abs(number) < 1e15 else { return nil }
        return Int(number)
    }

    /// «waiting for a place: taken by check.sh (session total review), …;
    /// 2nd in the queue». In a project's queue ([namingAhead]) those who wait
    /// ahead are named too, the nearest to a place first: «…; behind merge #12,
    /// merge #14; 3rd in the queue» (requirement 6 of task 543).
    static func waitingLine(_ payload: [String: JSONValue], namingAhead: Bool = false) -> String {
        let position = integer(payload["position"]) ?? 0
        var holders: [String] = []
        if case let .array(parties)? = payload["holders"] {
            for case let .object(party) in parties { holders.append(describe(party)) }
        }
        let why = if payload["held"] == .bool(true) {
            "the owner holds the queue"
        } else if let busy = busy(payload["busy"]) {
            busy
        } else if holders.isEmpty {
            "no place is free yet"
        } else {
            "taken by " + holders.joined(separator: ", ")
        }
        var ahead: [String] = []
        if namingAhead, case let .array(parties)? = payload["ahead"] {
            for case let .object(party) in parties { ahead.append(describe(party)) }
        }
        let behind = if ahead.isEmpty {
            ""
        } else {
            "; behind " + ahead.prefix(aheadNamed).joined(separator: ", ")
                + (ahead.count > aheadNamed ? " and \(ahead.count - aheadNamed) more" : "")
        }
        return "waiting for a place: \(why)\(behind); \(ordinal(position)) in the queue"
    }

    /// Why a free place is not given (task 570); nil for a reason a newer
    /// helper adds.
    private static func busy(_ value: JSONValue?) -> String? {
        guard case let .object(why)? = value else { return nil }
        if why["memory"] == .bool(true) { return "the computer is short of memory" }
        guard let cores = integer(why["cores"]), let all = integer(why["of"]) else { return nil }
        return "the computer is busy beside the runs, \(cores) of \(all) cores"
    }

    /// How many of those who wait ahead a line names.
    static let aheadNamed = 5

    private static func describe(_ party: [String: JSONValue]) -> String {
        var name: String
        if case let .string(label)? = party["label"], !label.isEmpty {
            name = label
        } else if case let .array(words)? = party["command"] {
            name = words.compactMap { if case let .string(word) = $0 { word } else { nil } }.joined(separator: " ")
        } else {
            name = ""
        }
        if name.isEmpty { name = "a run" }
        // The name the window shows; the id is a long key nobody reads, so
        // a helper that sends no name gets none said.
        if case let .string(session)? = party["session_name"], !session.isEmpty {
            name += " (session \(session))"
        }
        return name
    }

    private static func ordinal(_ number: Int) -> String {
        let suffix = switch (number % 10, number % 100) {
        case (_, 11...13): "th"
        case (1, _): "st"
        case (2, _): "nd"
        case (3, _): "rd"
        default: "th"
        }
        return "\(number)\(suffix)"
    }

    /// `3m12s`, as `check_queue.sh` writes the wait.
    static func span(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds))
        return "\(whole / 60)m" + String(format: "%02ds", whole % 60)
    }
}

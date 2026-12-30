#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Where `saqlume-run --queue` asks, what it reads, and how long it waits for
/// what. `main` fills it from the process; a case sets every wait short.
struct QueueRunSettings {
    /// The helper's socket, as `saqlume-mcp` finds it.
    var socketPath: String
    /// How the socket is reached; a case puts a sandbox's refusal here.
    var connect: (String) throws -> LoadRunLine = { try LoadRunLine.connect(to: $0) }
    /// The queues' descriptions.
    var store: QueueStore
    var placesRoot: String = QueuePlaceFiles.defaultRoot
    /// The wrapper's own environment: the command's, with its place added.
    var environment: [String: String]
    var cwd: String
    /// How long the helper may take to answer a request.
    var answerPatience: Double = 5
    /// How often a helper that is not there is tried again.
    var retryEvery: Double = 1
    /// How long a helper is looked for before the files are tried without
    /// it: one restarted is back in seconds, and whoever took a place in them
    /// would pass by all who wait.
    var helperFor: Double = 60
    /// How often the files are tried without a helper.
    var tryEvery: Double = 1
    /// How often a helper that owes a waiter no answer is asked for one.
    var checkEvery: Double = 60
    /// A waiter says it still waits at least this often.
    var noteEvery: Double = 60
    var watchedSignals: [Int32] = []
    var defaultSignals: [Int32] = []
    /// Whether this process is inside a command.
    var inside: (ProcessIdentity) -> QueueAncestry.Answer = { QueueAncestry.answer(of: getpid(), under: $0) }
    var identity: (pid_t) -> ProcessIdentity? = {
        (try? SystemServices.libprocSystem().processMetadata(pid: $0))??.identity
    }
    /// A line for whoever started the wrapper: its stderr.
    var say: (String) -> Void
    /// What came of a landing: its stdout.
    var tell: (String) -> Void = { _ in }
    /// This program, for a landing to start itself again.
    var program = Bundle.main.executablePath ?? CommandLine.arguments[0]
}

/// `saqlume-run --queue <name> -- <command>` (task 543): takes a place in a
/// queue of the project it is started in, runs the command in it and lets it
/// go as the command ends.
///
/// Where a run goes at once for want of the queue of runs (`LoadRunClient`),
/// here nothing goes past: two merges at a time are what the queue is for. The
/// limit is the place files' (`QueuePlaceFiles`), whatever becomes of the
/// helper; the helper keeps the order. With none the files are tried as they
/// are, and the wrapper says the order is nobody's.
///
/// Everything happens on the calling thread, in one event loop.
final class QueueRunClient {
    /// The wrapper's own code when the command was not started: the queue is
    /// not there, or a place cannot be had. `EX_TEMPFAIL`.
    static let refusedCode: Int32 = 75

    /// Which of a landing's two places it is (task 545).
    enum Landing: Equatable {
        /// The place of the branch being landed, held till it is in `into`.
        case onward(into: String)
        /// The place of the target, taken inside the place of `branch`.
        case last(branch: String)
    }

    private struct Held {
        let number: Int
        let token: String
        let lock: QueuePlaceLock
        let since: Date
    }

    private enum Obtained {
        case held(Held)
        /// Inside the queue's place already: no second one is taken.
        case nested
        case refused(String)
        /// The wrapper ends before its command started, with this code.
        case quit(Int32)
    }

    private let name: String
    private let label: String?
    private let command: [String]
    /// The command as the window shows it, when that is not `command`.
    private let shown: [String]?
    private let landing: Landing?
    private let waits: LoadRunOptions.Waits?
    private let settings: QueueRunSettings
    private let events: LoadRunEvents
    private let project: String
    private let files: QueuePlaceFiles
    private let around: QueueInside
    private var line: LoadRunLine?
    /// When the request first stood in the queue, by which it comes back to
    /// its turn.
    private var since: Date?
    /// A helper that is not to be asked: a sandbox keeps the run off it, or
    /// it is older than the queues.
    private var deaf = false
    private var stopped = false
    private let startedAt = loadRunNow()

    init(
        queue: String, label: String?, command: [String], shown: [String]? = nil, landing: Landing? = nil,
        waits: LoadRunOptions.Waits? = nil, settings: QueueRunSettings
    ) {
        name = queue
        self.shown = shown
        self.landing = landing
        self.waits = waits
        self.label = label
        self.command = command
        self.settings = settings
        events = LoadRunEvents(signals: settings.watchedSignals)
        project = QueueProject.root(of: settings.cwd)
        files = QueuePlaceFiles(project: project, name: queue, root: settings.placesRoot)
        around = QueueInside(environment: settings.environment)
    }

    /// The command's code, `128 + n` for one a signal ended, 143 for one the
    /// owner stopped, 75 for one refused.
    func run() -> Int32 {
        defer { hangUp() }
        switch obtain() {
        case let .quit(code): return code
        case let .refused(reason):
            note("refused: \(reason)")
            return Self.refusedCode
        case .nested:
            hangUp()
            return runCommand(in: nil)
        case let .held(place):
            note("place \(place.number) of the queue \(name) after \(LoadRunClient.span(loadRunNow() - startedAt))")
            return runCommand(in: place)
        }
    }

    // MARK: - The command

    private func runCommand(in place: Held?) -> Int32 {
        defer { place?.lock.finish() }
        var environment = settings.environment
        if let place { environment[QueueInside.variable] = around.entering(queue, token: place.token) }
        let pid: pid_t
        do {
            pid = try LoadRunCommand.spawn(command, environment: environment, defaultSignals: settings.defaultSignals)
        } catch {
            guard case let .failed(code, message) = error else { return 127 }
            note(message)
            return code
        }
        if let place, let running = settings.identity(pid) { place.lock.runs(running) }
        guard events.watch(child: pid) else { return ended(LoadRunCommand.reap(pid, wait: true) ?? 0) }
        // One that ended before it was watched for wakes nobody.
        if let code = LoadRunCommand.reap(pid, wait: false) { return ended(code) }
        return ended(keep(place, command: pid))
    }

    private func ended(_ code: Int32) -> Int32 {
        // The owner's stop is written to the socket before its signals go.
        for message in line?.drain() ?? [] { heardStop(message) }
        return stopped ? LoadRunClient.stoppedCode : code
    }

    /// Waits for the command, and meanwhile tells the helper, this one or the
    /// next, whose place it is.
    private func keep(_ place: Held?, command pid: pid_t) -> Int32 {
        var askAt: Double? = place != nil && line == nil && !deaf ? loadRunNow() : nil
        var asking: (id: String, by: Double)?
        var touchAt = loadRunNow() + QueuePlaceLock.touchEvery

        func again() {
            hangUp()
            asking = nil
            askAt = deaf ? nil : loadRunNow() + settings.retryEvery
        }

        while true {
            if let place, let at = askAt, loadRunNow() >= at {
                askAt = nil
                if connect() == nil, let id = line?.send(QueuePlaceWire.take, request(holding: place)) {
                    asking = (id, loadRunNow() + settings.answerPatience)
                } else {
                    again()
                }
            }
            let deadline = [asking?.by, askAt, touchAt, loadRunNow() + 1].compactMap { $0 }.min() ?? 0
            for case let .signal(signal) in events.wait(deadline - loadRunNow()) { kill(pid, signal) }
            if let code = LoadRunCommand.reap(pid, wait: false) { return code }
            if loadRunNow() >= touchAt {
                place?.lock.touch()
                touchAt = loadRunNow() + QueuePlaceLock.touchEvery
            }
            if let current = line {
                for message in current.drain() {
                    if case let .answer(id, _, error) = message, id == asking?.id {
                        asking = nil
                        if let error {
                            deaf = Self.isOlder(error.code)
                            again()
                            break
                        }
                    } else {
                        heardStop(message)
                    }
                }
                if line === current, current.closed { again() }
            }
            if let pending = asking, loadRunNow() >= pending.by { again() }
        }
    }

    // MARK: - Taking a place

    private func obtain() -> Obtained {
        let first: QueueDescription
        switch described() {
        case let .success(found): first = found
        case let .failure(refusal):
            if refusal.isUnallowed { tellUnallowed() }
            return .refused(refusal.reason)
        }
        /// The place this process says it is inside, where its own look at
        /// the processes did not tell: the helper is asked.
        var claimed: String?
        if let token = around.token(of: queue), let answer = insideOwnPlace(token, places: first.places) {
            switch answer {
            case .inside: return .nested
            case .outside: break
            case .unknown: claimed = token
            }
        }

        var asking: (id: String, by: Double)?
        var confirming: (id: String, by: Double)?
        var checking: (id: String, by: Double)?
        var checkAt: Double?
        var askAt: Double? = loadRunNow()
        /// When the files may be tried without the helper; nil while it is
        /// in charge.
        var aloneAt: Double?
        /// Why the helper is not in charge.
        var alone = ""
        var saidAlone = false
        var held: Held?
        var said: String?
        var noteAt: Double?
        let waitingSince = loadRunNow()
        let asked = Date()

        func waits(_ text: String) {
            if text != said {
                note(text)
                said = text
                noteAt = loadRunNow() + settings.noteEvery
            }
        }

        /// The helper is not there, or does not answer: it is looked for a
        /// while, and then the files are tried beside.
        func trouble(_ reason: String) {
            hangUp()
            (asking, confirming, checking, checkAt) = (nil, nil, nil, nil)
            alone = reason
            let now = loadRunNow()
            askAt = deaf ? nil : now + settings.retryEvery
            if deaf {
                aloneAt = now
            } else if aloneAt == nil {
                aloneAt = now + settings.helperFor
                waits("waiting for the helper (\(reason))")
            }
        }

        /// The file of a place, taken and found still a place of the queue.
        func lock(_ number: Int, token: String) -> (Held?, Obtained?) {
            switch files.take(number, label: fileLabel, token: token, landing: noted) {
            case .busy: return (nil, nil)
            case let .refused(reason): return (nil, .refused(sandboxed(reason)))
            case let .locked(lock):
                // Under the lock the description stands still.
                switch described() {
                case let .failure(refusal):
                    lock.finish()
                    return (nil, .refused(refusal.reason))
                case let .success(now) where number > now.places:
                    lock.finish()
                    return (nil, nil)
                case .success:
                    return (Held(number: number, token: token, lock: lock, since: Date()), nil)
                }
            }
        }

        func tryAlone() -> Obtained? {
            guard claimed == nil else {
                return .refused("cannot tell whether this command is inside the queue's place already, and no helper to ask (\(alone))")
            }
            if !saidAlone {
                note("no helper to keep the order (\(alone)): taking the first place that is free")
                saidAlone = true
            }
            let now: QueueDescription
            switch described() {
            case let .success(found): now = found
            case let .failure(refusal): return .refused(refusal.reason)
            }
            var holders: [String] = []
            var kept = isKept
            for number in 1...now.places where !kept {
                let (taken, result) = lock(number, token: LoadToken.random())
                if let result { return result }
                if let taken {
                    // The owner may have held the queue since.
                    kept = isKept
                    guard kept else { return .held(taken) }
                    taken.lock.finish()
                } else if let label = files.record(number)?.label {
                    holders.append(label)
                }
            }
            let taken = if kept {
                "the owner holds the queue"
            } else {
                holders.isEmpty ? "no place is free yet" : "taken by " + holders.joined(separator: ", ")
            }
            if isInsideAPlace, let reason = circleAlone(taken) { return .refused(reason) }
            waits("waiting for a place: \(taken)")
            return nil
        }

        func hear(_ payload: [String: JSONValue]) -> Obtained? {
            guard case let .string(outcome)? = payload["outcome"] else { return nil }
            switch outcome {
            case "queued":
                guard held == nil else { return nil }
                if since == nil { since = asked }
                if checking == nil { checkAt = loadRunNow() + settings.checkEvery }
                waits(LoadRunClient.waitingLine(payload, namingAhead: true))
            case "granted":
                guard held == nil, confirming == nil, case let .string(token)? = payload["token"],
                      let number = LoadRunClient.integer(payload["place"]), number > 0
                else { return nil }
                if since == nil { since = asked }
                let (taken, result) = lock(number, token: token)
                if let result { return result }
                guard let taken else {
                    _ = line?.send("load_place_missed", ["token": .string(token)])
                    return nil
                }
                held = taken
                (checking, checkAt) = (nil, nil)
                guard let id = line?.send("load_place_locked", ["token": .string(token)]) else { return .held(taken) }
                confirming = (id, loadRunNow() + settings.answerPatience)
            case "nested":
                return .nested
            case "refused":
                let reason: String = if case let .string(words)? = payload["reason"] { words } else { "no place" }
                held?.lock.finish()
                return .refused(reason)
            case "stop":
                heardStop(.event(type: LoadPlaceWire.type, payload: payload))
                held?.lock.finish()
                return .quit(LoadRunClient.stoppedCode)
            default:
                break
            }
            return nil
        }

        while true {
            if let at = askAt, loadRunNow() >= at {
                askAt = nil
                if let reason = connect() {
                    trouble(reason)
                } else if let id = line?.send(QueuePlaceWire.take, request(inside: claimed)) {
                    asking = (id, loadRunNow() + settings.answerPatience)
                } else {
                    trouble("it closed the connection")
                }
            }
            if let at = aloneAt, asking == nil, loadRunNow() >= at {
                if let result = tryAlone() { return result }
                aloneAt = loadRunNow() + settings.tryEvery
            }
            if let at = checkAt, loadRunNow() >= at {
                checkAt = nil
                if let id = line?.askWhetherItAnswers() {
                    checking = (id, loadRunNow() + settings.answerPatience)
                } else {
                    trouble("it closed the connection")
                }
            }

            let deadline = [
                asking?.by, confirming?.by, checking?.by, askAt, checkAt, noteAt, asking == nil ? aloneAt : nil,
            ].compactMap { $0 }.min()
            for case let .signal(signal) in events.wait(deadline.map { $0 - loadRunNow() }) {
                held?.lock.finish()
                return .quit(128 + signal)
            }

            if let current = line {
                for message in current.drain() {
                    switch message {
                    case let .answer(id, payload, error) where id == asking?.id:
                        asking = nil
                        if let error {
                            deaf = Self.isOlder(error.code)
                            trouble(deaf ? "it is older than the queues" : error.code)
                        } else {
                            // The helper is in charge again.
                            (aloneAt, saidAlone) = (nil, false)
                            if let result = hear(payload ?? [:]) { return result }
                        }
                    case let .answer(id, payload, _) where id == confirming?.id:
                        confirming = nil
                        guard let taken = held else { break }
                        if payload?["counted"] == .bool(true) { return .held(taken) }
                        // Not a grant the desk knows: asked for afresh.
                        taken.lock.finish()
                        held = nil
                        trouble("it did not count the place")
                    case let .answer(id, _, _) where id == checking?.id:
                        checking = nil
                        checkAt = loadRunNow() + settings.checkEvery
                    case let .event(type, payload) where type == LoadPlaceWire.type:
                        if let result = hear(payload) { return result }
                    default:
                        break
                    }
                    if line == nil { break }
                }
                if line === current, current.closed {
                    // The place's lock is held all the same, and the next
                    // helper is told of it.
                    if let held { return .held(held) }
                    trouble("it closed the connection")
                }
            }

            let now = loadRunNow()
            if [asking?.by, confirming?.by, checking?.by].contains(where: { $0.map { now >= $0 } ?? false }) {
                if let held {
                    hangUp()
                    return .held(held)
                }
                trouble("no answer in \(Int(settings.answerPatience)) s")
            }
            if let at = noteAt, now >= at {
                note("still waiting for a place, \(Int((now - waitingSince) / 60)) min")
                noteAt = now + settings.noteEvery
            }
        }
    }

    // MARK: - Parts

    private struct Refusal: Error {
        let reason: String
        /// The owner is to be asked, of a project the helper may not know.
        var isUnallowed = false
    }

    /// Asks the helper for a place it will not give: so it hears that this
    /// project's queue waits for the owner. No answer changes the refusal.
    private func tellUnallowed() {
        guard connect() == nil, let id = line?.send(QueuePlaceWire.take, request()) else { return }
        let by = loadRunNow() + settings.answerPatience
        while loadRunNow() < by, let current = line, !current.closed {
            for case .signal in events.wait(by - loadRunNow()) { return }
            for case let .answer(answered, _, _) in current.drain() where answered == id { return }
        }
    }

    /// What this command writes in its place's file of what it waits for.
    private var noted: QueuePlaceRecord.Landing? {
        switch landing {
        case let .onward(into): .onward(LandingBranch.folder(LandingBranch.queue(into)))
        case .last: .last
        case nil: waits == LoadRunOptions.Waits.none ? .last : nil
        }
    }

    /// Why this command, inside a place already, may not wait here with no
    /// helper to tell a wait from a circle; nil when it may.
    ///
    /// The files tell it: the holder waits for nothing more, or lands its
    /// branch onward, and so on to one that ends or back to a place around this
    /// command. Of a holder whose file says neither, and of a run around, only
    /// the helper knows what they wait for.
    private func circleAlone(_ taken: String) -> String? {
        let unknown = "inside another place already, \(taken), and no helper to tell a wait from a circle"
        guard !isInsideARun else { return unknown }
        let mine: Set<String>
        let circle: String
        switch landing {
        case let .last(branch)?:
            let own = QueueInside.queue(project: project, name: LandingBranch.queue(branch))
            guard around.places.allSatisfy({ $0.queue == queue || $0.queue == own }) else { return unknown }
            mine = [LandingBranch.folder(LandingBranch.queue(branch))]
            circle = "which waits for \(branch), and this landing holds it"
        case nil:
            guard let held = around.folders(in: project) else { return unknown }
            mine = held.subtracting([LandingBranch.folder(name)])
            circle = "which waits for a place this command is inside"
        case .onward?: return unknown
        }
        func look() -> String? {
            var seen: Set<String> = []
            var at = LandingBranch.folder(name)
            while seen.insert(at).inserted {
                let files = QueuePlaceFiles(project: project, folder: at, root: settings.placesRoot)
                guard files.probe([1]).free.isEmpty else { return nil }
                switch files.record(1)?.landing {
                case .last?: return nil
                case let .onward(next)?:
                    if mine.contains(next) {
                        return "it would wait for ever: \(name) is \(taken), \(circle)"
                    }
                    at = next
                case nil: return unknown
                }
            }
            return nil
        }
        // A place just passed on has the words of its last holder for a moment.
        guard look() != nil else { return nil }
        usleep(100_000)
        return look()
    }

    static func unallowed(_ what: String, _ project: String) -> String {
        "\(what) of \(project) waits for the owner's permission: \(SaqlumeFolder.name)/\(QueueFile.name) is not what "
            + "they allowed. They are asked in the Queues tab of saqlume's window"
    }

    /// The queue as the project says and the owner allowed now.
    private func described() -> Result<QueueDescription, Refusal> {
        switch settings.store.settled({ $0.read(project: project, name: name) }) {
        case let .queue(found): return .success(found)
        case .unallowed:
            return .failure(Refusal(reason: LandingBranch.branch(of: name) == nil
                ? QueueRunClient.unallowed("the description of queue \(name)", project)
                : LandingRun.unallowed(project), isUnallowed: true))
        case .unreadable:
            return .failure(Refusal(reason: "the queue \(name) of \(project) cannot be read"))
        case .none where LandingBranch.branch(of: name) != nil:
            return .failure(Refusal(reason: LandingRun.notAllowed(project)))
        case .none:
            let names = settings.store.queues(of: project).map(\.name)
            return .failure(Refusal(reason: names.isEmpty
                ? "\(project) has no queues; one is made with set_queue, on the owner's word"
                : "\(project) has no queue \(name); its queues: \(names.joined(separator: ", "))"))
        }
    }

    /// Whether the owner holds the queue: with no helper to say so, its own
    /// note of it does.
    private var isKept: Bool { LoadDesk.storedHold(in: settings.store.folder(project: project, name: name)) }

    /// Whether this process is inside the command of the place taken under
    /// `token`; nil when no place is.
    private func insideOwnPlace(_ token: String, places: Int) -> QueueAncestry.Answer? {
        // A command just started may be here before its wrapper wrote of it.
        for attempt in 0..<20 {
            guard let record = files.taken(under: token, places: places) else { return nil }
            if let command = record.command { return settings.inside(command) }
            if attempt < 19 { usleep(50_000) }
        }
        return .unknown
    }

    /// Inside a place of another queue or of the queue of runs. The token of
    /// this queue does not count: by now the process is known to stand outside
    /// that place, left behind by its command, and waits as everyone does.
    private var isInsideAPlace: Bool {
        around.places.contains { $0.queue != queue } || isInsideARun
    }

    private var isInsideARun: Bool {
        ["SAQLUME_RUN_PLACE", "CHECK_QUEUE_OUTER"].contains { !(settings.environment[$0] ?? "").isEmpty }
    }

    private var queue: String { QueueInside.queue(project: project, name: name) }

    /// Opens the line to the helper unless it is open; why not when it cannot.
    private func connect() -> String? {
        guard line == nil else { return nil }
        do {
            let opened = try settings.connect(settings.socketPath)
            events.watch(socket: opened.descriptor)
            line = opened
            return nil
        } catch LoadRunLine.Failure.noHelper {
            return "none at \(settings.socketPath)"
        } catch LoadRunLine.Failure.denied {
            deaf = true
            return LoadRunClient.sandboxReason(environment: settings.environment, socketPath: settings.socketPath)
        } catch {
            return "\(error)"
        }
    }

    private func hangUp() {
        line?.close()
        line = nil
    }

    /// A helper from before the queues has no route for them.
    private static func isOlder(_ code: String) -> Bool {
        code == "unknown_request" || code == "incompatible_protocol"
    }

    private func sandboxed(_ reason: String) -> String {
        let closed = [EPERM, EACCES, EROFS].contains { reason.hasSuffix(String(cString: strerror($0))) }
        guard closed else { return reason }
        return "\(reason); a sandbox has to let the command write to \(settings.placesRoot)"
    }

    private func heardStop(_ message: LoadRunLine.Message) {
        guard case let .event(type, payload) = message, type == LoadPlaceWire.type,
              payload["outcome"] == .string("stop"), !stopped
        else { return }
        stopped = true
        note(LoadRunClient.stopWords(payload["by"]))
    }

    private func request(holding: Held? = nil, inside: String? = nil) -> [String: JSONValue] {
        var payload = PlaceRequestFields.common(
            label: shownLabel, command: shown ?? command, since: since, cwd: settings.cwd,
            environment: settings.environment)
        payload["project"] = .string(project)
        payload["queue"] = .string(name)
        if let holding {
            payload["holding"] = .object([
                "place": .number(Double(holding.number)), "token": .string(holding.token),
                "held_since": .string(ProtocolCodec.wireMoment(holding.since)),
            ])
        }
        if let inside { payload["inside"] = .string(inside) }
        if case let .onward(into)? = landing { payload["onward"] = .string(LandingBranch.queue(into)) }
        if waits == .owner { payload["waits_owner"] = .bool(true) }
        var within = around.places.map(\.token)
        if let run = settings.environment["SAQLUME_RUN_PLACE"], !run.isEmpty, run.count <= 128 { within.append(run) }
        if !within.isEmpty { payload["within"] = .array(within.map { .string($0) }) }
        return payload
    }

    private var shownLabel: String {
        if let label, !label.isEmpty { return label }
        return (shown ?? command).joined(separator: " ")
    }

    private var fileLabel: String {
        "\(String(shownLabel.prefix(LoadPlaceRequest.wordCharacters))) (pid \(getpid()), since \(LoadRunClient.clockTime()))"
    }

    private func note(_ text: String) { settings.say("saqlume-run: \(text)") }
}

/// The words of `take_queue_place`, whose answers and events are the desk's
/// (`LoadPlaceWire`).
enum QueuePlaceWire {
    static let take = "take_queue_place"
}

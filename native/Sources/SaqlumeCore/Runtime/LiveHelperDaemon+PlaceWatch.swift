import Foundation

/// What the watch of idle places keeps between cycles beside its book
/// (task 552).
struct PlaceWatchState: Sendable {
    /// Nil till the file is read.
    var book: PlaceWatch?
    var savedAt: Date?
    var written: [String: PlaceWatch.Saved] = [:]
    /// When the window last refused the words about a place.
    var refusedAt: [String: Date] = [:]
    /// The words the window is asked to type now, by token.
    var saying: [String: Task<Void, Never>] = [:]
}

extension LiveHelperDaemon {
    /// How long after a refusal the window is asked again, and how often a
    /// growing `excluded` alone is written.
    static let placeAskAgain: TimeInterval = 60

    /// One look at the places held in every queue (task 552): the session of
    /// one held for nothing is told so once. At work it is left a note, which
    /// its next call takes; at rest the window types the words, and a note it
    /// did not read by the end of its turn goes the same way.
    ///
    /// [wanted] is what the heavy runs asked of the processor, by token;
    /// [judged] the owner's sessions by row, [tracked] every session.
    func watchPlaces(
        on desk: LoadDesk, tracked: [String: TrackedAgentSession], judged: [String: LoadRunSession],
        wanted: [String: TimeInterval], language: AppLanguage.Resolved, at now: Date
    ) async {
        var queues: [QueueKey: LoadWatched] = [.runs: await desk.watched()]
        for (key, queue) in await loadDeskWiring.hall?.all ?? [:] { queues[key] = await queue.watched() }
        // Nothing below waits for anybody: the book is this actor's alone.
        guard let file = placeWatchFile else { return }
        var book = placeWatch.book ?? readPlaces(from: file)
        let idle = book.look(at: PlaceWatch.places(in: queues, wanted: wanted), now: now)
        let box = placeNoticeBox

        let tokens = Set(idle.map(\.token))
        for (token, note) in book.boxed where !tokens.contains(token) {
            book.set(takeBack(note, from: box) ? .none : .said, of: token)
        }
        var toSay: [(token: String, holder: String, process: ProcessIdentity?, text: String)] = []
        for place in idle {
            // A Claude Code session that a Codex one started inherits the name
            // of its thread.
            guard let row = place.session, let session = tracked[row], judged[row] != nil,
                  let addressee = LoadRunNotices.addressee(
                      of: LoadRunNaming(session: row, thread: session.vendor == .codex ? place.thread : nil),
                      sessions: judged),
                  case let .session(vendor, id) = addressee.holder
            else { continue }
            let holder = "\(vendor.rawValue) \(id)"
            var note: PlaceWatch.Boxed?
            switch book.words(of: place.token) {
            case .sending, .said: continue
            case .none: break
            case var .boxed(boxed):
                // The note went to the session's new id with the others.
                if vendor == .claude, boxed.holder != holder {
                    boxed = .init(text: boxed.text, holder: holder, process: boxed.process)
                    book.set(.boxed(boxed), of: place.token)
                }
                guard isWaiting(boxed, in: box) else {
                    book.set(.said, of: place.token)
                    continue
                }
                note = boxed
            }
            switch session.state {
            // Those the window takes for a turn that goes (`_rowResting`).
            case .working, .activeInferred, .possiblyStuck:
                guard note == nil else { continue }
                let text = PlaceNotices.text(place, at: now, in: language)
                if Self.tell(addressee.holder, text, in: box, process: addressee.process) {
                    book.set(
                        .boxed(.init(text: text, holder: holder, process: addressee.process)), of: place.token)
                }
            case .waitingPermission, .ended:
                continue
            case .waitingInput, .runningSubagents, .backgroundJob, .idleInferred:
                if let note {
                    guard takeBack(note, from: box) else {
                        book.set(.said, of: place.token)
                        continue
                    }
                    book.set(.none, of: place.token)
                }
                if let refused = placeWatch.refusedAt[place.token],
                   now.timeIntervalSince(refused) < Self.placeAskAgain { continue }
                book.set(.sending, of: place.token)
                toSay.append((
                    place.token, holder, session.ownProcess, PlaceNotices.text(place, at: now, in: language)))
            }
        }
        placeWatch.book = book
        // Before the window is asked: words that may have gone are not said
        // again by a helper that did not hear of it.
        let isKept = savePlaces(to: file, at: now, must: !toSay.isEmpty)
        for say in toSay {
            guard isKept else {
                placeSaid(say.token, .refused)
                continue
            }
            placeWatch.saying[say.token] = Task { [weak self] in
                guard let self else { return }
                let answer = await self.askWindowToTell(say.holder, process: say.process, say.text)
                await self.placeSaid(say.token, answer)
            }
        }
        placeWatch.refusedAt = placeWatch.refusedAt.filter { tokens.contains($0.key) }
    }

    enum PlaceSaying: Equatable, Sendable {
        case went
        case refused
        /// No answer: the words may have gone.
        case unknown
    }

    private func placeSaid(_ token: String, _ answer: PlaceSaying) {
        placeWatch.saying[token] = nil
        if answer == .refused {
            placeWatch.refusedAt[token] = dependencies.clock()
            placeWatch.book?.set(.none, of: token)
        } else {
            placeWatch.book?.set(.said, of: token)
        }
        if let file = placeWatchFile { savePlaces(to: file, at: dependencies.clock(), must: true) }
    }

    /// `app_call session_say`: the window types [text] into the console of
    /// [holder]'s session, its turn over; a job under it does not stand in the
    /// way, as it does for `routine_say`.
    private func askWindowToTell(_ holder: String, process: ProcessIdentity?, _ text: String) async -> PlaceSaying {
        guard let appCalls = socket?.appCalls else { return .refused }
        var arguments: [String: JSONValue] = ["holder": .string(holder), "text": .string(text)]
        if let process { arguments["process"] = Self.processObject(process) }
        do {
            _ = try await appCalls.call("session_say", arguments: arguments, timeout: Self.routineCallTimeout)
            return .went
        } catch let failure as AppCallFailure {
            return failure == .timedOut ? .unknown : .refused
        } catch {
            return .unknown
        }
    }

    // MARK: - The box

    /// The box of the notes about places held for nothing, taken by the
    /// session's own calls only; nil before the helper has its folders.
    var placeNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.placeFolder) }
    }

    /// Whether the note was still there to take out: the session read it
    /// otherwise.
    private func takeBack(_ note: PlaceWatch.Boxed, from box: LeaseNoticeBox?) -> Bool {
        guard let box, case let .session(vendor, id)? = Self.trackerHolder(note.holder) else { return false }
        return box.withdraw(note.text, vendor: vendor, sessionID: id, process: note.process)
    }

    private func isWaiting(_ note: PlaceWatch.Boxed, in box: LeaseNoticeBox?) -> Bool {
        guard let box, case let .session(vendor, id)? = Self.trackerHolder(note.holder) else { return false }
        return box.read(vendor: vendor, sessionID: id)?.contains(note.text) == true
    }

    // MARK: - The file

    /// The book is read from its file again, as by a new helper.
    func forgetPlaces() { placeWatch = PlaceWatchState() }

    private var placeWatchFile: PlaceWatchFile? {
        foundation.map { PlaceWatchFile(folder: $0.paths.baseDirectory) }
    }

    private func readPlaces(from file: PlaceWatchFile) -> PlaceWatch {
        do {
            let saved = try file.read()
            placeWatch.written = saved
            return PlaceWatch(saved)
        } catch {
            logFailure(component: "place_watch", operation: "read", error: error)
            return PlaceWatch()
        }
    }

    /// Writes what changed: at once what was said, or when it [must]; a time
    /// that only grew, once a minute. False when it could not.
    @discardableResult
    private func savePlaces(to file: PlaceWatchFile, at now: Date, must: Bool) -> Bool {
        guard let saved = placeWatch.book?.saved else { return false }
        func said(_ saved: [String: PlaceWatch.Saved]) -> [String: PlaceWatch.Saved] {
            saved.mapValues { .init(heldSince: $0.heldSince, excluded: 0, seen: $0.heldSince, boxed: $0.boxed, told: $0.told) }
        }
        let isDue = placeWatch.savedAt.map { now.timeIntervalSince($0) >= Self.placeAskAgain } ?? true
        guard saved != placeWatch.written, must || isDue || said(saved) != said(placeWatch.written) else { return true }
        do {
            try file.write(saved)
            placeWatch.written = saved
            placeWatch.savedAt = now
            return true
        } catch {
            logFailure(component: "place_watch", operation: "write", error: error)
            return false
        }
    }
}

import Foundation

// The settings as the owner's sessions find and change them (task 558):
// `describe_settings` and `set_setting`. What is in force is the desk's
// (`SettingsDesk`).

/// What `describe_settings` asks: every setting, some of them with their last
/// changes, or the last changes of them all.
struct SettingsQuestion: Equatable, Sendable {
    var keys: [String]?
    var changes = false
}

/// What `set_setting` asks.
struct SettingChangeRequest: Equatable, Sendable {
    let key: String
    var value: JSONValue?
    /// What a session made the new value from (task 561).
    var from: JSONValue?
    /// Back to the default.
    var reset = false
    /// Say what it would do and change nothing.
    var preview = false
    /// The owner knows what the change deletes for good and wants it.
    var lossTold = false
    /// A grade of a rule leaves the numbers the owner named over it (task 563).
    var keepNumbers = false
    /// The setting a shortcut is traded with (task 564).
    var swap: String?
    /// The owner's words that ask for it, as the session quotes them.
    var quote: String?
    /// Why, for the owner who answers it (task 560).
    var why: String?
}

extension LiveHelperDaemon {
    /// Takes an edit of the settings file by hand, once a cycle, watched or
    /// not, and shows what is wrong in it.
    func noticeSettings() async {
        guard let desk = foundation?.settings else { return }
        await moveSettings()
        await moveSectionColours()
        await desk.look()
        await nameSectionColours(desk: desk)
        if let foundation {
            await settleLocks(desk: desk, files: HelperStateFile(data: foundation.paths.baseDirectory))
            if await refreshSettingAsks(of: desk) { await publishIncidentSnapshot() }
        }
        await showSettingsProblems(of: desk)
    }

    private func showSettingsProblems(of desk: SettingsDesk) async {
        let problems = await desk.problems
        guard problems != settingsProblemsShown else { return }
        settingsProblemsShown = problems
        await publishIncidentSnapshot()
    }

    /// The window showed the banner of the mistakes `id`.
    func settingsProblemsAnnounced(_ id: String, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        let desk = try requireFoundation().settings
        await desk.announce(id)
        await showSettingsProblems(of: desk)
        return HelperRouteResponse(type: "settings_problems_announced", payload: [:])
    }

    static let settingProblemsShown = 20
    static let settingChangesShown = 20
    static let changesOfOneShown = 10

    func describeSettings(_ asked: SettingsQuestion, context: RequestContext) async throws -> HelperRouteResponse {
        let caller = try await callerSession(context)
        let desk = try requireFoundation().settings
        // One with no name of its own yet has asked for nothing.
        let agent = try? await trackerAgent(context)
        let waiting: SettingAsk? = if case let .object(session) = caller, case let .string(row)? = session["id"] {
            settingAsks.waiting(of: SettingAsk.Session.seat(row: row, holder: agent?.holder))
        } else { nil }
        await desk.look(now: true)
        let journal = await desk.journal
        if asked.changes {
            return HelperRouteResponse(type: "settings", payload: [
                "changes": .array(journal.changes.suffix(Self.settingChangesShown).reversed().map(Self.wire)),
            ])
        }

        let settled = await desk.settled
        let values = try await settingValues()
        var payload = Self.trouble(settled, file: desk.store.url)
        guard asked.keys != nil else {
            payload["groups"] = Self.briefly(values)
            payload["note"] = .string(
                "This is the short list; name keys for what each does and allows, and its changes. A line "
                    + "\"window.*\" stands for several more: name it so to have them listed.")
            return HelperRouteResponse(type: "settings", payload: payload)
        }
        let groups = (asked.keys ?? []).filter { $0.hasSuffix(".*") }.map { String($0.dropLast(2)) }
        if !groups.isEmpty {
            payload["groups"] = try Self.briefly(values, whole: groups)
            guard groups.count < (asked.keys ?? []).count else {
                return HelperRouteResponse(type: "settings", payload: payload)
            }
        }
        let around = settingSurroundings()
        let catalog = values.catalog
        // Asked of the window, so only for one who asks about these.
        let named = (asked.keys ?? []).filter { !$0.hasSuffix(".*") }
        let installed = await installed(for: named)
        // A rule answers with its numbers.
        var keys: [String] = []
        for key in named.flatMap({ [$0] + catalog.numbers(of: $0) }) where !keys.contains(key) {
            keys.append(key)
        }
        let specs = try keys.map { key in
            guard let spec = catalog[key] else { throw SettingRefusal.unknown(key) }
            return spec
        }
        var grades: [String: SettingValue] = [:]
        for key in keys where !values.ownNumbers(of: key).isEmpty {
            grades[key] = await desk.gradeUnderNumbers(of: key)
        }
        let rows = specs.map { [grades] spec -> JSONValue in
            let byDefault = values.standing(spec.key) ?? spec.byDefault(catalog.host)
            let value = values.value(of: spec.key) ?? byDefault
            var fields: [String: JSONValue] = [
                "key": .string(spec.key), "what": .string(spec.what), "value": saidByName(value, of: spec).json,
                "default": byDefault.json, "allowed": .string(spec.kind(catalog.host).allowed),
            ]
            fields["changed"] = .bool(values.changed[spec.key] != nil)
            fields["goes_by"] = (values.leader(of: spec.key) ?? (values.changed[spec.key] == nil ? spec.rule : nil))
                .map(JSONValue.string)
            fields["own_grade"] = grades[spec.key]?.json
            fields["applies"] = .string(spec.applies.words)
            fields["no_effect"] = spec.idle?(values, around).map(JSONValue.string)
            fields["unit"] = spec.unit.map(JSONValue.string)
            fields["known"] = knownNames(for: spec.key).map { .array($0.map(JSONValue.string)) }
            fields["effect"] = spec.effect.map { .string($0(value, values)) }
            if case let .owner(place, _) = spec.lock {
                fields["owner_confirms"] = .bool(true)
                fields["where"] = place.map { .string("Saqlume's Settings, \($0)") }
                if let waiting, waiting.key == spec.key {
                    fields["asked"] = Self.wire(waiting.value.json, at: waiting.at)
                }
                if let refused = agent.flatMap({ refusal(of: spec.key, to: $0.holder, process: $0.process) }) {
                    fields["refused"] = Self.wire(refused.value, at: refused.at)
                }
            }
            let changes = journal.changes.filter { $0.moves(spec.key) }.suffix(Self.changesOfOneShown)
            fields["changes"] = .array(changes.reversed().map(Self.wire))
            return .object(fields)
        }
        payload["settings"] = .array(rows)
        payload["installed"] = installed.map(JSONValue.object)
        return HelperRouteResponse(type: "settings", payload: payload)
    }

    /// The file and what is wrong in it.
    private static func trouble(_ settled: SettingsReading.Settled, file: URL) -> [String: JSONValue] {
        let problems = settled.reading.problems
        var payload: [String: JSONValue] = [
            "file": .string(homeRelative(file.path, home: FileManager.default.homeDirectoryForCurrentUser.path)),
            "problems": .array(problems.prefix(settingProblemsShown).map(wire)),
            "problems_count": .number(Double(problems.count)),
            "other": .array(problems.filter { $0.kind == .unknown }.prefix(settingProblemsShown)
                .compactMap { $0.key.map(JSONValue.string) }),
        ]
        payload["file_trouble"] = settled.trouble.map { .string($0.words) }
        return payload
    }

    /// Every setting in a line, by the first word of its key: a session finds
    /// the one the owner means by what it does, and asks about it alone.
    /// The seldom asked for of a group are one line together. Only the groups
    /// `whole` with a line for each, where those are named.
    private static func briefly(_ values: SettingValues, whole: [String]) throws(SettingRefusal) -> JSONValue {
        let groups = briefly(values, folding: false)
        for group in whole where groups[group] == nil { throw .unknown(group + ".*") }
        return .object(groups.filter { whole.contains($0.key) }.mapValues { .array($0.map(JSONValue.string)) })
    }

    private static func briefly(_ values: SettingValues) -> JSONValue {
        .object(briefly(values, folding: true).mapValues { .array($0.map(JSONValue.string)) })
    }

    private static func briefly(_ values: SettingValues, folding: Bool) -> [String: [String]] {
        let catalog = values.catalog
        var groups: [String: [String]] = [:]
        var folded: [String: (count: Int, changed: [String])] = [:]
        for spec in catalog.specs where spec.rule == nil {
            let group = String(spec.key.prefix { $0 != "." })
            let byDefault = spec.byDefault(catalog.host)
            let value = values.value(of: spec.key) ?? byDefault
            // A list is long, and is changed by its details alone.
            var line = spec.kind(catalog.host).isList ? spec.key : "\(spec.key) = \(value.literal)"
            if value != byDefault {
                line += values.leader(of: spec.key).map { " (goes by \($0))" }
                    ?? (spec.kind(catalog.host).isList ? " (changed)" : " (default \(byDefault.literal))")
            }
            if folding, spec.folded {
                folded[group, default: (0, [])].count += 1
                if value != byDefault { folded[group, default: (0, [])].changed.append(line) }
                continue
            }
            line += ": \(spec.brief)"
            if case .owner = spec.lock { line += "; owner confirms" }
            let own = values.ownNumbers(of: spec.key).map { key in
                "\(key.dropFirst(spec.key.count + 1)) \(values.changed[key]?.literal ?? "")"
            }
            if !own.isEmpty {
                line += "; own numbers: " + own.joined(separator: ", ")
            } else if !catalog.numbers(of: spec.key).isEmpty {
                line += "; has numbers"
            }
            groups[group, default: []].append(line)
        }
        for (group, more) in folded {
            var line = "\(group).*: \(SettingCatalog.foldedGroups[group] ?? "more of these") (\(more.count))"
            if !more.changed.isEmpty { line += "; changed: " + more.changed.joined(separator: ", ") }
            groups[group, default: []].append(line)
        }
        return groups
    }

    /// Changes one setting on the owner's words, said to this session or in
    /// the feed of what it holds.
    func setSetting(_ asked: SettingChangeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        // Watching nothing, it knows no session, and this one would hear that
        // it is none.
        guard shared.settings().monitoringEnabled else { throw SettingRefusal.monitoringOff }
        let caller = try await callerSession(context)
        let desk = try requireFoundation().settings
        let catalog = await desk.values.catalog
        guard let spec = catalog[asked.key] else { throw SettingRefusal.unknown(asked.key) }
        if asked.swap != nil, !catalog.isShortcut(asked.key) { throw SettingRefusal.nothingToSwap(asked.key) }
        if spec.lock != .none { return try await askForSetting(asked, spec, by: caller, context: context) }
        let from = try wholeList(asked, spec, host: catalog.host)
        // Before it is told whether it may be: a name may come short.
        let named = try knownNames(
            in: asked.value.flatMap(SettingValue.init), of: spec, standing: await desk.values.value(of: spec.key))
        let asked = {
            var known = asked
            if asked.value != nil, let named { known.value = named.json }
            return known
        }()
        var (value, unchecked) = try await installedValue(
            try await askedValue(asked), of: spec, in: await desk.values)
        // Of colours, those named alone, with the word that takes one off.
        let colours = spec.kind(catalog.host).colours
        if colours != nil { value = named }
        let painted: [String]? = if let colours, case let .list(words)? = value {
            colours.words(words)?.map(\.name)
        } else { nil }
        func told(_ value: SettingValue) -> SettingValue {
            guard let colours, let painted, case let .list(words) = value else { return value }
            return saidByName(.list(colours.only(painted, of: words)), of: spec)
        }

        let outcome: SettingsDesk.Outcome
        let lost: String?
        do {
            let seen = try await desk.preview(
                asked.key, to: value, from: from, keepNumbers: asked.keepNumbers, swap: asked.swap,
                merging: painted != nil)
            // The other half of a pair may delete what this one does not: the
            // charts back to an hour leave a day of the week kept for them.
            let losing = [SettingMove(asked.key, was: seen.was, now: seen.now), seen.also].compactMap { $0 }
                .compactMap { move in
                    catalog[move.key]?.lost(from: move.was, to: move.now).map { what in
                        (key: move.key, what: move.key == asked.key ? what : "\(what). \(move.key) would go with "
                            + "\(asked.key), from \(move.was.literal) to \(move.now.literal); set it to "
                            + "\(move.was.literal) first if the owner wants them kept")
                    }
                }
            lost = losing.isEmpty ? nil : losing.map(\.what).joined(separator: "; ")
            if asked.preview {
                outcome = seen
            } else {
                if let lost, let first = losing.first, !asked.lossTold { throw SettingRefusal.loses(first.key, lost) }
                let agent = try await trackerAgent(context)
                var heard = heardPrompts(heardBy: agent.holder, process: agent.process)
                // A project may have no tracker.
                if let place = try? await agentTrackerDesk(context) {
                    heard += await place.desk.heardWords(
                        heardBy: agent.holder, process: agent.process, sinceTaken: true)
                }
                outcome = try await changeSetting(
                    asked.key, to: value, from: from, keepNumbers: asked.keepNumbers, swap: asked.swap,
                    merging: painted != nil
                ) { [heard] last in
                    SettingPermission.words(asked.quote, since: last, among: heard).map {
                        .session(
                            id: agent.holder, name: agent.title,
                            words: SettingPermission.kept($0.words, quoted: asked.quote), wordsAt: $0.at)
                    }
                }
            }
        } catch let refusal as SettingsDesk.Refusal {
            if case .needs(_, .telegramToken) = refusal { throw LiveHelperDaemonError.telegramTokenMissing }
            throw SettingRefusal(refusal)
        }
        await showSettingsProblems(of: desk)
        var values = try await settingValues()
        values.changed[asked.key] = outcome.now
        if let also = outcome.also { values.changed[also.key] = also.now }
        if asked.preview { for gone in outcome.gone { values.changed[gone.key] = nil } }
        var idle = spec.idle?(values, settingSurroundings())
        if outcome.was != outcome.now, spec.alike.contains(outcome.was), spec.alike.contains(outcome.now) {
            idle = idle ?? "it acts the same at both"
        }

        var payload: [String: JSONValue] = [
            "key": .string(asked.key), "was": told(outcome.was).json, "now": told(outcome.now).json,
            "default": (values.standing(asked.key) ?? spec.byDefault(catalog.host)).json,
            "changed": .bool(outcome.changed),
            "applies": .string(spec.applies.words),
            "in_effect": .bool(!asked.preview && !spec.applies.needsRestart && idle == nil),
        ]
        payload["no_effect"] = idle.map(JSONValue.string)
        payload["also"] = outcome.also?.json
        if !outcome.gone.isEmpty { payload["numbers_gone"] = .array(outcome.gone.map(\.json)) }
        if asked.preview {
            payload["preview"] = .bool(true)
            payload["loses"] = lost.map(JSONValue.string)
        }
        if let effect = spec.effect {
            var before = values
            before.changed[asked.key] = outcome.was
            if let also = outcome.also { before.changed[also.key] = also.was }
            payload["effect_was"] = .string(effect(outcome.was, before))
            payload["effect_now"] = .string(effect(outcome.now, values))
        }
        var note = asked.preview
            ? "Nothing changed: this is what it would do."
            : "Tell the owner what it was, what it is now and what that does."
        if let also = outcome.also, asked.swap != nil {
            note += " \(also.key) \(asked.preview ? "would have" : "has") \(also.now.literal) instead of "
                + "\(also.was.literal): tell the owner that too."
        } else if let also = outcome.also {
            note += " \(also.key) \(asked.preview ? "would go" : "went") with it, from \(also.was.literal) to "
                + "\(also.now.literal): tell the owner that too. If they named another value for it, set that next."
        }
        if !outcome.gone.isEmpty {
            note += " The grade \(asked.preview ? "would take" : "took") back the numbers the owner had named "
                + "(numbers_gone): tell them which, and what each is now. If they wanted those kept, send the grade with "
                + "keep_numbers: true instead\(asked.preview ? "." : ", and set the numbers again.")"
        }
        if asked.key == Setting.runsAtOnce.key, let runs = await loadDeskWiring.desk?.state().holders.count, runs > 0 {
            note += " \(runs) \(runs == 1 ? "run" : "runs") under way go on to the end with the share they began with."
        }
        if asked.key == Setting.lidReleaseCharge.key, case let .integer(percent) = outcome.now,
           asked.preview ? lidWouldGo(at: percent) : lidReleaseGrace != nil {
            note += " The lid is shut and the charge is under it: the lid is let go in two minutes."
        }
        if let more = unchecked { note += " \(more)" }
        payload["note"] = .string(note)
        return HelperRouteResponse(type: "setting_set", payload: payload)
    }

    /// What a new list was made from. A session names all of a list and says
    /// that, or two of them would each undo what the other was asked for.
    private func wholeList(
        _ asked: SettingChangeRequest, _ spec: SettingSpec, host: SettingHost
    ) throws(SettingRefusal) -> SettingValue? {
        let kind = spec.kind(host)
        // Colours are laid over those that stand.
        guard kind.colours == nil else { return nil }
        if kind.isList, let json = asked.value {
            guard let read = kind.read(json) else { throw .notAllowed(spec.key, kind.allowed) }
            let missing = kind.missing(in: read.given)
            guard missing.isEmpty else { throw .incomplete(spec.key, missing) }
            guard asked.from != nil else { throw .noFrom(spec.key) }
        }
        guard let json = asked.from else { return nil }
        guard let from = kind.reading(json) else { throw .notAllowed("from of \(spec.key)", kind.allowed) }
        return from
    }

    private static func wire(_ value: JSONValue, at moment: Date) -> JSONValue {
        .object(["value": value, "at": .string(ISO8601DateFormatter().string(from: moment))])
    }

    private static func wire(_ change: SettingChange) -> JSONValue {
        var fields: [String: JSONValue] = [
            "at": .string(ISO8601DateFormatter().string(from: change.at)), "key": .string(change.key),
            "was": change.was?.json ?? .null, "now": change.now?.json ?? .null, "by": .string(change.by.name),
        ]
        switch change.by {
        case .file, .window, .helper, .moved: break
        case let .session(_, name, words, _):
            fields["session_name"] = name.map(JSONValue.string)
            fields["words"] = .string(words)
        }
        switch change.askedBy {
        case nil: break
        case .file: fields["asked_by"] = .string("file")
        case let .session(_, name):
            fields["asked_by"] = .string("session")
            fields["session_name"] = name.map(JSONValue.string)
        }
        fields["refused"] = change.refused?.json
        fields["also"] = change.also?.json
        return .object(fields)
    }

    private static func wire(_ problem: SettingsFile.Problem) -> JSONValue {
        var fields: [String: JSONValue] = ["line": .number(Double(problem.line)), "kind": .string(problem.kind.name)]
        fields["key"] = problem.key.map(JSONValue.string)
        fields["found"] = problem.found.map { .string(String($0.prefix(200))) }
        if case let .notAllowed(allowed) = problem.kind { fields["allowed"] = .string(allowed) }
        return .object(fields)
    }
}

/// Whether the owner's words allow a change of a setting. Nothing in them has
/// to name it: what they ask for is the session's to understand.
enum SettingPermission {
    /// The owner's latest message that `quote` stands in, unless `last`, the
    /// setting's last change, was made since: on a later message, or by the
    /// owner's own hand, in the window or in the file. The message of the last change serves again, so a session
    /// that took it wrong puts it right.
    static func words(
        _ quote: String?, since last: SettingChange?, among heard: [TrackerHeardWords]
    ) -> TrackerHeardWords? {
        heard
            .filter { said in
                switch last?.by {
                case nil: return true
                case .file, .window, .moved: return last.map { said.at > $0.at } ?? true
                // Never the last chosen (`SettingsJournal.lastChosen`).
                case .helper: return true
                // Kept to the second.
                case let .session(_, _, _, wordsAt): return said.at >= wordsAt
                }
            }
            .sorted { $0.at < $1.at }
            .last { TrackerDesk.quoted(quote, in: [$0.words]) != nil }
    }

    /// The message `said` as the journal keeps it: whole, or the part of a long
    /// one that `quote` stands in, which may be the last of many requests.
    static func kept(_ said: String, quoted quote: String?) -> String {
        guard said.count > SettingChange.longestWords else { return said }
        return TrackerDesk.quoted(quote, in: [said], longest: SettingChange.longestWords) ?? said
    }
}

enum SettingRefusal: Error, Equatable, Sendable {
    case unknown(String)
    case noValue
    case notAllowed(String, String)
    case ownerWord(String)
    case ownerOnly(String)
    /// A list that leaves these out.
    case incomplete(String, [String])
    /// A list, and no word of what it was made from.
    case noFrom(String)
    /// It is this now, and not what the new value was made from.
    case movedOn(String, SettingValue)
    /// It does not go with the value of another one: that, its value, and the
    /// side of it this one has to be on.
    case against(String, String, SettingValue, SettingPair.Side)
    /// The shortcut is another setting's.
    case taken(String, SettingValue, String)
    /// The shortcut is not the named setting's to trade: whose it is.
    case elsewhere(String, SettingValue, String)
    case nothingToSwap(String)
    /// It would delete this for good.
    case loses(String, String)
    /// This computer has none such; what it has.
    case notInstalled(String, String)
    /// Names of nothing Saqlume knows; those it does.
    case noSuch(String, [String], known: [String])
    /// Of a setting under the owner's lock (task 560).
    case noReason(String)
    case refused(String, Date)
    case askGone
    case monitoringOff
    case busy
    case file(String)

    init(_ refusal: SettingsDesk.Refusal) {
        switch refusal {
        case let .unknown(key): self = .unknown(key)
        case let .notAllowed(key, allowed): self = .notAllowed(key, allowed)
        case let .ownerWord(key): self = .ownerWord(key)
        case let .ownerOnly(key): self = .ownerOnly(key)
        case let .movedOn(key, value): self = .movedOn(key, value)
        case let .against(key, other, value, side): self = .against(key, other, value, side)
        case let .taken(key, value, other): self = .taken(key, value, other)
        case let .elsewhere(key, value, other): self = .elsewhere(key, value, other)
        case let .nothingToSwap(key): self = .nothingToSwap(key)
        case let .needs(key, _): self = .notAllowed(key, "off until what it needs is there")
        case .file(.busy): self = .busy
        case let .file(failure): self = .file(failure.words)
        }
    }
}

extension SettingRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .unknown: "setting_unknown"
        case .noValue: "setting_no_value"
        case .notAllowed: "setting_not_allowed"
        case .ownerWord: "setting_owner_word"
        case .ownerOnly: "setting_owner_only"
        case .incomplete: "setting_not_allowed"
        case .noFrom: "setting_no_from"
        case .movedOn: "setting_moved_on"
        case .against: "setting_against_another"
        case .taken: "setting_taken"
        case .elsewhere: "setting_moved_on"
        case .nothingToSwap: "setting_nothing_to_swap"
        case .loses: "setting_loses"
        case .notInstalled: "setting_not_installed"
        case .noSuch: "setting_no_such_name"
        case .noReason: "setting_no_reason"
        case .refused: "setting_refused"
        case .askGone: "setting_ask_gone"
        case .monitoringOff: "monitoring_off"
        case .busy: "setting_file_busy"
        case .file: "setting_not_written"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case let .unknown(key):
            "Saqlume has no setting \(key.prefix(100)). describe_settings lists them all with what each does."
        case .noValue:
            "Give either value or reset: true."
        case let .notAllowed(key, allowed):
            "Nothing changed: \(key) is \(allowed)."
        case let .ownerWord(key):
            "Nothing changed: a setting is changed on the owner's words alone, and quote is in none they said to "
                + "this session, or in the feed of what it holds, since \(key) was last changed."
        case let .ownerOnly(key):
            "Nothing changed: \(key) limits the agents themselves, and only the owner's press changes it."
        case let .incomplete(key, missing):
            "Nothing changed: \(key) is a whole list, and these are not in it: \(missing.joined(separator: ", ")). "
                + "Take the value describe_settings gives, change in it what the owner asked for and send all of it."
        case let .noFrom(key):
            "Nothing changed: \(key) is a list, and another session may change it too. Give in from the value "
                + "describe_settings gave you, the one you made the new list from. If set_setting has no from here, "
                + "this session began before Saqlume was updated, and can change lists once it is restarted."
        case let .movedOn(key, value):
            "Nothing changed: \(key) is no longer what you made the new value from. It is \(value.literal) now: "
                + "make the owner's change in that and send it, with that in from."
        case let .against(key, other, value, side):
            "Nothing changed: \(key) has to be \(side.words) \(other), and that is \(value.literal), with a line in the "
                + "settings file that is wrong. If the owner's words cover it, set \(other) first and then this; else "
                + "ask them what that line should say."
        case let .taken(key, value, other):
            "Nothing changed: \(value.literal) is \(other)'s now. Tell the owner what that does, and ask whether the "
                + "two are to trade shortcuts or \(key) to get another. On their word send the same with swap: "
                + "\"\(other)\". If set_setting has no swap here, this session began before Saqlume was updated: "
                + "set \(other) to \"\" or another shortcut first."
        case let .elsewhere(key, value, other):
            "Nothing changed: \(value.literal) is \(other)'s now, not that of the setting in swap. Tell the owner, and "
                + "ask whether \(key) is to trade with \(other)."
        case let .nothingToSwap(key):
            "Nothing changed: swap is for a shortcut of keys.* that another one has, and there is none to trade for "
                + "\(key). Send the same without swap."
        case let .loses(key, lost):
            "Nothing changed: a smaller \(key) deletes for good, and no greater value brings it back: \(lost). Tell "
                + "the owner that, and once they say to go on, send the same with loss_told: true and those words in "
                + "quote. If set_setting has no loss_told here, this session began before Saqlume was updated, and "
                + "can do it once it is restarted."
        case let .notInstalled(key, has):
            "Nothing changed: this computer has no such value for \(key). It has: \(has)."
        case let .noSuch(key, names, known):
            "Nothing changed: Saqlume knows none called \(names.joined(separator: ", ")) for \(key). It knows: "
                + "\(known.isEmpty ? "none yet" : known.joined(separator: ", ")). Ask the owner which they mean "
                + "unless their words say."
        case let .noReason(key):
            "Nothing changed: \(key) limits the agents themselves, and the owner is asked about it. Say in why, in "
                + "their language and in one or two sentences, what you need it for: they read it beside the buttons."
        case let .refused(key, at):
            "Nothing changed: the owner chose not to change \(key) to this at "
                + "\(ISO8601DateFormatter().string(from: at)) and has not written to this session since. Do not ask "
                + "again; if it matters, say so to them in words."
        case .askGone:
            "Nothing changed: nobody asks for this any more."
        case .monitoringOff:
            "Nothing changed: Saqlume does not watch the agents now, so it cannot tell which session asks. Only the "
                + "owner turns that on, in Saqlume's Settings, Monitoring."
        case .busy:
            "Nothing changed: somebody keeps writing the settings file."
        case let .file(reason):
            "Nothing changed: the settings file was not written: \(reason)."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

extension SettingApplies {
    var needsRestart: Bool {
        switch self {
        case .atOnce, .toNewOnes: false
        case .afterHelperRestart, .afterWindowRestart: true
        }
    }

    /// As an agent reads it.
    var words: String {
        switch self {
        case .atOnce: "at once"
        case let .toNewOnes(what): "at once, to \(what)"
        case .afterHelperRestart: "after a restart of Saqlume's helper"
        case .afterWindowRestart: "after a restart of Saqlume's window"
        }
    }
}

extension SettingKind {
    /// The value an agent gave: one that wrote a number or a flag as a string
    /// is understood, which a line of the file is not.
    func reading(_ json: JSONValue) -> SettingValue? { read(json)?.taken }

    /// The same, beside what was given: a list there is as short as it came.
    func read(_ json: JSONValue) -> (given: SettingValue, taken: SettingValue)? {
        guard let value = SettingValue(json) else { return nil }
        if let taken = taking(value) { return (value, taken) }
        guard case let .text(text) = value,
              let inner = (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))).flatMap(SettingValue.init),
              let taken = taking(inner)
        else { return nil }
        return (inner, taken)
    }
}

extension SettingsFile.Problem.Kind {
    var name: String {
        switch self {
        case .malformed: "malformed"
        case .notAllowed: "not_allowed"
        case .unknown: "unknown"
        case .repeated: "repeated"
        case .ownerOnly: "owner_only"
        case .needs: "needs"
        case .against: "against"
        case .taken: "taken"
        }
    }
}

extension SettingsStore.Failure {
    var words: String {
        switch self {
        case .busy: "somebody keeps writing it"
        case let .trouble(trouble): trouble.words
        case let .notWritten(reason): reason
        }
    }
}

extension SettingsStore.Trouble {
    var words: String {
        switch self {
        case .notAFile: "it is not a regular file"
        case .tooLarge: "it is too large"
        case let .unreadable(reason): reason
        }
    }
}

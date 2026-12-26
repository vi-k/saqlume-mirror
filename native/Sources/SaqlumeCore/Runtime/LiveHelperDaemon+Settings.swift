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
    /// Back to the default.
    var reset = false
    /// Say what it would do and change nothing.
    var preview = false
    /// The owner's words that ask for it, as the session quotes them.
    var quote: String?
}

extension LiveHelperDaemon {
    /// Takes an edit of the settings file by hand, once a cycle, watched or
    /// not, and shows what is wrong in it.
    func noticeSettings() async {
        guard let desk = foundation?.settings else { return }
        await moveSettings()
        await desk.look()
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
        _ = try await callerSession(context)
        let desk = try requireFoundation().settings
        await desk.look(now: true)
        let journal = await desk.journal
        if asked.changes {
            return HelperRouteResponse(type: "settings", payload: [
                "changes": .array(journal.changes.suffix(Self.settingChangesShown).reversed().map(Self.wire)),
            ])
        }

        let settled = await desk.settled
        let values = try await settingValues()
        let around = settingSurroundings()
        let catalog = values.catalog
        let specs = try asked.keys.map { keys in
            try keys.map { key in
                guard let spec = catalog[key] else { throw SettingRefusal.unknown(key) }
                return spec
            }
        } ?? catalog.specs
        let rows = specs.map { spec -> JSONValue in
            let byDefault = spec.byDefault(catalog.host)
            let value = values.value(of: spec.key) ?? byDefault
            var fields: [String: JSONValue] = [
                "key": .string(spec.key), "what": .string(spec.what), "value": value.json,
                "default": byDefault.json, "allowed": .string(spec.kind(catalog.host).allowed),
            ]
            // The whole list says only what is not so for nearly every one.
            let changed = values.changed[spec.key] != nil
            if changed || asked.keys != nil { fields["changed"] = .bool(changed) }
            if spec.applies != .atOnce || asked.keys != nil { fields["applies"] = .string(spec.applies.words) }
            fields["no_effect"] = spec.idle?(values, around).map(JSONValue.string)
            fields["unit"] = spec.unit.map(JSONValue.string)
            fields["effect"] = spec.effect.map { .string($0(value, catalog.host)) }
            if case let .owner(place) = spec.lock {
                fields["owner_only"] = .bool(true)
                fields["where"] = .string("Saqlume's Settings, \(place)")
            }
            if asked.keys != nil {
                let changes = journal.changes.filter { $0.key == spec.key }.suffix(Self.changesOfOneShown)
                fields["changes"] = .array(changes.reversed().map(Self.wire))
            }
            return .object(fields)
        }
        let problems = settled.reading.problems
        var payload: [String: JSONValue] = [
            "settings": .array(rows),
            "file": .string(Self.homeRelative(
                desk.store.url.path, home: FileManager.default.homeDirectoryForCurrentUser.path)),
            "problems": .array(problems.prefix(Self.settingProblemsShown).map(Self.wire)),
            "problems_count": .number(Double(problems.count)),
            "other": .array(problems.filter { $0.kind == .unknown }.prefix(Self.settingProblemsShown)
                .compactMap { $0.key.map(JSONValue.string) }),
        ]
        payload["file_trouble"] = settled.trouble.map { .string($0.words) }
        return HelperRouteResponse(type: "settings", payload: payload)
    }

    /// Changes one setting on the owner's words, said to this session or in
    /// the feed of what it holds.
    func setSetting(_ asked: SettingChangeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        _ = try await callerSession(context)
        let desk = try requireFoundation().settings
        let catalog = await desk.values.catalog
        guard let spec = catalog[asked.key] else { throw SettingRefusal.unknown(asked.key) }
        if case let .owner(place) = spec.lock { throw SettingRefusal.ownerOnly(asked.key, place: place) }
        let value = try await askedValue(asked)

        let outcome: SettingsDesk.Outcome
        do {
            if asked.preview {
                outcome = try await desk.preview(asked.key, to: value)
            } else {
                let agent = try await trackerAgent(context)
                var heard = heardPrompts(heardBy: agent.holder, process: agent.process)
                // A project may have no tracker.
                if let place = try? await agentTrackerDesk(context) {
                    heard += await place.desk.heardWords(
                        heardBy: agent.holder, process: agent.process, sinceTaken: true)
                }
                outcome = try await changeSetting(asked.key, to: value) { [heard] last in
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
        var idle = spec.idle?(values, settingSurroundings())
        if outcome.was != outcome.now, spec.alike.contains(outcome.was), spec.alike.contains(outcome.now) {
            idle = idle ?? "it acts the same at both"
        }

        var payload: [String: JSONValue] = [
            "key": .string(asked.key), "was": outcome.was.json, "now": outcome.now.json,
            "default": spec.byDefault(catalog.host).json, "changed": .bool(outcome.changed),
            "applies": .string(spec.applies.words),
            "in_effect": .bool(!asked.preview && !spec.applies.needsRestart && idle == nil),
        ]
        payload["no_effect"] = idle.map(JSONValue.string)
        if asked.preview { payload["preview"] = .bool(true) }
        if let effect = spec.effect {
            payload["effect_was"] = .string(effect(outcome.was, catalog.host))
            payload["effect_now"] = .string(effect(outcome.now, catalog.host))
        }
        var note = asked.preview
            ? "Nothing changed: this is what it would do."
            : "Tell the owner what it was, what it is now and what that does."
        if asked.key == Setting.runsAtOnce.key, let runs = await loadDeskWiring.desk?.state().holders.count, runs > 0 {
            note += " \(runs) \(runs == 1 ? "run" : "runs") under way go on to the end with the share they began with."
        }
        payload["note"] = .string(note)
        return HelperRouteResponse(type: "setting_set", payload: payload)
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
    case ownerOnly(String, place: String?)
    case busy
    case file(String)

    init(_ refusal: SettingsDesk.Refusal) {
        switch refusal {
        case let .unknown(key): self = .unknown(key)
        case let .notAllowed(key, allowed): self = .notAllowed(key, allowed)
        case let .ownerWord(key): self = .ownerWord(key)
        case let .ownerOnly(key): self = .ownerOnly(key, place: nil)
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
        case let .ownerOnly(key, place):
            "Nothing changed: \(key) limits the agents themselves, and only the owner changes it"
                + (place.map { ", in Saqlume's Settings, \($0)" } ?? "") + "."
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
    func reading(_ json: JSONValue) -> SettingValue? {
        guard let value = SettingValue(json) else { return nil }
        if let taken = taking(value) { return taken }
        guard case let .text(text) = value,
              let inner = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        else { return nil }
        return SettingValue(inner).flatMap(taking)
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

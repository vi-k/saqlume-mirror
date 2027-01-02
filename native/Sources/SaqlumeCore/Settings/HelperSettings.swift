import Foundation

/// A setting the code still reads out of `Settings`: its key, and how its
/// value stands there (task 559).
struct HelperField: Sendable {
    let key: String
    /// The name it is encoded under.
    let stored: Settings.CodingKeys
    let get: @Sendable (Settings) -> SettingValue
    let set: @Sendable (inout Settings, SettingValue) -> Void
}

/// The settings of `Settings`. The rest of its fields are the helper's state.
///
/// `Settings` is the assembled view: the state the helper keeps, and over it
/// what the settings desk has in force. A new setting has no field here; code
/// reads it by its handle (`Setting`).
enum HelperSettings {
    static let armDelay = "consent.arm_delay"
    static let deferTasks = "agents.defer_tasks"

    /// Every one of them.
    static let fields: [HelperField] = [
        choice("sleep.prevent", .sleepMode, \.sleepMode),
        flag("sleep.with_lid_closed", .lidHoldEnabled, \.lidHoldEnabled),
        minutes("sleep.lid_limit", .lidHoldTimeLimitSeconds, \.lidHoldTimeLimitSeconds, longest: 10_080),
        choice("runs.when_owner_returns", .awayReturn, \.awayReturn),
        flag("telegram.on", .telegramEnabled, \.telegramEnabled),
        minutes("telegram.repeat_every", .telegramUpdateSeconds, \.telegramUpdateSeconds, longest: 1_440),
        flag("sessions.go_on_after_errors", .goesOnAfterErrors, \.goesOnAfterErrors),
        flag("updates.check", .updateChecksEnabled, \.updateChecksEnabled),
        choice("app.language", .language, \.language),
        choice("app.theme", .theme, \.theme),
        HelperField(
            key: "processes.rows", stored: .compactProcessRows, get: { .integer($0.compactProcessRows) },
            set: { if case let .integer(rows) = $1 { $0.compactProcessRows = rows } }),
        choice(deferTasks, .deferPolicy, \.deferPolicy),
        choice("agents.run_commands", .agentRunPolicy, \.agentRunPolicy),
        choice("agents.take_pictures", .agentCapturePolicy, \.agentCapturePolicy),
        flag("agents.watch", .monitoringEnabled, \.monitoringEnabled),
        HelperField(
            key: armDelay, stored: .consentArmMilliseconds, get: { .integer($0.consentArmMilliseconds) },
            set: { if case let .integer(delay) = $1 { $0.consentArmMilliseconds = delay } }),
    ] + DefaultRules.all.filter(\.isEnabled).map(rule)

    /// Those the settings file sets. The others are under the owner's lock and
    /// stay with the state: the file shows them, and a line of it that says
    /// otherwise waits for the owner's press.
    static let ofFile: [HelperField] = {
        let locked = Set(SettingCatalog.all.filter { $0.lock != .none }.map(\.key))
        return fields.filter { !locked.contains($0.key) }
    }()

    static let ofState: [HelperField] = {
        let file = Set(ofFile.map(\.key))
        return fields.filter { !file.contains($0.key) }
    }()

    /// What `settings` say of the settings of the file, where it is not the
    /// default.
    static func changed(in settings: Settings, host: SettingHost) -> [String: SettingValue] {
        let catalog = SettingCatalog(host: host)
        return ofFile.reduce(into: [:]) { changed, field in
            let value = field.get(settings)
            if value != catalog[field.key]?.byDefault(host) { changed[field.key] = value }
        }
    }

    /// The keys whose settings differ between the two.
    static func moved(from before: Settings, to after: Settings) -> [String] {
        fields.filter { $0.get(before) != $0.get(after) }.map(\.key)
    }

    /// What `settings` say of the settings under the owner's lock, where it is
    /// not the default.
    static func locked(in settings: Settings, catalog: SettingCatalog) -> [String: SettingValue] {
        ofState.reduce(into: [:]) { changed, field in
            let value = field.get(settings)
            if value != catalog[field.key]?.byDefault(catalog.host) { changed[field.key] = value }
        }
    }

    static func field(_ key: String) -> HelperField? { byKey[key] }
    private static let byKey = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0) })

    // MARK: - How a value stands in `Settings`

    private static func flag(_ key: String, _ stored: Settings.CodingKeys, _ path: WritableKeyPath<Settings, Bool> & Sendable) -> HelperField {
        HelperField(
            key: key, stored: stored, get: { .flag($0[keyPath: path]) },
            set: { if case let .flag(on) = $1 { $0[keyPath: path] = on } })
    }

    private static func choice<Value: RawRepresentable<String>>(
        _ key: String, _ stored: Settings.CodingKeys, _ path: WritableKeyPath<Settings, Value> & Sendable
    ) -> HelperField {
        HelperField(
            key: key, stored: stored, get: { .text($0[keyPath: path].rawValue) },
            set: {
                if case let .text(name) = $1, let value = Value(rawValue: name) { $0[keyPath: path] = value }
            })
    }

    /// Seconds there, whole minutes in the settings: up, so that a limit
    /// there was does not become none.
    private static func minutes(
        _ key: String, _ stored: Settings.CodingKeys, _ path: WritableKeyPath<Settings, TimeInterval> & Sendable, longest: Int
    ) -> HelperField {
        HelperField(
            key: key, stored: stored,
            get: { .integer(Int(min((max($0[keyPath: path], 0) / 60).rounded(.up), Double(longest)))) },
            set: { if case let .integer(minutes) = $1 { $0[keyPath: path] = TimeInterval(minutes) * 60 } })
    }

    private static func rule(_ rule: RuleDefinition) -> HelperField {
        HelperField(
            key: SettingCatalog.incidentKey(rule.id), stored: .ruleSensitivities,
            get: { settings in
                let chosen = settings.sensitivity(for: rule.id)
                // A grade the rule does not have acts as the nearest it has.
                return .text((rule.sensitivities.contains(chosen) ? chosen : .medium).rawValue)
            },
            set: { settings, value in
                guard case let .text(name) = value, let grade = RuleSensitivity(rawValue: name) else { return }
                settings.ruleSensitivities[rule.id] = grade == .medium ? nil : grade
            })
    }
}

extension Settings {
    /// These with what the settings desk has in force: the settings of the
    /// file, and nothing of the state. A grade of a rule there is not goes:
    /// nothing keeps it.
    func taking(_ values: SettingValues) -> Settings {
        var settings = self
        settings.ruleSensitivities = [:]
        for field in HelperSettings.ofFile {
            if let value = values.value(of: field.key) { field.set(&settings, value) }
        }
        return settings.withSectionColours(SectionColours.entries(values.value(of: SectionColours.key)))
    }
}

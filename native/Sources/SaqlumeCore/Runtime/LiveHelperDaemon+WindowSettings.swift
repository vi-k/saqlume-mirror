import Foundation

// The settings the window itself lives by (task 561). They stand in the
// settings file like all the others, and the window draws by a copy of them in
// its own memory, so it comes up right with no helper to ask. Whenever the two
// meet, they say to each other what they have.

/// What the window says of its own settings.
struct WindowSettingsReport: Equatable, Sendable {
    /// One the owner pressed that no helper has taken yet.
    struct Press: Equatable, Sendable {
        let key: String
        let value: JSONValue
        let at: Date
    }

    /// Its whole copy; nil when it could not read its memory: what it draws by
    /// then is nobody's choice.
    var values: [String: JSONValue]?
    var owed: [Press] = []
}

extension LiveHelperDaemon {
    /// The presses made with no helper to take them, then the move of what the
    /// window kept before the settings file, once ever, and the answer is all
    /// of them as they are in force. Whatever fails fails whole: the window
    /// keeps what it has and says it again.
    func settleWindowSettings(
        _ report: WindowSettingsReport, context: RequestContext
    ) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        let desk = try requireFoundation().settings
        await desk.look(now: true)
        let catalog = await desk.values.catalog
        func taken(_ key: String, _ json: JSONValue) -> SettingValue? {
            guard SettingCatalog.isOfWindow(key), let spec = catalog[key] else { return nil }
            return spec.kind(catalog.host).reading(json)
        }

        for press in report.owed.sorted(by: { $0.at < $1.at }) {
            // One of a later window, or that may not be: nothing to keep it by.
            guard let value = taken(press.key, press.value) else { continue }
            do {
                try await changeSetting(press.key, to: value, chosen: press.at) { last in
                    // Whoever changed it since the press has the last word: a
                    // press that waited for a closed window must not take back
                    // what a session was asked for yesterday.
                    if let last, last.at > press.at { nil } else { .window }
                }
            } catch SettingRefusal.ownerWord { continue }
        }

        try await moveWindowSettings(report, desk: desk, taken: taken)
        return HelperRouteResponse(
            type: "window_settings",
            payload: [
                "values": .object(Self.windowSettings(await desk.values)),
                "window_values": .object(await desk.values.windowValues),
            ])
    }

    /// Puts into the file what the window kept before it, but for the
    /// defaults and what the owner just pressed. Each setting once: one a later
    /// build brings into the catalogue is moved when its window first says it.
    private func moveWindowSettings(
        _ report: WindowSettingsReport, desk: SettingsDesk, taken: (String, JSONValue) -> SettingValue?
    ) async throws {
        guard let values = report.values else { return }
        let moved = await desk.moved
        let fresh = Set(values.keys.filter(SettingCatalog.isOfWindow)).subtracting(moved)
        guard !fresh.isEmpty else { return }
        let catalog = await desk.values.catalog
        let pressed = Set(report.owed.map(\.key))
        var kept: [String: SettingValue] = [:]
        for (key, json) in values where fresh.contains(key) && !pressed.contains(key) {
            guard let value = taken(key, json), value != catalog[key]?.byDefault(catalog.host) else { continue }
            kept[key] = value
        }
        do { try await desk.moveOnce(kept, of: fresh) } catch { throw SettingRefusal(.file(error)) }
        await followingUp?.value
    }

    static func windowSettings(_ values: SettingValues) -> [String: JSONValue] {
        SettingCatalog.ofWindow.reduce(into: [:]) { $0[$1.key] = values.value(of: $1.key)?.json }
    }

    /// The helper's numbers the window says in its words (`helperValues`), and
    /// those the owner named for a rule: by them it knows to read the rules anew.
    static func helperValues(_ values: SettingValues) -> [String: Int] {
        let own = values.catalog.specs.reduce(into: [String: Int]()) { found, spec in
            if spec.rule != nil, case let .integer(value)? = values.changed[spec.key] { found[spec.key] = value }
        }
        return SettingCatalog.saidByWindow.reduce(into: own) { $0[$1.key] = values[$1] }
    }
}

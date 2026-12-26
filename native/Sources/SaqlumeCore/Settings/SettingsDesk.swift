import Foundation

/// The settings in force (task 558): the helper's one place that reads and
/// writes the settings file, keeps the journal of changes, and tells whoever
/// lives by a setting that it moved.
actor SettingsDesk {
    /// A file changed so lately may still be under the editor's pen: it is
    /// read at the next look, or when it has stood still since this one.
    static let settles: TimeInterval = 1

    struct Outcome: Equatable, Sendable {
        let was: SettingValue
        let now: SettingValue
        /// False when it was so already and nothing was written.
        let changed: Bool
    }

    enum Refusal: Error, Equatable, Sendable {
        case unknown(String)
        case notAllowed(String, allowed: String)
        case ownerOnly(String)
        /// No words of the owner's that allow it.
        case ownerWord(String)
        case file(SettingsStore.Failure)
    }

    nonisolated let store: SettingsStore
    private let clock: @Sendable () -> Date
    /// Told of a journal that could not be written.
    private let trouble: @Sendable (any Error) -> Void
    private(set) var values: SettingValues
    private(set) var settled: SettingsReading.Settled
    private(set) var journal: SettingsJournal
    /// The mistakes in the file a window told the owner of, by their id: kept
    /// beside the file, so a restart of the helper does not call again.
    private var announced: String?
    /// The file as last read, and as last seen while it was too fresh to.
    private var known: SettingsStore.Stamp?
    private var fresh: SettingsStore.Stamp??
    /// When the file was last looked at and found as `known`: an edit was made
    /// since.
    private var stood: Date
    private var listeners: [String: [@Sendable (SettingValue) async -> Void]] = [:]
    /// The last telling of listeners: each waits for the one before, so the
    /// latest value is the last one told.
    private var telling: Task<Void, Never>?

    /// Reads the file at once, however fresh: whoever starts with the helper
    /// needs the values now, and a half-written file is read again.
    init(
        data: URL, catalog: SettingCatalog = SettingCatalog(), clock: @escaping @Sendable () -> Date = { Date() },
        trouble: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        store = SettingsStore(data: data)
        self.clock = clock
        self.trouble = trouble
        var journal = SettingsJournal(data: data)
        stood = clock()
        known = store.stamp()
        let settled = SettingsReading.settle(store.read(), before: journal.inForce(catalog), catalog: catalog)
        Self.note(settled, in: &journal, catalog: catalog, at: clock(), trouble: trouble)
        self.journal = journal
        self.settled = settled
        values = SettingValues(catalog: catalog, changed: settled.changed)
        announced = try? String(contentsOf: Self.announcedURL(store), encoding: .utf8)
        // Put right while the helper was down.
        if announced != nil, SettingsProblems(settled, values: values, announced: nil) == nil {
            try? FileManager.default.removeItem(at: Self.announcedURL(store))
            announced = nil
        }
    }

    /// Calls `body` with each new value of `setting`, one after another;
    /// `change` answers once it has returned.
    func onChange<Value>(_ setting: Setting<Value>, _ body: @escaping @Sendable (Value) async -> Void) {
        listeners[setting.key, default: []].append { value in
            if let value = setting.read(value) { await body(value) }
        }
    }

    // MARK: - The file

    /// Looks whether the file changed and takes what it says: asked every few
    /// seconds, it costs one `stat`. With `now` a fresh file is read too.
    func look(now: Bool = false) async {
        let looked = clock()
        let stamp = store.stamp()
        guard stamp != known else {
            stood = looked
            fresh = nil
            return
        }
        if !now, fresh != .some(stamp) {
            // Gone may be an editor that puts the new file in the old one's
            // place; a time to come is a clock set back.
            let age = stamp.map { clock().timeIntervalSince($0.modified) }
            if age.map({ $0 < Self.settles }) ?? true {
                fresh = .some(stamp)
                return
            }
        }
        await take()
    }

    /// Reads the file and puts it in force.
    private func take() async {
        fresh = nil
        let (since, now) = (stood, clock())
        // Before the reading: a change after it is seen at the next look.
        known = store.stamp()
        stood = now
        // The owner may ask a session for more right after the edit: noted as
        // of the look that found it, it would be newer than their words. A
        // file put there with a time of its own changed nobody knows when.
        let edited = known.map(\.modified).flatMap { $0 >= since && $0 <= now ? $0 : nil } ?? now
        let catalog = values.catalog
        let before = values
        settled = SettingsReading.settle(store.read(), before: values.changed, catalog: catalog)
        Self.note(settled, in: &journal, catalog: catalog, at: edited, trouble: trouble)
        values.changed = settled.changed
        // Put right: the same mistake made anew is told anew.
        if problems == nil { remember(nil) }
        await tell(since: before)
    }

    /// Writes into the journal what the file changed and the journal lacks.
    private static func note(
        _ settled: SettingsReading.Settled, in journal: inout SettingsJournal, catalog: SettingCatalog, at now: Date,
        trouble: (any Error) -> Void
    ) {
        for spec in catalog.specs {
            let was = journal.last(of: spec.key)?.now
            let value = settled.changed[spec.key]
            guard value != was else { continue }
            do {
                try journal.add(SettingChange(at: now, key: spec.key, was: was, now: value, by: .file))
            } catch { trouble(error) }
        }
    }

    // MARK: - What the owner is told

    /// What is wrong in the file; nil when nothing is.
    var problems: SettingsProblems? { SettingsProblems(settled, values: values, announced: announced) }

    /// A window showed the banner of the mistakes `id`.
    func announce(_ id: String) {
        guard problems?.id == id else { return }
        remember(id)
    }

    private func remember(_ id: String?) {
        guard announced != id else { return }
        announced = id
        let url = Self.announcedURL(store)
        do {
            if let id {
                try Data(id.utf8).write(to: url, options: .atomic)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        } catch { trouble(error) }
    }

    private static func announcedURL(_ store: SettingsStore) -> URL {
        store.url.deletingLastPathComponent().appendingPathComponent("settings-problems-announced")
    }

    // MARK: - A session's change

    /// Sets `key` to `value`, or back to its default when nil. The file is
    /// written first, then the journal, then the value takes effect.
    func change(_ key: String, to value: SettingValue?, by author: SettingChange.Author) async throws -> Outcome {
        try await change(key, to: value) { _ in author }
    }

    /// The same by whom `author` says, given the last change of `key`: nil is
    /// nobody allowed. Asked within the turn that writes, so no other change
    /// comes in between; not asked when there is nothing to change.
    func change(
        _ key: String, to value: SettingValue?, by author: @Sendable (SettingChange?) -> SettingChange.Author?
    ) async throws -> Outcome {
        let (spec, wanted) = try taking(key, value)
        let catalog = values.catalog
        await look(now: true)

        let before = values
        let was = before.value(of: key) ?? spec.byDefault(catalog.host)
        let now = wanted ?? spec.byDefault(catalog.host)
        // A wrong line of the key, one that repeats it too, is put right.
        let stands = !settled.reading.problems.contains { $0.key == key } && settled.trouble == nil
        // Asked for the default outright, the line goes even if it says it.
        if stands, was == now, value != nil || values.changed[key] == nil {
            return Outcome(was: was, now: now, changed: false)
        }
        guard let author = author(journal.last(of: key)) else { throw Refusal.ownerWord(key) }
        do {
            try store.change { SettingsFile.replacing(key, with: wanted, in: $0) }
        } catch {
            throw Refusal.file(error)
        }
        // A spoiled line put right to what was in force is no change of it.
        if before.changed[key] != wanted {
            do {
                try journal.add(SettingChange(
                    at: clock(), key: key, was: before.changed[key], now: wanted, by: author))
            } catch { trouble(error) }
        }
        await take()
        return Outcome(was: was, now: values.value(of: key) ?? now, changed: true)
    }

    /// What a change would make of `key`, with nothing changed.
    func preview(_ key: String, to value: SettingValue?) async throws -> Outcome {
        let (spec, wanted) = try taking(key, value)
        await look(now: true)
        let byDefault = spec.byDefault(values.catalog.host)
        return Outcome(was: values.value(of: key) ?? byDefault, now: wanted ?? byDefault, changed: false)
    }

    /// The setting and what its line would say: nil for no line.
    private func taking(_ key: String, _ value: SettingValue?) throws -> (SettingSpec, SettingValue?) {
        let catalog = values.catalog
        guard let spec = catalog[key] else { throw Refusal.unknown(key) }
        guard spec.lock == .none else { throw Refusal.ownerOnly(key) }
        guard let value else { return (spec, nil) }
        let kind = spec.kind(catalog.host)
        guard let taken = kind.taking(value) else { throw Refusal.notAllowed(key, allowed: kind.allowed) }
        // The default is no change: a new one is to reach it.
        return (spec, taken == spec.byDefault(catalog.host) ? nil : taken)
    }

    // MARK: - Telling

    private func tell(since before: SettingValues) async {
        let moved = values.catalog.specs.map(\.key).filter {
            listeners[$0] != nil && before.value(of: $0) != values.value(of: $0)
        }
        guard !moved.isEmpty else {
            // What this call found in force may still be on its way.
            await telling?.value
            return
        }
        let earlier = telling
        let task = Task {
            await earlier?.value
            for key in moved {
                guard let value = values.value(of: key) else { continue }
                for listener in listeners[key] ?? [] { await listener(value) }
            }
        }
        telling = task
        await task.value
    }
}

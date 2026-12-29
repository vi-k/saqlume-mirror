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
        /// The other half of its pair, which went with it.
        var also: SettingMove?
        /// The owner's numbers of a rule that its grade took back, and the
        /// halves that went by them.
        var gone: [SettingMove] = []
    }

    enum Refusal: Error, Equatable, Sendable {
        case unknown(String)
        case notAllowed(String, allowed: String)
        case ownerOnly(String)
        /// No words of the owner's that allow it.
        case ownerWord(String)
        /// It cannot be so until what it needs is there.
        case needs(String, SettingNeed)
        /// It is no longer what the new value was made from, but this.
        case movedOn(String, SettingValue)
        /// It does not go with the value of another, `SettingPair`'s, whose
        /// line in the file is wrong and not to be written over.
        case against(String, other: String, value: SettingValue, side: SettingPair.Side)
        /// The shortcut is of `by`.
        case taken(String, SettingValue, by: String)
        /// The shortcut is not of the one to trade it with: of `by`.
        case elsewhere(String, SettingValue, by: String)
        /// Nobody else has it, or it is no shortcut.
        case nothingToSwap(String)
        case file(SettingsStore.Failure)
    }

    nonisolated let store: SettingsStore
    private let clock: @Sendable () -> Date
    /// Told of a journal that could not be written.
    private let trouble: @Sendable (any Error) -> Void
    private(set) var values: SettingValues
    private(set) var settled: SettingsReading.Settled
    /// What the file says, before what is held.
    private var read: SettingsReading.Settled
    /// Settings whose value in the file waits for something: the default is in
    /// force meanwhile.
    private var held: [String: SettingNeed] = [:]
    /// The settings under the owner's lock as the helper has them in force,
    /// where not the default, and those whose line it has yet to put right.
    /// Nil till it says: then no line is a proposal.
    private var confirmed: (changed: [String: SettingValue], owed: Set<String>)?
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
    private var followers: [(keys: Set<String>, body: @Sendable (SettingValues) async -> Void)] = []
    private var mover: (@Sendable ([String], SettingValues) async -> Void)?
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
        Self.raiseKept(in: store, noting: &journal, catalog: catalog, at: stood, trouble: trouble)
        known = store.stamp()
        let settled = SettingsReading.settle(store.read(), before: journal.inForce(catalog), catalog: catalog)
        let now = clock()
        // An edit made while no helper ran is as old as the file: noted as of
        // this start, it would be newer than what the owner pressed after it.
        Self.note(
            settled, before: journal.inForce(catalog), in: &journal, catalog: catalog, at: now,
            edited: known.map(\.modified).flatMap { $0 <= now ? $0 : nil }, trouble: trouble)
        self.journal = journal
        self.settled = settled
        read = settled
        values = SettingValues(catalog: catalog, changed: settled.changed)
        announced = try? String(contentsOf: Self.announcedURL(store), encoding: .utf8)
    }

    /// Charts of 12 hours with 6 of them kept were two good lines before the
    /// two became a pair (task 565), and would both be refused now. The
    /// journal has them in force only from that time: what is kept goes up to
    /// the charts, and nothing is deleted.
    private static func raiseKept(
        in store: SettingsStore, noting journal: inout SettingsJournal, catalog: SettingCatalog, at now: Date,
        trouble: (any Error) -> Void
    ) {
        let pair = SettingCatalog.chartsAndKept
        guard catalog.pair(with: pair.upper) == pair else { return }
        let before = journal.inForce(catalog)
        guard let span = before[pair.lower], let kept = before[pair.upper],
              !pair.stands(in: SettingValues(catalog: catalog, changed: before)) else { return }
        var raised = false
        do {
            try store.change { data in
                let said = SettingsFile.parse(data, catalog: catalog).values
                raised = said[pair.lower] == span && said[pair.upper] == kept
                return raised ? SettingsFile.replacing(pair.upper, with: span, in: data) : data
            }
            guard raised else { return }
            try journal.add(SettingChange(at: now, key: pair.upper, was: kept, now: span, by: .moved))
        } catch { trouble(error) }
    }

    /// Calls `body` with each new value of `setting`, one after another;
    /// `change` answers once it has returned.
    func onChange<Value>(_ setting: Setting<Value>, _ body: @escaping @Sendable (Value) async -> Void) {
        listeners[setting.key, default: []].append { value in
            if let value = setting.read(value) { await body(value) }
        }
    }

    /// Calls `body` with the values in force now, and again whenever one of
    /// `settings` moved: whoever keeps them for itself can miss no change
    /// (task 562). Returns once `body` has.
    func follow<Value>(_ settings: [Setting<Value>], _ body: @escaping @Sendable (SettingValues) async -> Void) async {
        followers.append((Set(settings.map(\.key)), body))
        let earlier = telling
        let task = Task {
            await earlier?.value
            await body(values)
        }
        telling = task
        await task.value
    }

    /// Calls `body` with the keys that moved and all the values, before those
    /// of `onChange`, in the same order and whoever found the change.
    func onMove(_ body: @escaping @Sendable ([String], SettingValues) async -> Void) { mover = body }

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
        let earlier = read.changed
        read = SettingsReading.settle(store.read(), before: earlier, catalog: catalog)
        Self.note(read, before: earlier, in: &journal, catalog: catalog, at: edited, trouble: trouble)
        await settle(since: before)
    }

    /// Puts what was read in force, but for what is held.
    private func settle(since before: SettingValues) async {
        settled = read
        for (key, need) in held {
            // A line that says the default asks for nothing it lacks.
            guard let value = settled.changed[key],
                  value != values.catalog[key]?.byDefault(values.catalog.host) else { continue }
            settled.changed[key] = nil
            guard let line = settled.reading.lines[key] else { continue }
            settled.reading.problems.append(SettingsFile.Problem(
                line: line, key: key, found: value.literal, kind: .needs(need)))
        }
        for (key, wrong) in onlyThere() {
            guard let line = settled.reading.lines[key] else { continue }
            settled.reading.problems.append(SettingsFile.Problem(
                line: line, key: key, found: wrong.literal, kind: .ownerOnly))
        }
        settled.reading.problems.sort { $0.line < $1.line }
        values.changed = settled.changed
        // Put right: the same mistake made anew is told anew.
        if problems == nil { remember(nil) }
        await tell(since: before)
    }

    /// Keeps `key` at its default while `need` is not there, and lets it go
    /// with nil: then what the file says takes effect. The helper says it
    /// once at its start, and only then is it known that a mistake the owner
    /// was told of has been put right meanwhile.
    func hold(_ key: String, _ need: SettingNeed?) async {
        guard held[key] != need else {
            if problems == nil { remember(nil) }
            return
        }
        held[key] = need
        await settle(since: values)
    }

    // MARK: - Under the owner's lock

    /// The helper has `changed` in force of the settings under the lock, the
    /// rest at their defaults, and the lines of `owed` yet to put right.
    func confirm(_ changed: [String: SettingValue], owed: Set<String>) async {
        confirmed = (changed, owed)
        await settle(since: values)
    }

    /// What the file proposes for the settings under the lock: the value of a
    /// line that says other than what is in force, and the default where the
    /// line of a changed one is gone. Nothing while the file does not read.
    var offered: [String: SettingValue] {
        proposed().filter { key, value in !isOnlyThere(key, value) }
    }

    /// The settings whose line was taken out though only the Settings page
    /// sets what that would make of them: the line is to be put back.
    var toPutBack: [String] {
        onlyThere().map(\.0).filter { read.reading.lines[$0] == nil }.sorted()
    }

    private func onlyThere() -> [(String, SettingValue)] {
        proposed().filter { isOnlyThere($0.key, $0.value) }.map { ($0.key, $0.value) }
    }

    private func isOnlyThere(_ key: String, _ value: SettingValue) -> Bool {
        guard case let .owner(_, only)? = values.catalog[key]?.lock else { return false }
        return only == value
    }

    private func proposed() -> [String: SettingValue] {
        guard let confirmed, read.trouble == nil else { return [:] }
        let catalog = values.catalog
        return catalog.specs.reduce(into: [:]) { found, spec in
            guard spec.lock != .none, !confirmed.owed.contains(spec.key), !read.reading.broken.contains(spec.key)
            else { return }
            let byDefault = spec.byDefault(catalog.host)
            let said = read.reading.locked[spec.key] ?? byDefault
            if said != confirmed.changed[spec.key] ?? byDefault { found[spec.key] = said }
        }
    }

    /// Writes the line of `key` as the helper has it in force, or takes it out
    /// for the default.
    func mirror(_ key: String) async throws(SettingsStore.Failure) {
        let value = confirmed?.changed[key]
        try store.change { SettingsFile.replacing(key, with: value, in: $0) }
        await take()
    }

    /// What the file says of `key`, held or not; nil when it says nothing.
    func asked(_ key: String) -> SettingValue? { read.changed[key] }

    /// Writes into the journal what the file changed and the journal lacks.
    private static func note(
        _ settled: SettingsReading.Settled, before: [String: SettingValue], in journal: inout SettingsJournal,
        catalog: SettingCatalog, at now: Date, edited: Date? = nil, trouble: (any Error) -> Void
    ) {
        let earlier = SettingValues(catalog: catalog, changed: before)
        let later = SettingValues(catalog: catalog, changed: settled.changed)
        for spec in catalog.specs where spec.lock == .none {
            let last = journal.last(of: spec.key)
            let was = last?.now
            let value = settled.changed[spec.key]
            guard value != was else { continue }
            // A file older than the change before it was put there since.
            let at = edited.flatMap { edited in last.map { edited >= $0.at } ?? true ? edited : nil } ?? now
            do {
                try journal.add(SettingChange(
                    at: at, key: spec.key, was: was ?? earlier.counted(spec.key), now: value, by: .file,
                    also: Self.unnamed(with: spec.key, from: earlier, to: later)))
            } catch { trouble(error) }
        }
    }

    // MARK: - What the owner is told

    /// What is wrong in the file; nil when nothing is.
    var problems: SettingsProblems? {
        var inForce = values
        inForce.changed.merge(confirmed?.changed ?? [:]) { $1 }
        return SettingsProblems(settled, values: inForce, announced: announced)
    }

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

    // MARK: - A change

    /// Sets `key` to `value`, or back to its default when nil. The file is
    /// written first, then the journal, then the value takes effect.
    func change(_ key: String, to value: SettingValue?, by author: SettingChange.Author) async throws -> Outcome {
        try await change(key, to: value) { _ in author }
    }

    /// The same by whom `author` says, given the last change of `key` somebody
    /// chose: nil is nobody allowed. Asked within the turn that writes, so no other change
    /// comes in between; not asked when there is nothing to change.
    ///
    /// `from` is the value the new one was made from: somebody changed it
    /// since, and nothing is written. `chosen` is when the owner chose it,
    /// where that was earlier than now. A grade of a rule takes back the
    /// numbers the owner named, but with `keepNumbers`. A shortcut another
    /// setting has is given only with `swap`, that setting: it gets the one
    /// `key` had, in the same writing.
    ///
    /// `merging` lays the colours of `value` over those that stand, read with
    /// no wait before the writing: of two sessions that paint at once neither
    /// takes the other's off.
    func change(
        _ key: String, to value: SettingValue?, from: SettingValue? = nil, chosen: Date? = nil,
        keepNumbers: Bool = false, swap: String? = nil, merging: Bool = false,
        by author: @Sendable (SettingChange?) -> SettingChange.Author?
    ) async throws -> Outcome {
        await look(now: true)
        let (spec, asked) = try taking(key, value, merging: merging)
        let catalog = values.catalog

        let before = values
        let was = before.value(of: key) ?? spec.byDefault(catalog.host)
        let swap = try trading(key, asked, with: swap, in: values)
        let planned = said(in: writing(key, asked, keepNumbers: keepNumbers, swap: swap, in: standing() ?? Data()))
        let going = taken(by: key, asked, keepNumbers: keepNumbers).filter { read.changed[$0] != nil }
        let now = planned.value(of: key) ?? spec.byDefault(catalog.host)
        // A wrong line of the key, one that repeats it too, is put right.
        let stands = !settled.reading.problems.contains { $0.concerns(key) } && settled.trouble == nil
        let along = SettingMove(with: key, from: before, to: planned)
        // Named just as the other half gave it, it gets a line and stays so.
        let recorded = planned.changed[key] == nil || values.changed[key] != nil
        // Asked for the default outright, the line goes even if it says it.
        if stands, was == now, recorded, along == nil, going.isEmpty,
           value != nil || values.changed[key] == nil {
            return Outcome(was: was, now: now, changed: false)
        }
        if let from, spec.kind(catalog.host).taking(from) != was { throw Refusal.movedOn(key, was) }
        let allowed = author
        guard let author = allowed(journal.lastChosen(key)) else { throw Refusal.ownerWord(key) }
        // The half that goes along was somebody's choice too.
        if let along, allowed(journal.lastChosen(along.key)) == nil { throw Refusal.ownerWord(key) }
        // So was each number a grade takes back, and the grade a number goes
        // over: older words undo neither.
        for other in going + [spec.rule].compactMap({ $0 }) where allowed(journal.lastChosen(other)) == nil {
            throw Refusal.ownerWord(other)
        }
        // Judged by what the file will say, which the owner may be writing in:
        // the other half of a pair there may be one that is not in force.
        var against: Refusal?
        var after = before
        do {
            try store.change { data in
                let new = writing(key, asked, keepNumbers: keepNumbers, swap: swap, in: data)
                against = conflict(of: key, in: new) ?? held(key, asked, not: swap, in: data)
                after = said(in: new)
                return against == nil ? new : data
            }
        } catch {
            throw Refusal.file(error)
        }
        if let against { throw against }
        // A spoiled line put right to what was in force is no change of it.
        let moment = chosen.map { min($0, clock()) }
        for number in going where after.changed[number] == nil {
            note(
                number, was: read.changed[number], now: nil, by: author, at: moment,
                also: Self.unnamed(with: number, from: before, to: after).flatMap { going.contains($0.key) ? nil : $0 })
        }
        if let other = catalog.pair(with: key)?.other(than: key) ?? swap, read.changed[other] != after.changed[other] {
            note(
                other, was: read.changed[other] ?? before.counted(other), now: after.changed[other], by: author,
                at: moment)
        }
        // The grade that stood, chosen anew, is a choice all the same: words
        // said before it are to name no number over it.
        if read.changed[key] != after.changed[key] || going.contains(where: { after.changed[$0] == nil }) {
            note(
                key, was: read.changed[key] ?? before.counted(key), now: after.changed[key], by: author, at: moment,
                also: Self.unnamed(with: key, from: before, to: after))
        }
        await take()
        return Outcome(
            was: was, now: values.value(of: key) ?? now, changed: true,
            also: SettingMove(with: key, from: before, to: values), gone: Self.gone(going, from: before, to: values))
    }

    /// The numbers a change of `key` to `value` takes back: a rule's, when a
    /// grade is chosen for it.
    private func taken(by key: String, _ value: SettingValue?, keepNumbers: Bool) -> [String] {
        keepNumbers || value == .text(RuleSensitivity.off.rawValue) ? [] : values.catalog.numbers(of: key)
    }

    /// What became of the numbers `keys` once their lines went, and of the
    /// halves that went by them.
    private static func gone(_ keys: [String], from before: SettingValues, to after: SettingValues) -> [SettingMove] {
        keys.flatMap { key -> [SettingMove] in
            guard let was = before.value(of: key), let now = after.value(of: key) else { return [] }
            let along = unnamed(with: key, from: before, to: after).flatMap { keys.contains($0.key) ? nil : $0 }
            return [SettingMove(key, was: was, now: now)] + [along].compactMap { $0 }
        }
    }

    /// The grade the rule `key` stands at, or stood at before it was turned
    /// off: the one its numbers were named over.
    func gradeUnderNumbers(of key: String) -> SettingValue? {
        let off = SettingValue.text(RuleSensitivity.off.rawValue)
        if let value = values.value(of: key), value != off { return value }
        let turned = journal.changes.last { $0.key == key && $0.now == off && $0.was != off }
        return turned?.was ?? values.catalog[key]?.byDefault(values.catalog.host)
    }

    /// Writes into the journal a change made elsewhere: of a setting under the
    /// owner's lock, which the helper keeps with its state.
    func note(
        _ key: String, was: SettingValue?, now: SettingValue?, by author: SettingChange.Author,
        askedBy: SettingChange.Asker? = nil, refused: SettingValue? = nil, at moment: Date? = nil,
        also: SettingMove? = nil
    ) {
        do {
            try journal.add(SettingChange(
                at: moment ?? clock(), key: key, was: was, now: now, by: author, askedBy: askedBy, refused: refused,
                also: also))
        } catch { trouble(error) }
    }

    /// Puts into the file the settings of `former` it has no line of: they
    /// come from `settings.json` (task 559) or the window's memory (task 561). In one writing, so an interrupted
    /// move is begun anew with nothing half done.
    func adopt(_ former: [String: SettingValue]) async throws(SettingsStore.Failure) {
        let catalog = values.catalog
        var added: [String] = []
        try store.change { data in
            let standing = SettingsFile.parse(data, catalog: catalog)
            added = catalog.specs.map(\.key).filter {
                former[$0] != nil && standing.values[$0] == nil && !standing.broken.contains($0)
            }
            return added.reduce(data) { SettingsFile.replacing($1, with: former[$1], in: $0) }
        }
        for key in added where journal.last(of: key)?.now != former[key] {
            note(key, was: nil, now: former[key], by: .moved)
        }
        await take()
    }

    /// The settings moved into the file from where they lay before: the
    /// window's own, and the colours of the sections. Said by a
    /// file of its own, a key a line: a helper of before writes its state anew
    /// and would drop a field it does not know, and the move would be made
    /// again. The first builds left it empty.
    var moved: Set<String> {
        guard let mark = try? Data(contentsOf: Self.movedURL(store)) else { return [] }
        let keys = String(decoding: mark, as: UTF8.self).split(separator: "\n").map(String.init)
        return keys.isEmpty ? SettingCatalog.ofWindowAtFirst : Set(keys)
    }

    /// Moves what was kept of `keys` before the file, `former`, and
    /// marks them. The mark goes last: cut short, the move is made anew, and
    /// finds the lines there.
    func moveOnce(_ former: [String: SettingValue], of keys: Set<String>) async throws(SettingsStore.Failure) {
        if !former.isEmpty { try await adopt(former) }
        let mark = moved.union(keys).sorted().joined(separator: "\n") + "\n"
        do {
            try Data(mark.utf8).write(to: Self.movedURL(store), options: .atomic)
        } catch { throw .notWritten(error.localizedDescription) }
    }

    private static func movedURL(_ store: SettingsStore) -> URL {
        store.url.deletingLastPathComponent().appendingPathComponent("window-settings-moved")
    }

    /// What a change would make of `key`, with nothing changed.
    func preview(
        _ key: String, to value: SettingValue?, from: SettingValue? = nil, keepNumbers: Bool = false,
        swap: String? = nil, merging: Bool = false
    ) async throws -> Outcome {
        await look(now: true)
        let (spec, asked) = try taking(key, value, merging: merging)
        let byDefault = spec.byDefault(values.catalog.host)
        let was = values.value(of: key) ?? byDefault
        var (now, also, gone) = (asked ?? byDefault, SettingMove?.none, [SettingMove]())
        let swap = try trading(key, asked, with: swap, in: values)
        if let standing = standing() {
            let new = writing(key, asked, keepNumbers: keepNumbers, swap: swap, in: standing)
            if let against = conflict(of: key, in: new) { throw against }
            let after = said(in: new)
            (now, also) = (after.value(of: key) ?? now, SettingMove(with: key, from: values, to: after))
            gone = Self.gone(
                taken(by: key, asked, keepNumbers: keepNumbers).filter { read.changed[$0] != nil }, from: values,
                to: after)
        }
        if let from, was != now, spec.kind(values.catalog.host).taking(from) != was {
            throw Refusal.movedOn(key, was)
        }
        return Outcome(was: was, now: now, changed: false, also: also, gone: gone)
    }

    /// The file as it is; nil when it does not read.
    private func standing() -> Data? {
        switch store.read() {
        case .absent: Data()
        case let .text(data): data
        case .trouble: nil
        }
    }

    /// What a file of `data` says. A spoiled line leaves its setting as it is.
    private func said(in data: Data) -> SettingValues {
        let reading = SettingsFile.parse(data, catalog: values.catalog)
        var said = SettingValues(catalog: values.catalog, changed: reading.values)
        for key in reading.broken { said.changed[key] = read.changed[key] }
        _ = said.settleShortcuts()
        return said
    }

    /// `data` with `key` set to `value`, or to its default when nil. The other
    /// half of a pair, which the owner did not name, goes with it: its line
    /// goes too where it is told by this one, and is moved to the nearest that
    /// does where the two no longer go together.
    private func writing(
        _ key: String, _ value: SettingValue?, keepNumbers: Bool, swap: String?, in data: Data
    ) -> Data {
        let catalog = values.catalog
        if catalog.isShortcut(key) { return trading(key, value, with: swap, in: data) }
        let data = taken(by: key, value, keepNumbers: keepNumbers)
            .reduce(data) { SettingsFile.replacing($1, with: nil, in: $0) }
        let told = said(in: data)
        guard let byDefault = told.standing(key) else { return data }
        // What a grade gives is no line; with the rule off there is no grade.
        let always = value != nil && told.isUngraded(key)
        let bare = SettingsFile.replacing(key, with: nil, in: data)
        guard let pair = catalog.pair(with: key), let other = pair.other(than: key) else {
            return SettingsFile.replacing(key, with: value == byDefault && !always ? nil : value, in: data)
        }
        // The half that is told by the other has no default of its own, and a
        // number of a rule goes back to where the other leaves it.
        guard let wanted = value ?? (pair.leads(other) || pair.apart == .nearest ? said(in: bare).value(of: key) : byDefault)
        else { return data }
        var base = data
        if !SettingsFile.parse(data, catalog: catalog).broken.contains(other) {
            var beside = told
            beside.changed[key] = wanted
            if pair.leads(key) {
                base = SettingsFile.replacing(other, with: nil, in: data)
            } else if !pair.stands(in: beside), let old = beside.changed[other],
                      let fitted = beside.fitted(other, old) {
                beside.changed[other] = nil
                base = SettingsFile.replacing(
                    other, with: beside.value(of: other) == fitted ? nil : fitted, in: data)
            }
        }
        let without = SettingsFile.replacing(key, with: nil, in: base)
        // No line where it is so without one, unless the owner named it: the
        // other half, moved later, would count it anew. One that is told by
        // the other goes with it named or not.
        let needless = !always && said(in: without).value(of: key) == wanted
            && (value == nil || wanted == byDefault || pair.leads(other))
        return needless ? without : SettingsFile.replacing(key, with: wanted, in: base)
    }

    // MARK: - Shortcuts

    /// The setting that gives `key` the shortcut asked for, by `values`: the
    /// one it is to trade with, or nil where the shortcut is free.
    private func trading(
        _ key: String, _ value: SettingValue?, with other: String?, in values: SettingValues
    ) throws(Refusal) -> String? {
        guard values.catalog.isShortcut(key) else {
            if other != nil { throw .nothingToSwap(key) }
            return nil
        }
        guard case let .text(wanted)? = value ?? values.standing(key), values.value(of: key) != .text(wanted)
        else { return nil }
        guard let holder = values.holder(of: wanted, besides: key) else {
            if other != nil { throw .nothingToSwap(key) }
            return nil
        }
        guard let other else { throw .taken(key, .text(wanted), by: holder) }
        guard other == holder else { throw .elsewhere(key, .text(wanted), by: holder) }
        return holder
    }

    /// What keeps `key` from the shortcut asked for as the file lies when it
    /// is written: another than `swap` has it by now.
    private func held(_ key: String, _ value: SettingValue?, not swap: String?, in data: Data) -> Refusal? {
        let said = said(in: data)
        guard said.catalog.isShortcut(key), case let .text(wanted)? = value ?? said.standing(key),
              let holder = said.holder(of: wanted, besides: key), holder != swap else { return nil }
        return swap == nil ? .taken(key, .text(wanted), by: holder) : .elsewhere(key, .text(wanted), by: holder)
    }

    /// `data` with the shortcut `value` given to `key`, and the one it had to
    /// `other`. A line that names either too and is not in force goes: it
    /// might come first now.
    private func trading(_ key: String, _ value: SettingValue?, with other: String?, in data: Data) -> Data {
        let catalog = values.catalog
        let told = said(in: data)
        let named = SettingsFile.parse(data, catalog: catalog).values
        func written(_ value: SettingValue?, for key: String, in data: Data) -> Data {
            SettingsFile.replacing(key, with: value == told.standing(key) ? nil : value, in: data)
        }
        let wanted = value ?? told.standing(key)
        let moving = [wanted, other == nil ? nil : told.value(of: key)].filter { $0 != .text("") }
        let idle = catalog.shortcuts.filter { shortcut in
            shortcut != key && shortcut != other && told.changed[shortcut] == nil
                && named[shortcut].map { moving.contains($0) } == true
        }
        let given = written(
            wanted, for: key, in: idle.reduce(data) { SettingsFile.replacing($1, with: nil, in: $0) })
        return other.map { written(told.value(of: key), for: $0, in: given) } ?? given
    }

    /// The other half of the pair of `key` where it moved with no line of its
    /// own to say so.
    private static func unnamed(
        with key: String, from before: SettingValues, to after: SettingValues
    ) -> SettingMove? {
        SettingMove(with: key, from: before, to: after).flatMap { after.changed[$0.key] == nil ? $0 : nil }
    }

    /// What keeps `key` from being what a file of `data` says: its other half
    /// there.
    private func conflict(of key: String, in data: Data) -> Refusal? {
        guard let pair = values.catalog.pair(with: key), let other = pair.other(than: key) else { return nil }
        let said = said(in: data)
        guard !pair.stands(in: said), let value = said.value(of: other) else { return nil }
        return .against(key, other: other, value: value, side: pair.side(of: key))
    }

    /// The setting and the value asked for: nil for the default.
    private func taking(
        _ key: String, _ value: SettingValue?, merging: Bool = false
    ) throws -> (SettingSpec, SettingValue?) {
        let catalog = values.catalog
        guard let spec = catalog[key] else { throw Refusal.unknown(key) }
        guard spec.lock == .none else { throw Refusal.ownerOnly(key) }
        guard let value else { return (spec, nil) }
        let kind = spec.kind(catalog.host)
        guard var taken = kind.taking(value) else {
            throw Refusal.notAllowed(key, allowed: kind.allowed(instead: value))
        }
        if merging, let colours = kind.colours, case let .list(changes) = value,
           case let .list(standing)? = values.value(of: key), let all = colours.merged(changes, over: standing) {
            taken = .list(all)
        }
        // The default is no change: a new one is to reach it.
        guard taken != spec.byDefault(catalog.host) else { return (spec, taken) }
        if let need = held[key] { throw Refusal.needs(key, need) }
        return (spec, taken)
    }

    // MARK: - Telling

    private func tell(since before: SettingValues) async {
        let moved = values.catalog.specs.filter { spec in
            before.value(of: spec.key) != values.value(of: spec.key)
                // A number named just as the grade gives it is the owner's all
                // the same, and the window says so.
                || spec.rule != nil && (before.changed[spec.key] == nil) != (values.changed[spec.key] == nil)
        }.map(\.key)
        guard !moved.isEmpty else {
            // What this call found in force may still be on its way.
            await telling?.value
            return
        }
        let earlier = telling
        let task = Task {
            await earlier?.value
            await mover?(moved, values)
            for key in moved {
                guard let value = values.value(of: key) else { continue }
                for listener in listeners[key] ?? [] { await listener(value) }
            }
            for follower in followers where !follower.keys.isDisjoint(with: moved) { await follower.body(values) }
        }
        telling = task
        await task.value
    }
}

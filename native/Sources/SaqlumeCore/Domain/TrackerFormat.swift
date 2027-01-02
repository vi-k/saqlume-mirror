import Foundation

/// The state of a tracker task. Only the window (the owner) sets it in part 1.
/// `deferred` is an open task nobody takes and nothing counts, until the
/// owner puts it back in the plan (task 76,
/// `docs/records/2026-12-03-task-type-and-deferred-design.md`). `waiting`
/// is a task nobody holds until the tasks in its `waits` close, or the owner
/// lifts the wait: it keeps its stage and goes on from it (task 135).
enum TrackerStatus: String, Codable, Sendable, CaseIterable {
    case open
    case working
    case review
    case returned
    case done
    case dropped
    case deferred
    case waiting
}

/// What kind of work a task is: the header's `type` (task 76), a key by the
/// rule of types in their own files (task 424,
/// `docs/records/2026-12-19-types-in-own-files-design.md`): lower-case Latin
/// letters, digits and hyphens, not a hyphen first, up to 40, and not
/// `none`. The standard three are constants; any other key is a project's
/// own type, which the build of its types knows or not. A task with no
/// key, or a value off the rule, has no type. On the wire a key is the one
/// string it is, and a string off the rule does not decode (the standard
/// library's coding of a `RawRepresentable` of `String`).
struct TrackerTypeKey: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    let rawValue: String

    init?(rawValue: String) {
        guard Self.isKey(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(standard: String) { rawValue = standard }

    static let feature = TrackerTypeKey(standard: "feature")
    static let bug = TrackerTypeKey(standard: "bug")
    static let debt = TrackerTypeKey(standard: "debt")

    /// The standard keys, in their order.
    static let standard: [TrackerTypeKey] = [.feature, .bug, .debt]

    /// The longest key.
    static let longest = 40

    var description: String { rawValue }

    /// Whether [word] is a key by the rule: `^[a-z0-9][a-z0-9-]{0,39}$`, not
    /// `none`.
    static func isKey(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard let first = scalars.first, scalars.count <= longest, word != "none" else { return false }
        func letterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
        }
        return letterOrDigit(first) && scalars.dropFirst().allSatisfy { letterOrDigit($0) || $0 == "-" }
    }

    /// [keys] each once, in a steady order: the standard ones first, in
    /// theirs, then the rest by the alphabet. A file written from the keys
    /// of the standard three reads as it did when they were all there were.
    static func ordered<Keys: Sequence>(_ keys: Keys) -> [TrackerTypeKey] where Keys.Element == TrackerTypeKey {
        let all = Set(keys)
        return standard.filter(all.contains)
            + all.subtracting(standard).sorted { $0.rawValue < $1.rawValue }
    }
}

/// The name the code knew a task's type by before types had files of their
/// own (task 424).
typealias TrackerTaskType = TrackerTypeKey

/// Where a session's offer to the owner stands (task 167): `open` until the
/// owner's press, then the owner's decision, which stands: a task for later
/// (`task`), fix it in this task (`fix`), or drop it (`drop`). A session's
/// question stands in the same list (task 267) with states of its own:
/// `ask` until the owner answers it, `may` the same for one that may go
/// unanswered, then `answered`, `withdrawn` by the session, or `lapsed`. Its
/// proposal of a new title (task 669) waits as `title`.
enum TrackerOfferState: String, Codable, Sendable, CaseIterable {
    case open
    case task
    case fix
    case drop
    case ask
    case may
    case title
    case answered
    case withdrawn
    case lapsed
    // A session's edit of a periodic task (task 334): waiting, and its ends.
    case edit
    case accepted
    case rejected
    case replaced
}

/// The decision recommended to the owner on an offer (task 185), by the
/// judge of it since task 266: `task`, `fix` or `drop`, never `open`, and
/// why, one line. It decides nothing: the owner presses any of the three.
struct TrackerOfferAdvice: Equatable, Sendable {
    let decision: TrackerOfferState
    var reason: String? = nil
}

/// A session's offer to the owner, as its note in the feed says it (task
/// 167): `offer <number> by <by>: <title>`, then `into: <project>` for a
/// task of another project, `recommend: <decision>[: <reason>]` when the
/// session named one (task 185), `verdict: <the judge's words>` (task 266),
/// a blank line and the text.
struct TrackerOffer: Equatable, Sendable {
    let number: Int
    let title: String
    let text: String
    /// The name of the session that made it, as the feed signs it.
    let by: String
    /// Another project's main checkout the task would go into; nil for this
    /// project.
    let project: String?
    /// The decision the session recommends; nil when it named none.
    var advice: TrackerOfferAdvice? = nil
    /// What the judge found of it, one line; nil for an offer from before
    /// task 266.
    var verdict: String? = nil
    /// The finding of a review it is of (task 390).
    var finding: TrackerOfferFinding? = nil

    /// The request of a task the owner makes of it: what the judge found,
    /// named in the user's [language], then the session's text. The request
    /// is read weeks later, when the feed the offer was made in may be in
    /// the archive (the owner's choice, task 266).
    func taskBody(_ language: AppLanguage.Resolved) -> String {
        guard let verdict else { return text }
        let judge = switch language {
        case .ru: "Судья"
        case .en: "Judge"
        }
        return text.isEmpty ? "\(judge): \(verdict)" : "\(judge): \(verdict)\n\n\(text)"
    }
}

/// The owner's decision on an offer, as its note in the feed says it (task
/// 167): `offer <number> decided by the owner: <decision>`. `task` is the
/// task it made, `project` that task's project when it is another one.
struct TrackerOfferDecision: Equatable, Sendable {
    let offer: Int
    let state: TrackerOfferState
    var task: Int? = nil
    var project: String? = nil
}

/// One entry of a task's feed. `at` is the `YYYY-MM-DD HH:MM ±HH:MM` text of the
/// heading, kept as written; one from before task 163 has no offset.
struct TrackerEntry: Equatable, Sendable {
    let at: String
    let author: String
    let text: String
}

/// How a session works an epic: with the owner in its console, or on its own.
/// The header's `mode` key says so; no key is `interactive`.
enum TrackerMode: String, Codable, Sendable {
    case interactive
    case auto
}

/// One `key: value` line of a task file's header. Keys the tracker does not
/// know are kept as they are.
struct TrackerHeaderField: Equatable, Sendable {
    var key: String
    var value: String
}

/// A parsed `task.md` or `epic.md`: the header, the request (`body`) and the
/// feed. A header that is missing, has no closing `---` or has a line without
/// `:` is not an error: `headerBroken` is set, `header` is empty and `body` is
/// the whole text.
struct TrackerDocument: Equatable, Sendable {
    var header: [TrackerHeaderField]
    var headerBroken: Bool
    var body: String
    var entries: [TrackerEntry]

    func value(_ key: String) -> String? {
        header.first { $0.key == key }?.value
    }

    func nonEmpty(_ key: String) -> String? {
        guard let value = value(key), !value.isEmpty else { return nil }
        return value
    }

    var title: String? { nonEmpty("title") }
    var status: TrackerStatus? { nonEmpty("status").flatMap(TrackerStatus.init(rawValue:)) }
    var order: Int? { nonEmpty("order").flatMap { Int($0) } }
    var created: String? { nonEmpty("created") }
    var closed: String? { nonEmpty("closed") }
    /// How many entries of the feed a session has read through
    /// `describe_tracker`: the owner's among them are read. 0 when none
    /// was, or when the header says nothing a count can be read from.
    var read: Int { nonEmpty("read").flatMap { Int($0) }.map { max(0, $0) } ?? 0 }

    /// The session that holds the task, as `<vendor> <session id>`; nil when
    /// none does.
    var session: String? { nonEmpty("session") }

    /// The session that held the item when it closed, as `session` named
    /// it (task 182): its Conversation lists the task among its own done
    /// and dropped ones. None for an item closed with nobody holding it,
    /// and for one closed before the key.
    var heldBy: String? { nonEmpty("held_by") }

    /// The sessions that held the item and let go of it, each once, in the
    /// order they did (task 182): a Conversation reads a file named alone
    /// in the folders of the tasks its session held before too.
    var heldBefore: [String] { keys("held_before") }

    /// Lets go of the holder: `session` goes with its process, and the
    /// session it named joins `held_before`.
    mutating func letGoOfHolder() {
        let holder = session
        header.removeAll { ["session", "session_process"].contains($0.key) }
        unsend()
        if let holder { rememberHolder(holder) }
    }

    /// [holder] joins `held_before`, once; one with a comma in it, which
    /// the list cannot keep, does not.
    mutating func rememberHolder(_ holder: String) {
        var list = heldBefore
        guard !holder.contains(","), !list.contains(holder) else { return }
        list.append(holder)
        setKeys("held_before", list)
    }

    /// The place of the item's close among the closes of its tracker held
    /// by a session, counted up from 1 (`close_order`): of two closed in
    /// one second, as `closed` names it, the later has the greater, and
    /// a Conversation lists them so (the first review of task 182, finding
    /// 6). Nil for one closed with nobody holding it, and for one closed
    /// before the key.
    var closeOrder: Int? { nonEmpty("close_order").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } }

    /// The item closes: `session` goes with its process, and [holder], the
    /// session that held it at the close, stays as `held_by`, its close
    /// [order] as `close_order` (`TrackerDesk.nextCloseOrder`); none takes
    /// both keys away.
    mutating func closeHold(heldBy holder: String?, order: @autoclosure () -> Int) {
        header.removeAll { ["session", "session_process", "held_by", "close_order"].contains($0.key) }
        if let holder {
            set("held_by", holder)
            set("close_order", String(order()))
        }
    }

    /// The item opens again: the session that held it at the close
    /// ([holder], else `held_by`) joins `held_before`, and `held_by` and
    /// `close_order` go.
    mutating func reopenHold(heldBy holder: String? = nil) {
        if let held = holder ?? heldBy { rememberHolder(held) }
        header.removeAll { $0.key == "held_by" || $0.key == "close_order" }
    }

    /// The root process of the session that holds the task
    /// (`ProcessIdentity.written`), nil when unknown: written beside
    /// `session` since task 179, which reads the holder by it (`heldBy`).
    var sessionProcess: ProcessIdentity? { nonEmpty("session_process").flatMap(ProcessIdentity.init(written:)) }

    /// The session of another project that added the task, as
    /// `<vendor> <session id>`; nil for a task made in its own project
    /// (task 93). Only that session puts files into it from there.
    var addedBy: String? { nonEmpty("added_by") }

    /// The work mode; a missing or unknown value is `interactive`, as an
    /// epic made before the key existed works with the owner.
    var mode: TrackerMode { nonEmpty("mode").flatMap(TrackerMode.init(rawValue:)) ?? .interactive }

    /// The owner's tags of the task, the header's `tags` split at commas, in
    /// order, each once, the first spelling of a tag kept («добавить задачам
    /// теги», task 30 of the tracker, 2026-11-30).
    var tags: [String] { TrackerFormat.tags(nonEmpty("tags") ?? "") }

    /// The values of the task's fields (task 425), each header line
    /// `field.<key>: <value>` by its key, as written: of two lines of one key
    /// the first, an empty one none. Which of them the task's type declares,
    /// and whether a value suits it, the header does not say.
    var fields: [String: String] {
        let prefix = TrackerTypeField.headerPrefix
        var out: [String: String] = [:]
        var seen: Set<String> = []
        for line in header where line.key.hasPrefix(prefix) {
            let key = String(line.key.dropFirst(prefix.count))
            guard !key.isEmpty, seen.insert(key).inserted, !line.value.isEmpty else { continue }
            out[key] = line.value
        }
        return out
    }

    /// Sets the field [key] to [value], a value `TrackerTypeField.normalized`
    /// stored, on one line: the first line of the key takes it and the others
    /// of the key go (a header written by hand may have two); a new key goes
    /// after the fields there are, or last. Nil or empty takes every line of
    /// the key away.
    mutating func setField(_ key: String, _ value: String?) {
        let prefix = TrackerTypeField.headerPrefix
        let name = prefix + key
        let text = TrackerFormat.singleLine(value ?? "")
        guard !text.isEmpty else {
            header.removeAll { $0.key == name }
            return
        }
        if let first = header.firstIndex(where: { $0.key == name }) {
            header[first].value = text
            header = header.enumerated().compactMap { $0.offset == first || $0.element.key != name ? $0.element : nil }
        } else {
            let after = header.lastIndex { $0.key.hasPrefix(prefix) }.map { $0 + 1 } ?? header.endIndex
            header.insert(TrackerHeaderField(key: name, value: text), at: after)
        }
    }

    /// The task's type, from the header's `type`; nil when there is none or
    /// the value is off the key rule (`TrackerTypeKey`). Such a value stays
    /// in the header as written.
    var taskType: TrackerTaskType? { nonEmpty("type").flatMap(TrackerTaskType.init(rawValue:)) }

    /// The current stage's key, from the header's `stage`.
    var stage: String? { nonEmpty("stage") }

    /// The keys of the stages the task entered in this cycle, in the order
    /// written.
    var entered: [String] { keys("entered") }

    /// The keys of the stages skipped; the reason is in the feed.
    var skipped: [String] { keys("skipped") }

    /// The keys of the trial-like gates the owner accepted on the task's
    /// path, which a session may pass over again (task 188).
    var cleared: [String] { keys("cleared") }

    /// The gate the owner accepted since the task last came to it.
    var accepted: String? { nonEmpty("accepted") }

    /// The session the desk told of the owner's acceptance of a task's last
    /// stage: its holder, or the epic's lead with the holder gone. A second
    /// Accept is stale while it lives.
    var heard: String? { nonEmpty("heard") }

    /// The root process of `heard`, as `sessionProcess` is of `session`.
    var heardProcess: ProcessIdentity? { nonEmpty("heard_process").flatMap(ProcessIdentity.init(written:)) }

    /// The number of the release a task is in, from the header's `release`;
    /// nil when it has none or the value is no positive number.
    var release: Int? { nonEmpty("release").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } }

    /// Every release a task is in (task 420): `release`, then the header's
    /// `also_in`, in the order the task went into them, each once; a value
    /// that is no positive number is passed over, as in `waits`.
    var releases: [Int] {
        var seen: Set<Int> = []
        let also = keys("also_in").compactMap { Int($0) }
        return ((release.map { [$0] } ?? []) + also).filter { $0 > 0 && seen.insert($0).inserted }
    }

    /// The releases after the first (`releases.dropFirst()`), the header's
    /// `also_in` as it is to be written.
    var alsoIn: [Int] { Array(releases.dropFirst()) }

    /// Puts the task into [numbers], in that order, each once: the first
    /// in `release`, the others in `also_in`; none takes both keys away. A
    /// task in one release is written as before task 420.
    mutating func setReleases(_ numbers: [Int]) {
        var seen: Set<Int> = []
        let list = numbers.filter { $0 > 0 && seen.insert($0).inserted }
        if let first = list.first {
            set("release", String(first))
        } else {
            header.removeAll { $0.key == "release" }
        }
        setKeys("also_in", list.dropFirst().map(String.init))
    }

    /// Whether a release is the next one: the header's `next` is `true`.
    var next: Bool { nonEmpty("next") == "true" }

    /// The number of the release a task was found in, from the header's
    /// `found_in`; nil when it has none or the value is no positive number.
    var foundIn: Int? { nonEmpty("found_in").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil } }

    /// The gate an epic or a release waits at.
    var atGate: String? { nonEmpty("at_gate") }

    /// The tasks a waiting task waits on still (the header's `waits`), in
    /// the order written, each once; a value that is no positive number is
    /// passed over (task 135).
    var waits: [Int] {
        var seen: Set<Int> = []
        return keys("waits").compactMap { Int($0) }.filter { $0 > 0 && seen.insert($0).inserted }
    }

    /// Names `numbers` in `waits`; none takes the key away.
    mutating func setWaits(_ numbers: [Int]) {
        setKeys("waits", numbers.map(String.init))
        if numbers.isEmpty { header.removeAll { $0.key == "waits_at" } }
    }

    /// Where the task was last set to wait on others, and when: the place of
    /// that note in the feed and its time. The owner's acceptance counts only
    /// after it (task 668). The header's `waited`, `12 2027-01-02 13:26:35
    /// +05:00`, how many entries the feed had with the note, outlives the
    /// wait, and a deleted note moves it; a task of an earlier build has the
    /// note alone.
    var waited: (place: Int, at: String)? {
        let noted = entries.lastIndex { $0.author == "note" && $0.text.hasPrefix(TrackerDesk.waitsNote) }
            .map { (place: $0, at: entries[$0].at) }
        let parts = (nonEmpty("waited") ?? "").split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let count = Int(parts[0]), count >= 0, count <= entries.count else { return noted }
        if let noted, noted.place > count - 1 { return noted }
        return (count - 1, parts[1])
    }

    /// Keeps in the header that the task was set to wait at [at], by the
    /// note at [place] of its feed.
    mutating func setWaited(place: Int, at: String) { set("waited", "\(place + 1) \(at)") }

    /// When the task's wait ended by itself with no epic's lead to tell
    /// (the header's `woke`): the owner hears of it in the panel until a
    /// session takes the task or the owner looks at it (task 135).
    var woke: String? { nonEmpty("woke") }

    /// The state of each of the item's offers to the owner (the header's
    /// `offers`, `1=open,2=task`, task 167), by the offer's number. A state
    /// this build does not know reads as `open`: an offer is better asked
    /// about twice than lost. A pair that is no pair, or whose number is no
    /// positive number, is passed over.
    var offers: [Int: TrackerOfferState] {
        var states: [Int: TrackerOfferState] = [:]
        for pair in (nonEmpty("offers") ?? "").split(separator: ",") {
            let sides = pair.split(separator: "=", omittingEmptySubsequences: false)
            guard sides.count == 2, let number = Int(sides[0].trimmingCharacters(in: .whitespaces)),
                  number > 0
            else { continue }
            states[number] = TrackerOfferState(rawValue: sides[1].trimmingCharacters(in: .whitespaces)) ?? .open
        }
        return states
    }

    /// The numbers of the findings still waiting for the owner's decision, in
    /// order, its questions apart (`openQuestions`): what keeps the item from closing (`tracker_offers_open`).
    var openOffers: [Int] { offers.filter { $0.value == .open }.keys.sorted() }

    /// Names `states` in `offers`; none takes the key away.
    mutating func setOffers(_ states: [Int: TrackerOfferState]) {
        if states.isEmpty {
            header.removeAll { $0.key == "offers" }
        } else {
            set("offers", states.keys.sorted().map { "\($0)=\(states[$0]!.rawValue)" }.joined(separator: ","))
        }
    }

    /// Whether the header carries the `workflow` mark: the item was made, or
    /// moved to a stage, when stages existed. Without it the item lives by
    /// the rules from before them.
    var workflowMark: Bool { nonEmpty("workflow") != nil }

    /// How many times the item has begun to wait for the owner (the header's
    /// `wait`); only grows. 0 when the key is missing or not a number; a
    /// count beyond `longestWait` is held there, so one more cannot overflow.
    var wait: Int {
        nonEmpty("wait").flatMap { Int($0) }.map { min(max(0, $0), Self.longestWait) } ?? 0
    }

    /// The highest `wait` read.
    static let longestWait = 1 << 40

    /// How many events the item has given the sessions (the header's
    /// `events`); only grows, and numbers them: an event's id is the item's
    /// number and this count, never given twice, as the length of a feed an
    /// entry left would be. 0 when the key is missing or not a number; held
    /// at `longestWait` as `wait` is.
    var events: Int {
        nonEmpty("events").flatMap { Int($0) }.map { min(max(0, $0), Self.longestWait) } ?? 0
    }

    /// The number of the wait the item is in (`wait`), while it waits: a task
    /// in review, one at work stopped at a stage's limit (its time ran out,
    /// task 72), an epic or release at a gate; nil otherwise. A press of the
    /// owner's names the wait it saw by this number.
    var waitSince: Int? { status == .review || atGate != nil || (status == .working && over != nil) ? wait : nil }

    /// The keys a header value lists, split at commas, trimmed, empty ones
    /// dropped.
    func keys(_ key: String) -> [String] {
        (nonEmpty(key) ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Sets the list `key` to `list` joined with `, `; an empty list takes
    /// the key away.
    mutating func setKeys(_ key: String, _ list: [String]) {
        if list.isEmpty {
            header.removeAll { $0.key == key }
        } else {
            set(key, list.joined(separator: ", "))
        }
    }

    /// The names of the files sessions put into the task's folder, in the
    /// order they were put.
    var agentFiles: [String] {
        (nonEmpty("agent_files") ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The entries, by their place in the feed, the owner changed after a
    /// session read them, until a session reads the task again: «агент
    /// должен узнавать о том, что сообщение было отредактировано» (the
    /// owner's word of 2026-11-20). In order, each once, every one in the
    /// feed; a value that is no place is passed over.
    var edited: [Int] {
        places("edited")
    }

    /// Names `places` in `edited`; none takes the key away.
    mutating func setEdited(_ places: [Int]) {
        setPlaces("edited", places)
    }

    /// Whom the owner's entries naming no task were said to, by their place
    /// in the feed: the task the words were the owner's word on when they
    /// were written, 0 for none. A comment on a task is said to it; a
    /// comment on an epic, or words in a session's console, to the one task
    /// on review they could approve, and to none when there were more
    /// (task 63). Words naming no task approve only the task they were said
    /// to, whatever is on review later. `3=12,5=0`; a pair whose place is no
    /// entry, or that is no pair, is passed over.
    var addressed: [Int: Int] { pairs("addressed") }

    /// The owner's entries that hold their comments on the changes, by their
    /// place in the feed: the number of the packet of each (task 382).
    /// Written as `addressed` is.
    var packets: [Int: Int] { pairs("packets") }

    /// Names `pairs` in `packets`; none takes the key away.
    mutating func setPackets(_ pairs: [Int: Int]) { setPairs("packets", pairs) }

    /// Whether the entry at [place] holds the owner's comments on the
    /// changes. It is the owner's word, and the session answers it; but it
    /// accepts no stage, lets no task go on and is quoted for no decision,
    /// whatever stands in it: it is about lines of code.
    func isPacket(_ place: Int) -> Bool {
        nonEmpty("packets") != nil && packets[place] != nil
    }

    private func pairs(_ key: String) -> [Int: Int] {
        var pairs: [Int: Int] = [:]
        for pair in (nonEmpty(key) ?? "").split(separator: ",") {
            let sides = pair.split(separator: "=", omittingEmptySubsequences: false)
            guard sides.count == 2,
                  let place = Int(sides[0].trimmingCharacters(in: .whitespaces)),
                  let value = Int(sides[1].trimmingCharacters(in: .whitespaces)),
                  place >= 0, place < entries.count, value >= 0
            else { continue }
            pairs[place] = value
        }
        return pairs
    }

    /// The owner's entries, by their place in the feed, written as comments
    /// in this task's own feed in the window, not typed into a session's
    /// console: said to the task whole, though a line names another task, a
    /// number in them being a reference (task 156). In order, each once; a
    /// value that is no place is passed over. An entry written before the
    /// key is not named, and reads as console words do.
    var commented: [Int] {
        places("commented")
    }

    /// Names `places` in `commented`; none takes the key away.
    mutating func setCommented(_ places: [Int]) {
        setPlaces("commented", places)
    }

    /// The entries, by their place in the feed, another session wrote: not
    /// the one at work on the item then — its holder, or the lead of the
    /// epic it was, or of the epic of a task nobody living held (task
    /// 252). In order, each once; a value that is no place is passed over.
    /// An entry written before the key is not named: its writer's own.
    var foreign: [Int] {
        places("foreign")
    }

    /// Names `places` in `foreign`; none takes the key away.
    mutating func setForeign(_ places: [Int]) {
        setPlaces("foreign", places)
    }

    /// The owner's words typed into a session's console, or sent to it from
    /// the feed and answered there, by their place: the feed keeps them for
    /// what the tracker decides by them, and shows them only when asked
    /// (task 447, the owner's word of 2026-12-23: «я хочу, чтобы лента стала
    /// историей»). In order, each once; a value that is no place is passed
    /// over. An entry written before the key is not named, and is shown.
    var typed: [Int] { places("typed") }

    /// Names `places` in `typed`; none takes the key away.
    mutating func setTyped(_ places: [Int]) {
        setPlaces("typed", places)
    }

    /// The owner's comments sent to the live session at work on the item,
    /// which it has not answered there yet (task 447): shown until it does,
    /// then `typed`. One in both is `typed`.
    var sent: [Int] {
        let typed = Set(self.typed)
        return places("sent").filter { !typed.contains($0) }
    }

    /// Names `places` in `sent`; none takes the key away.
    mutating func setSent(_ places: [Int]) {
        setPlaces("sent", places)
    }

    /// Those of `sent` that the session they were sent to has read as they
    /// stand: `read` is anyone's reading, and a change of the owner's after
    /// it asks another (task 447). Its entry answers these alone.
    var seen: [Int] {
        let sent = Set(self.sent)
        return places("seen").filter(sent.contains)
    }

    /// Names `places` in `seen`; none takes the key away.
    mutating func setSeen(_ places: [Int]) {
        setPlaces("seen", places)
    }

    /// The entries at `places` of `sent` are answered: the feed shows them
    /// no more.
    mutating func answer(_ places: [Int]) {
        let answered = Set(places).intersection(sent)
        guard !answered.isEmpty else { return }
        let (left, unread) = (sent, seen)
        setTyped(typed + answered)
        setSent(left.filter { !answered.contains($0) })
        setSeen(unread.filter { !answered.contains($0) })
    }

    /// The entries at `places` of `sent` want no answer any more and stay in
    /// the feed: the comments of a packet are answered one by one, and it
    /// keeps them (task 382).
    mutating func settle(_ places: [Int]) {
        let settled = Set(places)
        let (left, read) = (sent, seen)
        guard left.contains(where: settled.contains) else { return }
        setSent(left.filter { !settled.contains($0) })
        setSeen(read.filter { !settled.contains($0) })
    }

    /// The session the comments were sent to is at work on the item no more:
    /// those it did not answer are comments like any other.
    mutating func unsend() {
        header.removeAll { ["sent", "seen"].contains($0.key) }
    }

    /// The places the header's `key` names, in order, each once, every one
    /// in the feed.
    private func places(_ key: String) -> [Int] {
        let places = (nonEmpty(key) ?? "").split(separator: ",").compactMap {
            Int($0.trimmingCharacters(in: .whitespaces))
        }
        return Array(Set(places.filter { $0 >= 0 && $0 < entries.count })).sorted()
    }

    /// Names `pairs` in `addressed`; none takes the key away.
    mutating func setAddressed(_ pairs: [Int: Int]) { setPairs("addressed", pairs) }

    private mutating func setPairs(_ key: String, _ pairs: [Int: Int]) {
        if pairs.isEmpty {
            header.removeAll { $0.key == key }
        } else {
            set(key, pairs.keys.sorted().map { "\($0)=\(pairs[$0]!)" }.joined(separator: ","))
        }
    }

    private mutating func setPlaces(_ key: String, _ places: [Int]) {
        let list = Array(Set(places)).sorted()
        if list.isEmpty {
            header.removeAll { $0.key == key }
        } else {
            set(key, list.map(String.init).joined(separator: ","))
        }
    }

    /// Drops the owner's acceptance: `accepted`, and with it the stage they
    /// let pass (`acceptedSkip`) and `heard`, the session told of it.
    mutating func dropAcceptance() {
        header.removeAll {
            ["accepted", "accepted_skips", "heard", "heard_process", "advice", "advice_reason"].contains($0.key)
        }
    }

    /// What the session that handed the item over advises the owner to
    /// press, and why (the header's `advice` and `advice_reason`, task
    /// 267): it belongs to the wait it was handed over in, and goes with
    /// its acceptance. Nil for none, and for a value no window knows.
    var advice: TrackerStageAdvice? {
        get {
            guard let choice = nonEmpty("advice").flatMap(TrackerStageAdvice.Choice.init(rawValue:)),
                  let reason = nonEmpty("advice_reason")
            else { return nil }
            return TrackerStageAdvice(choice: choice, reason: reason)
        }
        set {
            header.removeAll { ["advice", "advice_reason"].contains($0.key) }
            if let newValue {
                set("advice", newValue.choice.rawValue)
                set("advice_reason", newValue.reason)
            }
        }
    }

    /// The stages after the accepted one that the owner let the session pass
    /// over with the acceptance (the header's `accepted_skips`): the one of
    /// their press (task 267), or those their accepting words named, kept
    /// with the acceptance through a stop (task 231).
    var acceptedSkips: [String] {
        get { keys("accepted_skips") }
        set {
            if newValue.isEmpty {
                header.removeAll { $0.key == "accepted_skips" }
            } else {
                set("accepted_skips", newValue.joined(separator: ","))
            }
        }
    }

    /// Sets a key, keeping the order of the others; a new key goes last. `nil`
    /// leaves the value empty.
    mutating func set(_ key: String, _ value: String?) {
        let text = TrackerFormat.singleLine(value ?? "")
        if let index = header.firstIndex(where: { $0.key == key }) {
            header[index].value = text
        } else {
            header.append(TrackerHeaderField(key: key, value: text))
        }
    }
}

enum TrackerFormat {
    /// The value of the header's `workflow` key: the generation of the rules.
    static let workflowMark = "1"

    /// The longest tag, in characters.
    static let tagLength = 40

    /// The most tags a task has.
    static let tagCount = 20

    /// [text] as a list of tags: split at commas, each put on one line,
    /// trimmed, its leading `#` dropped (the window writes one before every
    /// tag), composed (NFC: an `é` typed as `e` and its accent is the `é`
    /// another task carries, and the window compares them as written) and
    /// cut to `tagLength` characters; empty ones dropped, and each tag once,
    /// whatever its case, as first written; no more than `tagCount`. The
    /// helper alone makes the list: the window sends what was typed.
    static func tags(_ text: String) -> [String] {
        tags(text.split(separator: ",").map(String.init))
    }

    /// [list] made a list of tags as `tags(_:)` makes one of text; a comma
    /// inside a tag parts it.
    static func tags(_ list: [String]) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for part in list.flatMap({ $0.split(separator: ",") }) {
            var tag = Substring(
                singleLine(String(part)).trimmingCharacters(in: .whitespacesAndNewlines))
            while tag.first == "#" {
                tag = tag.dropFirst().drop(while: \.isWhitespace)
            }
            let cut = String(tag).precomposedStringWithCanonicalMapping.prefix(tagLength)
            let done = String(cut).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !done.isEmpty, seen.insert(done.lowercased()).inserted else { continue }
            out.append(done)
            if out.count == tagCount { break }
        }
        return out
    }

    /// An entry's time as a heading writes it: the minute alone (before
    /// task 163), with its offset (task 163), or with its seconds and offset
    /// (task 164); seconds come with the offset only.
    static let timeText = #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}(?:(?::\d{2})? [+-]\d{2}:\d{2})?"#

    private static let headingPattern = try! NSRegularExpression(pattern: "^## (" + timeText + ") · (.+)$")

    static func parse(_ text: String) -> TrackerDocument {
        let lines = splitLines(text)
        let broken = TrackerDocument(header: [], headerBroken: true, body: text, entries: [])
        guard let first = lines.first, bare(first) == "---",
            let close = lines.dropFirst().firstIndex(where: { bare($0) == "---" })
        else { return broken }

        var header: [TrackerHeaderField] = []
        for line in lines[1..<close] {
            let content = bare(line)
            guard let colon = content.firstIndex(of: ":") else { return broken }
            let value = content[content.index(after: colon)...]
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            header.append(
                TrackerHeaderField(key: String(content[..<colon]), value: trimmed))
        }

        // Segments: the body, then one per entry heading.
        var bodyLines: [String] = []
        var heads: [(at: String, author: String)] = []
        var segments: [[String]] = []
        for line in lines[(close + 1)...] {
            if let head = heading(bare(line)) {
                heads.append(head)
                segments.append([])
            } else if segments.isEmpty {
                bodyLines.append(line)
            } else {
                segments[segments.count - 1].append(line)
            }
        }
        if !heads.isEmpty { dropTrailingBlank(&bodyLines) }
        var entries: [TrackerEntry] = []
        for (index, head) in heads.enumerated() {
            var segment = segments[index]
            if index < heads.count - 1 { dropTrailingBlank(&segment) }
            entries.append(
                TrackerEntry(at: head.at, author: head.author, text: segment.joined()))
        }
        return TrackerDocument(
            header: header, headerBroken: false, body: bodyLines.joined(), entries: entries)
    }

    /// A canonical serialization: LF endings, one blank line before each entry
    /// heading. It is not byte-preserving for a file laid out otherwise; to
    /// change a file in place use `replacingHeader(in:with:)` or `appending`.
    static func render(_ doc: TrackerDocument) -> String {
        if doc.headerBroken { return doc.body }
        var out = headerBlock(doc.header, eol: "\n") + doc.body
        for entry in doc.entries {
            if !out.isEmpty { out += "\n" }
            out += headingLine(at: entry.at, author: entry.author) + "\n" + entry.text
        }
        return out
    }

    /// The source text with its header block (`---` to `---`) rewritten from
    /// `doc.header` in the text's own line ending; every byte after the block
    /// is untouched. A text without a (closed) header gets one prepended.
    static func replacingHeader(in text: String, with doc: TrackerDocument) -> String {
        let eol = lineEnding(of: text)
        let block = headerBlock(doc.header, eol: eol)
        let lines = splitLines(text)
        if let first = lines.first, bare(first) == "---",
            let close = lines.dropFirst().firstIndex(where: { bare($0) == "---" })
        {
            var rest = lines[(close + 1)...].joined()
            if lines[close].unicodeScalars.last != "\n", !rest.isEmpty { rest = eol + rest }
            return block + rest
        }
        return block + text
    }

    private static func headerBlock(_ header: [TrackerHeaderField], eol: String) -> String {
        var out = "---" + eol
        for field in header {
            let value = singleLine(field.value)
            out += (value.isEmpty ? "\(field.key):" : "\(field.key): \(value)") + eol
        }
        return out + "---" + eol
    }

    private static func lineEnding(of text: String) -> String {
        text.contains("\r\n") ? "\r\n" : "\n"
    }

    private static func headingLine(at: String, author: String) -> String {
        "## \(at) · \(singleLine(author))"
    }

    static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    /// `## YYYY-MM-DD HH:MM:SS ±HH:MM · author` in the given zone.
    static func entryHeading(at: Date, author: String, zone: TimeZone) -> String {
        headingLine(at: entryTime(at, zone: zone), author: author)
    }

    /// The `YYYY-MM-DD HH:MM:SS ±HH:MM` of an entry heading: the second in
    /// [zone] and the zone's offset from UTC then. The moment it names is
    /// known whatever zone reads it, through a change of clocks too (task
    /// 163), and two feeds' entries of one minute are told apart by their
    /// seconds (task 164). A feed from before has the minute, with its
    /// offset or alone.
    static func entryTime(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        return formatter.string(from: date)
    }

    /// [date] to the millisecond, for the header's moments a session's
    /// words are read against: `plan_moved_at` (tasks 187 and 665) and
    /// `waits_at` (task 668).
    static func preciseStamp(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"
        return formatter.string(from: date)
    }

    /// The moment a [preciseStamp] names, nil for another text.
    static func preciseDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    /// The moment an entry's [entryTime] names, nil for another text.
    static func entryDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    /// The moment an entry's time names: by its offset, or in [zone] for one
    /// written without (before task 163). Nil for a day no calendar has
    /// (February 31 is no March 3), or an offset past 18 hours.
    static func moment(_ at: String, zone: TimeZone) -> Date? {
        guard let parts = timeParts(at) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        if let offset = parts.offset {
            guard let fixed = TimeZone(secondsFromGMT: offset) else { return nil }
            calendar.timeZone = fixed
        }
        let second = parts.second ?? 0
        let asked = DateComponents(
            year: parts.year, month: parts.month, day: parts.day, hour: parts.hour, minute: parts.minute,
            second: second)
        guard let date = calendar.date(from: asked) else { return nil }
        // An hour a clock change skips comes out shifted in [zone]: only a
        // fixed offset is held to its hour.
        let got = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard got.year == parts.year, got.month == parts.month, got.day == parts.day,
            got.minute == parts.minute, got.second == second, parts.offset == nil || got.hour == parts.hour
        else { return nil }
        return date
    }

    /// Whether [at] is an entry's time as a feed writes one: the minute
    /// alone, with its offset or with its seconds and offset, a moment that
    /// exists, spelled as [entryTime] spells it.
    static func isEntryTime(_ at: String) -> Bool {
        guard let parts = timeParts(at) else { return false }
        let zone = TimeZone(secondsFromGMT: parts.offset ?? 0)!
        guard let date = moment(at, zone: zone) else { return false }
        let spelled = entryTime(date, zone: zone)
        let minute = String(spelled.prefix(16))
        // `-00:00` is the zero offset too, as the feed reads it (review of
        // task 163, finding 8).
        let asSpelled = at.hasSuffix(" -00:00") ? String(at.dropLast(6)) + "+00:00" : at
        if parts.offset == nil { return minute == at }
        return (parts.second == nil ? minute + spelled.dropFirst(19) : spelled) == asSpelled
    }

    /// Whether an entry's time says its offset: one written since task 163.
    static func hasOffset(_ at: String) -> Bool { timeParts(at)?.offset != nil }

    /// The moments an entry's time [at] may name: its second, or the whole
    /// minute of one written without seconds (before task 164). Nil as for
    /// [moment].
    static func span(_ at: String, zone: TimeZone) -> Range<Date>? {
        guard let parts = timeParts(at), let start = moment(at, zone: zone) else { return nil }
        return start..<start.addingTimeInterval(parts.second == nil ? 60 : 1)
    }

    /// The numbers of an entry's time, its seconds when it has them and its
    /// offset in seconds east of UTC when it has one; nil for another form
    /// or an offset past 18 hours.
    private static func timeParts(
        _ at: String
    ) -> (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int?, offset: Int?)? {
        let range = NSRange(at.startIndex..., in: at)
        guard let match = timePattern.firstMatch(in: at, range: range) else { return nil }
        func number(_ n: Int) -> Int? { Range(match.range(at: n), in: at).flatMap { Int(at[$0]) } }
        guard let year = number(1), let month = number(2), let day = number(3), let hour = number(4),
            let minute = number(5)
        else { return nil }
        var offset: Int?
        if let sign = Range(match.range(at: 7), in: at).map({ at[$0] }), let hours = number(8),
            let minutes = number(9)
        {
            let seconds = (hours * 60 + minutes) * 60
            guard minutes < 60, seconds <= 18 * 3600 else { return nil }
            offset = sign == "-" ? -seconds : seconds
        }
        return (year, month, day, hour, minute, number(6), offset)
    }

    /// ASCII digits alone: `\d` takes others, `٥٣`, that `Int` does not
    /// read (review of task 164, finding 6).
    private static let timePattern = try! NSRegularExpression(
        pattern: #"^([0-9]{4})-([0-9]{2})-([0-9]{2}) ([0-9]{2}):([0-9]{2})(?:(?::([0-9]{2}))? ([+-])([0-9]{2}):([0-9]{2}))?$"#)

    /// The source text with the entry added at its end. The text is not parsed
    /// and rendered again, so bytes nobody changed stay as they were; the line
    /// ending of the file (LF or CRLF) is kept.
    static func appending(_ entry: TrackerEntry, to text: String) -> String {
        let eol = lineEnding(of: text)
        var out = text
        if !out.isEmpty {
            if out.unicodeScalars.last != "\n" { out += eol }
            if let last = splitLines(out).last, !bare(last).isEmpty { out += eol }
        }
        out += headingLine(at: entry.at, author: entry.author) + eol
        out += plainText(entry.text).replacingOccurrences(of: "\n", with: eol)
        return out
    }

    /// User text made fit to sit in a task file: LF endings, a final line
    /// break unless it is empty, and a leading space before any line that would
    /// read as an entry heading, so user text cannot start a phantom entry.
    static func plainText(_ text: String) -> String {
        var body = text.replacingOccurrences(of: "\r\n", with: "\n")
        if !body.isEmpty, !body.hasSuffix("\n") { body += "\n" }
        return body.scalarComponents(separatedBy: "\n").map { line in
            heading(bare(line)) != nil ? " " + line : line
        }.joined(separator: "\n")
    }

    /// The source text with its request (the lines between the header and the
    /// first entry heading) replaced by `body`, in the text's own line ending.
    /// The header and the feed keep every byte; a blank line stays between the
    /// request and the feed. Nil when the header is missing or not closed.
    static func replacingBody(in text: String, with body: String) -> String? {
        let eol = lineEnding(of: text)
        let lines = splitLines(text)
        guard let first = lines.first, bare(first) == "---",
            let close = lines.dropFirst().firstIndex(where: { bare($0) == "---" })
        else { return nil }
        var head = lines[...close].joined()
        if lines[close].unicodeScalars.last != "\n" { head += eol }
        let feedStart =
            lines[(close + 1)...].firstIndex { heading(bare($0)) != nil } ?? lines.count
        let feed = lines[feedStart...].joined()
        var request = plainText(body).replacingOccurrences(of: "\n", with: eol)
        if !request.isEmpty, !feed.isEmpty { request += eol }
        return head + request + feed
    }

    /// The source text without entry `index` of its feed: its heading and
    /// every line up to the next heading, and, for the last, the blank lines
    /// that parted it from what stands before. Every other byte stays. Nil
    /// when the header is missing or not closed, or there is no such entry.
    static func removingEntry(_ index: Int, from text: String) -> String? {
        let lines = splitLines(text)
        guard let first = lines.first, bare(first) == "---",
            let close = lines.dropFirst().firstIndex(where: { bare($0) == "---" })
        else { return nil }
        let heads = lines.indices.filter { $0 > close && heading(bare(lines[$0])) != nil }
        guard index >= 0, index < heads.count else { return nil }
        var start = heads[index]
        let end = index + 1 < heads.count ? heads[index + 1] : lines.count
        if end == lines.count {
            while start > close + 1, bare(lines[start - 1]).isEmpty { start -= 1 }
        }
        var out = lines
        out.removeSubrange(start..<end)
        return out.joined()
    }

    /// The source text with the words of entry `index` replaced by `text`
    /// (made plain, in the text's own line ending); its heading and the
    /// blank lines that part it from the next stay, as does every other
    /// byte. Nil as `removingEntry` is.
    static func replacingEntry(_ index: Int, with text: String, in source: String) -> String? {
        let eol = lineEnding(of: source)
        let lines = splitLines(source)
        guard let first = lines.first, bare(first) == "---",
            let close = lines.dropFirst().firstIndex(where: { bare($0) == "---" })
        else { return nil }
        let heads = lines.indices.filter { $0 > close && heading(bare(lines[$0])) != nil }
        guard index >= 0, index < heads.count else { return nil }
        let head = heads[index]
        var end = index + 1 < heads.count ? heads[index + 1] : lines.count
        if index + 1 < heads.count {
            while end > head + 1, bare(lines[end - 1]).isEmpty { end -= 1 }
        }
        let words = plainText(text).replacingOccurrences(of: "\n", with: eol)
        var out = Array(lines)
        if out[head].unicodeScalars.last != "\n", !words.isEmpty { out[head] += eol }
        out.replaceSubrange((head + 1)..<end, with: words.isEmpty ? [] : [words])
        return out.joined()
    }

    /// A reply's quote: its head, the `>` lines after it and the blank line
    /// after them, as `quoting` writes it; and the words after. Lines of `>`
    /// without the head are a quote the owner put into their words (task
    /// 646), a part of them: the window gives them to an edit, and kept here
    /// too they would stand twice.
    static func splitQuote(_ text: String) -> (quote: String, rest: String) {
        let lines = text.scalarComponents(separatedBy: "\n")
        let head = lines[0].replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        guard head.range(of: quoteHeadPattern, options: .regularExpression) != nil else { return ("", text) }
        var count = 1 + lines.dropFirst().prefix { $0.hasPrefix(">") }.count
        if count < lines.count, lines[count].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            count += 1
        }
        return (
            lines[..<count].joined(separator: "\n") + "\n",
            lines[count...].joined(separator: "\n")
        )
    }

    /// The head of a reply's quote: `> at · author`, or `> request`.
    private static let quoteHeadPattern = "^> (" + timeText + " · .+|request)$"

    /// [text] without its lines of a quote, those that start with `>`, but
    /// in a block of code, where `>` is the code's. Line by line, as the
    /// owner's words are read: what stands right under a quote is theirs,
    /// though Markdown draws it on in the quote.
    static func withoutQuotes(_ text: String) -> String {
        var code = TrackerAcceptance.FencedCode()
        return text.scalarComponents(separatedBy: "\n").filter { line in
            if !code.inside, line.range(of: "^ {0,3}>", options: .regularExpression) != nil { return false }
            _ = code.takes(line)
            return true
        }.joined(separator: "\n")
    }

    /// The pictures a comment shows: `![](img-N.ext)` links, by name.
    static func pictures(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return picturePattern.matches(in: text, range: range).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// `text` without its picture links: lines they leave empty go, at most
    /// one blank line stays between others, none at either end.
    static func withoutPictures(_ text: String, only names: Set<String>? = nil) -> String {
        var out = text
        for match in picturePattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .reversed()
        {
            guard let whole = Range(match.range, in: text),
                let name = Range(match.range(at: 1), in: text)
            else { continue }
            if let names, !names.contains(String(text[name])) { continue }
            out.replaceSubrange(whole, with: "")
        }
        var lines: [String] = []
        for line in out.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n") {
            let blank = line.trimmingCharacters(in: .whitespaces).isEmpty
            if blank, lines.last.map({ $0.isEmpty }) ?? true { continue }
            lines.append(blank ? "" : line)
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// What a reply to `entry` starts with: `> at · author`, then up to three
    /// lines of its words, «(picture)» when it has none but pictures. Its own
    /// words, not those it quotes, unless it has no others.
    static func quoting(_ entry: TrackerEntry) -> String {
        let said = withoutPictures(splitQuote(entry.text).rest)
        let own = withoutQuotes(said).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = own.isEmpty ? said : own
        var lines = Array(words.scalarComponents(separatedBy: "\n").prefix(3))
        var room = 300
        lines = lines.compactMap { line in
            guard room > 0 else { return nil }
            let cut = String(line.prefix(room))
            room -= cut.count
            return cut
        }
        if words.isEmpty { lines = pictures(in: entry.text).isEmpty ? [] : ["(picture)"] }
        let quoted = lines.map { $0.isEmpty ? ">" : "> " + $0 }
        return (["> \(entry.at) · \(entry.author)"] + quoted).joined(separator: "\n") + "\n\n"
    }

    private static let picturePattern = try! NSRegularExpression(
        pattern: #"!\[\]\((img-\d+\.[A-Za-z0-9]+)\)"#)

    // MARK: Lines

    /// Lines with their terminators kept; split on "\n" only, so a "\r" stays
    /// at the end of its line.
    private static func splitLines(_ text: String) -> [String] {
        var parts = text.scalarComponents(separatedBy: "\n")
        let hasFinalNewline = parts.last == ""
        if hasFinalNewline { parts.removeLast() }
        let lastIndex = parts.count - 1
        return parts.enumerated().map { index, part in
            index == lastIndex && !hasFinalNewline ? part : part + "\n"
        }
    }

    private static func bare(_ line: String) -> String {
        // Scalars, not Characters: "\r\n" is a single Character.
        var scalars = Substring(line).unicodeScalars
        if scalars.last == "\n" { scalars.removeLast() }
        if scalars.last == "\r" { scalars.removeLast() }
        return String(scalars)
    }

    private static func heading(_ line: String) -> (at: String, author: String)? {
        let range = NSRange(line.startIndex..., in: line)
        guard let match = headingPattern.firstMatch(in: line, range: range),
            let at = Range(match.range(at: 1), in: line),
            let author = Range(match.range(at: 2), in: line)
        else { return nil }
        return (String(line[at]), String(line[author]))
    }

    private static func dropTrailingBlank(_ lines: inout [String]) {
        if let last = lines.last, bare(last).isEmpty { lines.removeLast() }
    }
}

// MARK: - Offers to the owner (task 167)

extension TrackerFormat {
    /// The text of a session's offer note: `offer <number> by <by>:
    /// <title>`, `into: <project>` for another project's task, a blank line
    /// and the text. The title and the project are one line each. A `: ` in
    /// the session's name becomes ` - `: the name ends at the first one, and
    /// a name with its own would take a part of the title (codex review of
    /// task 167, P3-1). The session's recommendation is a line of its own
    /// after `into:`, `recommend: <decision>` with `: <reason>` when it
    /// gave one (task 185): `into:` stays the second line, where a reader
    /// from before the recommendation looks for it, and the header is not
    /// touched, since nobody decides a recommendation. What the judge found
    /// is the next line, `verdict: <words>` (task 266), and the finding of a
    /// review it is of the last before the blank one, `finding: <brief>.<n>`
    /// (task 390).
    static func offerNote(
        number: Int, by: String, title: String, text: String, project: String?, advice: TrackerOfferAdvice? = nil,
        verdict: String? = nil, finding: TrackerOfferFinding? = nil
    ) -> String {
        let name = singleLine(by).replacingOccurrences(of: ": ", with: " - ")
        var note = "offer \(number) by \(name): \(singleLine(title).trimmingCharacters(in: .whitespaces))\n"
        if let project { note += "into: \(singleLine(project))\n" }
        if let advice {
            note += "\(recommendPrefix)\(advice.decision.rawValue)"
            let reason = advice.reason.map { singleLine($0).trimmingCharacters(in: .whitespaces) } ?? ""
            note += reason.isEmpty ? "\n" : ": \(reason)\n"
        }
        if let verdict { note += "\(verdictPrefix)\(singleLine(verdict).trimmingCharacters(in: .whitespaces))\n" }
        if let finding { note += "\(findingPrefix)\(finding.written)\n" }
        return note + "\n" + text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static let recommendPrefix = "recommend: "
    private static let verdictPrefix = "verdict: "
    private static let findingPrefix = "finding: "

    /// The recommendation a `recommend:` line names: its decision when the
    /// tracker knows it and it is not `open`, and its reason, the rest after
    /// the first `: `, when not empty. Nil for any other word.
    private static func advice(in line: Substring) -> TrackerOfferAdvice? {
        let word: Substring
        var reason: String?
        if let colon = line.range(of: ": ") {
            word = line[..<colon.lowerBound]
            let rest = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { reason = rest }
        } else {
            word = line
        }
        guard let decision = TrackerOfferState(rawValue: word.trimmingCharacters(in: .whitespaces)),
              TrackerOfferState.decisions.contains(decision)
        else { return nil }
        return TrackerOfferAdvice(decision: decision, reason: reason)
    }

    /// The offer a note of the feed makes, nil for any other entry. The
    /// name is all before the first `: ` after ` by `, as a skip's reason
    /// is read (`skipReason`): a session's name is one line, and a title
    /// often has a colon of its own. A `recommend:` line before the blank
    /// one leaves the text whatever it says; a word the tracker does not
    /// know is no recommendation.
    static func offer(in entry: TrackerEntry) -> TrackerOffer? {
        guard entry.author == "note" else { return nil }
        var lines = entry.text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
        guard let first = lines.first,
              let match = offerPattern.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)),
              let number = Range(match.range(at: 1), in: first).flatMap({ Int(first[$0]) }),
              let by = Range(match.range(at: 2), in: first),
              let title = Range(match.range(at: 3), in: first)
        else { return nil }
        lines.removeFirst()
        var project: String?
        if let line = lines.first, line.hasPrefix("into: ") {
            project = String(line.dropFirst("into: ".count))
            lines.removeFirst()
        }
        var advice: TrackerOfferAdvice?
        if let line = lines.first, line.hasPrefix(recommendPrefix) {
            advice = Self.advice(in: line.dropFirst(recommendPrefix.count))
            lines.removeFirst()
        }
        var verdict: String?
        if let line = lines.first, line.hasPrefix(verdictPrefix) {
            let said = line.dropFirst(verdictPrefix.count).trimmingCharacters(in: .whitespaces)
            if !said.isEmpty { verdict = said }
            lines.removeFirst()
        }
        var finding: TrackerOfferFinding?
        if let line = lines.first, line.hasPrefix(findingPrefix),
            let named = TrackerOfferFinding(written: line.dropFirst(findingPrefix.count))
        {
            finding = named
            lines.removeFirst()
        }
        return TrackerOffer(
            number: number, title: String(first[title]),
            text: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            by: String(first[by]), project: project, advice: advice, verdict: verdict,
            finding: finding)
    }

    /// The item's offers in the order their notes stand in the feed, each
    /// number once, by its first note.
    static func offers(in doc: TrackerDocument) -> [TrackerOffer] {
        var seen: Set<Int> = []
        return doc.entries.compactMap(offer(in:)).filter { seen.insert($0.number).inserted }
    }

    /// The text of the owner's decision note: `task #<task>`, `task #<task>
    /// in <project>` for another project's, `fix it here`, `dropped`.
    static func offerDecisionNote(_ decision: TrackerOfferDecision) -> String {
        let said: String
        switch decision.state {
        case .task:
            said = "task #\(decision.task ?? 0)" + (decision.project.map { " in \(singleLine($0))" } ?? "")
        case .fix: said = "fix it here"
        default: said = "dropped"
        }
        return "offer \(decision.offer) decided by the owner: \(said)"
    }

    /// The note a session's decision on the owner's words leaves beside
    /// the decision (task 204): `offer <number> decided by <name> on the
    /// owner's word: <quote>`, as a done on them says it. It is no decision
    /// note: those are the owner's, `decided by the owner: `, and a name
    /// keeps no `: `.
    static func offerOnWordNote(offer: Int, by name: String, quote: String) -> String {
        "offer \(offer) decided by \(singleLine(name).replacingOccurrences(of: ": ", with: " - ")) "
            + "on the owner's word: \(singleLine(quote))"
    }

    /// The decision a note of the feed says, nil for any other entry.
    static func offerDecision(in entry: TrackerEntry) -> TrackerOfferDecision? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = decisionPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let offer = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
              let said = Range(match.range(at: 2), in: text).map({ String(text[$0]) })
        else { return nil }
        switch said {
        case "fix it here": return TrackerOfferDecision(offer: offer, state: .fix)
        case "dropped": return TrackerOfferDecision(offer: offer, state: .drop)
        default: break
        }
        guard said.hasPrefix("task #") else { return nil }
        let rest = said.dropFirst("task #".count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard let task = Int(digits) else { return nil }
        let tail = rest.dropFirst(digits.count)
        let project = tail.hasPrefix(" in ") ? String(tail.dropFirst(" in ".count)) : nil
        guard tail.isEmpty || project != nil else { return nil }
        return TrackerOfferDecision(offer: offer, state: .task, task: task, project: project)
    }

    private static let offerPattern = try! NSRegularExpression(pattern: #"^offer ([1-9][0-9]{0,8}) by (.+?): (.*)$"#)
    private static let decisionPattern = try! NSRegularExpression(
        pattern: #"^offer ([1-9][0-9]{0,8}) decided by the owner: (.+)$"#)
}

/// A session's advice on the acceptance it hands over (task 267): «Accept»,
/// with one line why. The window stars the press it names, as it stars a
/// question's advised answer. A skip of the stage after is no advice: the
/// session asks it with ask_owner, a judge's verdict with it, as every
/// offer goes (task 266; the judge on the meeting of tasks 266 and 267).
struct TrackerStageAdvice: Equatable, Sendable {
    enum Choice: String, Sendable { case accept }

    let choice: Choice
    let reason: String
}

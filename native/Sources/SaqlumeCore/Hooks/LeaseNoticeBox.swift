#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// Words the helper has for one agent session about a phone lease, kept until
/// that session's next tool call takes them. A box of the same kind in a
/// folder of its own ([summaryFolder]) keeps the reminders of a session's
/// line «Сейчас» (`SessionSummaryBook.staleStep`).
///
/// The helper cannot speak to a session; the session's own hook can. So the
/// helper leaves a file a notice beside its socket, named for the session,
/// and the hook bridge's guard, which runs before each of the session's
/// commands, reads the folder, takes the session's notices and hands their
/// text to the agent as context.
/// See `docs/records/2026-11-06-lease-handover-design.md`, «Как узнаёт
/// сессия».
///
/// Nothing here fails loudly: a notice that cannot be read is a notice that
/// did not come, and the lease's own end still holds.
public struct LeaseNoticeBox: Sendable {
    /// The most taken or read at once: a longer notice is cut, not refused,
    /// and the notices past it wait for the next call.
    static let maximumBytes = 16 * 1024

    let directory: URL

    /// The folder of the lease notices.
    public static let leaseFolder = "lease-notices"

    /// The folder of the notes that a phone waited for is the session's:
    /// apart from the other lease notices, as the guard takes them from the
    /// session itself only. A subagent that read one would leave the session,
    /// which waits for the phone, untold (task 468).
    public static let grantFolder = "grant-notices"

    /// The folder of the notes about a place the session holds for nothing
    /// (task 552): apart for the same reason, as the run is the session's.
    public static let placeFolder = "place-notices"

    /// The box of the owner's answers about a setting the session asked to
    /// change (task 560).
    public static let settingFolder = "setting-notices"

    /// The folder of the reminders of a session's line: apart from the
    /// lease's, as the guard takes them from the session itself only, not
    /// from a subagent of it.
    public static let summaryFolder = "summary-notices"

    /// The folder of what the owner did in the tracker to an item of a
    /// session, which the window did not type into its console: taken, like
    /// the reminders, by the session's own calls only.
    public static let trackerFolder = "tracker-notices"

    /// The folder of the summaries due at the end of a turn
    /// (`SummaryStopGuard`): one notice a session, left at the owner's
    /// message and gone with the session's next suggestions.
    public static let summaryDueFolder = "summary-due"

    /// The folder of what a session owes the tracker's feeds at the end of
    /// its turn (`FeedDue`, task 447): a notice a debt, left as the owner's
    /// words reach the session and gone as it writes.
    public static let feedDueFolder = "feed-due"

    /// The folder of what the owner sent a session about its changes that the
    /// window did not type into its console (task 453): taken by the
    /// session's calls, and by the end of its turn and the owner's message
    /// too. It lives no longer than the changes, and goes to no other id.
    public static let commentFolder = "comment-notices"

    /// The folder of the writing systems of the owner's last messages
    /// (`WritingScript`): one word a session, left at the owner's message and
    /// read, not taken, at the end of each of the session's turns
    /// (`SummaryStopGuard`).
    public static let ownerScriptFolder = "owner-script"

    /// The box beside the helper's socket, in its `run` folder: where the
    /// boxes are when everything lies under one folder (`HelperPlaces(base:)`).
    public init(socketURL: URL, folder: String = leaseFolder) {
        self.init(boxes: socketURL.deletingLastPathComponent(), folder: folder)
    }

    /// The box in the folder of the boxes (`HelperPlaces.boxes`).
    public init(boxes: URL, folder: String = leaseFolder) {
        directory = boxes.appendingPathComponent(folder, isDirectory: true)
    }

    /// The file of one session. The id is the agent's to choose, so it is
    /// hashed rather than trusted as a name. A box of one word a session
    /// ([put], [read]) keeps the word here; the notices [post] leaves have
    /// names of their own after it ([noticeMark]). A helper before
    /// 2026-12-01 kept all of a session's notices here, one paragraph each.
    func file(vendor: AgentVendor, sessionID: String) -> URL {
        let digest = SHA256.hash(data: Data("\(vendor.rawValue)\u{0}\(sessionID)".utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(vendor.rawValue)-\(name)", isDirectory: false)
    }

    /// What follows the name of the session's file in the name of one of its
    /// notices: then the moment it was posted, in nanoseconds of twenty
    /// digits so that names sort as moments do, and a UUID.
    static let noticeMark = ".notice-"

    /// [noticeMark] of a notice for a session of a known process. A bridge
    /// before task 179 knows no process and would take the notice of
    /// another process under the same id: it looks for [noticeMark] only,
    /// and this one it passes by until the helper publishes a new bridge.
    static let processNoticeMark = ".pnotice-"

    /// What follows the UUID of a notice for a session of a known process:
    /// then the process, its pid, start and uid joined by dashes.
    static let processMark = ".p"

    /// The end of the name of a notice for [process]; nothing for none.
    static func mark(_ process: ProcessIdentity?) -> String {
        process.map { processMark + "\($0.pid)-\($0.startTime)-\($0.uid)" } ?? ""
    }

    /// What follows the UUID of a notice that wakes its session, before the
    /// process mark: then the number of the tracker's item it is about, 0
    /// for none known (task 277). The window wakes a session asleep that has
    /// one; the bridge reads the notice as any other, by its words.
    static let wakeMark = ".w"

    /// The item of the waking notice named [name], nil for a notice that
    /// wakes nobody.
    static func wake(ofNotice name: String) -> Int? {
        guard let range = name.range(of: wakeMark, options: .backwards),
              name[..<range.lowerBound].contains(noticeMark) || name[..<range.lowerBound].contains(processNoticeMark)
        else { return nil }
        let digits = name[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
        let rest = name[range.upperBound...].dropFirst(digits.count)
        guard !digits.isEmpty, rest.isEmpty || rest.hasPrefix(processMark) else { return nil }
        return Int(digits)
    }

    /// The moment the notice named [name] was posted, in nanoseconds since
    /// the epoch; 0 for one of an older helper's file.
    static func posted(ofNotice name: String) -> UInt64 {
        UInt64(moment(of: name).prefix { $0.isASCII && $0.isNumber }) ?? 0
    }

    /// The process the notice named [name] is for, nil for one of no known
    /// process.
    static func process(ofNotice name: String) -> ProcessIdentity? {
        guard name.contains(processNoticeMark), let range = name.range(of: processMark, options: .backwards)
        else {
            return nil
        }
        let parts = name[range.upperBound...].split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let pid = Int32(parts[0]), let start = UInt64(parts[1]), let uid = uid_t(parts[2])
        else { return nil }
        return ProcessIdentity(pid: pid, startTime: start, uid: uid)
    }

    /// Leaves `text` for the session, after whatever it has not taken yet;
    /// for its calls from [process] only, while that process runs, when
    /// given: the same id in another process is a conversation `/resume`d
    /// there (task 179).
    ///
    /// A file of its own under a new name: nothing in the box is read or
    /// written over, so posts at once from the helper's threads and takes at
    /// once from the session's calls give every notice once. A post that read
    /// the session's one file and wrote it anew lost a notice another thread
    /// posted meanwhile and brought back what a bridge took in between
    /// (`tool/notice_model`).
    ///
    /// With [wake], the notice wakes the session, asleep, about item [wake]
    /// of a tracker (`wakeMark`, task 277). The name it was left under.
    @discardableResult
    func post(
        _ text: String, vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, wake: Int? = nil
    ) throws -> String {
        try post(
            text, vendor: vendor, sessionID: sessionID, at: clock_gettime_nsec_np(CLOCK_REALTIME), process: process,
            wake: wake)
    }

    @discardableResult
    private func post(
        _ text: String, vendor: AgentVendor, sessionID: String, at moment: UInt64, process: ProcessIdentity? = nil,
        wake: Int? = nil
    ) throws -> String {
        // In parts: Swift 6.1 gives up type-checking the whole as one sum.
        let digits = String(moment)
        let kind: String = process == nil ? Self.noticeMark : Self.processNoticeMark
        let stamp: String = String(repeating: "0", count: max(0, 20 - digits.count)) + digits
        let woken: String = wake.map { Self.wakeMark + String(max(0, $0)) } ?? ""
        let base: String = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        let name = [base, kind, stamp, "-", UUID().uuidString, woken, Self.mark(process)].joined()
        try write(text, as: name)
        return name
    }

    /// The notices waiting for the session that wake it (`wakeMark`): when
    /// each was posted, and the item it is about.
    func wakes(vendor: AgentVendor, sessionID: String) -> [(posted: UInt64, item: Int)] {
        wakingNames(vendor: vendor, sessionID: sessionID).compactMap { name in
            Self.wake(ofNotice: name).map { (Self.posted(ofNotice: name), $0) }
        }
    }

    /// The names of the notices waiting for the session that wake it,
    /// oldest first.
    func wakingNames(vendor: AgentVendor, sessionID: String) -> [String] {
        waiting(vendor: vendor, sessionID: sessionID).map(\.lastPathComponent).filter {
            Self.wake(ofNotice: $0) != nil
        }
    }

    /// What follows the session's file in the name of notice [name]: its
    /// mark, moment, UUID and the rest, which a hand-over to another id
    /// keeps (`handOn`); empty for the session's own file.
    static func tail(ofNotice name: String) -> Substring {
        (name.range(of: noticeMark) ?? name.range(of: processNoticeMark)).map { name[$0.lowerBound...] } ?? ""
    }

    /// Every name in the box, lent notices among them: what a caller looks a
    /// notice up in by its tail.
    func names() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    // MARK: Lent to the window (task 277)

    /// What the name of a notice lent to the window starts with (`lend`):
    /// hidden, so that no session's notices start with it and no bridge
    /// takes it. Then the moment it was lent, in nanoseconds of twenty
    /// digits, the lender, and the name it had in the box: its id.
    static let lentMark = ".lent-"

    /// A notice lent: its id, the name it had in the box, when and by whom
    /// it was lent, and where it lies now.
    struct Lent: Equatable, Sendable {
        let id: String
        let lentAt: UInt64
        let lender: String
        let url: URL
    }

    /// The session's notices lent to the window to type into its console,
    /// oldest first, each moved aside under a lent name (`lentMark`) that
    /// keeps its name in the box as its id: a bridge does not see it, and
    /// it goes for good only when the window says it was typed (`finish`),
    /// or back as it was (`giveBack`, `giveBackLent`). With the item each
    /// waking one is about. Notices past [maximumBytes] wait in the box.
    /// [lender] names the helper that lends, letters and digits only.
    func lend(
        vendor: AgentVendor, sessionID: String, at moment: UInt64, by lender: String
    ) -> [(id: String, text: String, wake: Int?)] {
        var lent: [(id: String, text: String, wake: Int?)] = []
        var left = Self.maximumBytes
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            guard left > 0 else { break }
            let id = url.lastPathComponent
            let aside = lentURL(id, at: moment, by: lender)
            // A bridge that moved it first took it.
            guard rename(url.path, aside.path) == 0 else { continue }
            guard let handle = try? FileHandle(forReadingFrom: aside) else {
                _ = rename(aside.path, url.path)
                continue
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: left) else {
                _ = rename(aside.path, url.path)
                continue
            }
            guard !data.isEmpty else {
                try? FileManager.default.removeItem(at: aside)
                continue
            }
            left -= data.count
            lent.append((id, String(decoding: data, as: UTF8.self), Self.wake(ofNotice: id)))
        }
        return lent
    }

    /// The newest of the session's notices whose words [picks] picks, lent as
    /// `lend` lends them; the older ones it picks are thrown away, as the
    /// newest says the same later. Nil when none is in the box, a bridge that
    /// took it a moment before included (task 468).
    ///
    /// With [process], a notice for another process under the same id stays,
    /// as in `withdraw`.
    func lendNewest(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, at moment: UInt64,
        by lender: String, running: (ProcessIdentity) -> Bool = { _ in true }, where picks: (String) -> Bool
    ) -> (id: String, text: String)? {
        var picked = waiting(vendor: vendor, sessionID: sessionID).compactMap { url in
            words(of: url, named: url.lastPathComponent, for: process, running, picks).map { (url: url, text: $0) }
        }
        guard let newest = picked.popLast() else { return nil }
        for older in picked { remove(named: older.url.lastPathComponent) }
        let id = newest.url.lastPathComponent
        guard rename(newest.url.path, lentURL(id, at: moment, by: lender).path) == 0 else { return nil }
        return (id, newest.text)
    }

    /// Whether a notice of the session whose words [picks] picks is lent.
    func isLent(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil,
        running: (ProcessIdentity) -> Bool = { _ in true }, where picks: (String) -> Bool
    ) -> Bool {
        lent(vendor: vendor, sessionID: sessionID).contains {
            words(of: $0.url, named: $0.id, for: process, running, picks) != nil
        }
    }

    /// Takes away, unread, the session's notices whose words [picks] picks,
    /// waiting and lent alike.
    func forget(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil,
        running: (ProcessIdentity) -> Bool = { _ in true }, where picks: (String) -> Bool
    ) {
        for url in waiting(vendor: vendor, sessionID: sessionID)
        where words(of: url, named: url.lastPathComponent, for: process, running, picks) != nil {
            remove(named: url.lastPathComponent)
        }
        for lent in lent(vendor: vendor, sessionID: sessionID)
        where words(of: lent.url, named: lent.id, for: process, running, picks) != nil {
            try? FileManager.default.removeItem(at: lent.url)
        }
    }

    /// The words of the notice at [url], which went by [name] in the box,
    /// when [picks] picks them and it is not for another process that runs:
    /// a notice for one that is gone is the id's (`heldBy`), as a session
    /// brought back in a new process reads it (task 480).
    private func words(
        of url: URL, named name: String, for process: ProcessIdentity?, _ running: (ProcessIdentity) -> Bool,
        _ picks: (String) -> Bool
    ) -> String? {
        if let process, let addressee = Self.process(ofNotice: name), addressee != process, running(addressee) {
            return nil
        }
        guard let text = try? String(contentsOf: url, encoding: .utf8), picks(text) else { return nil }
        return text
    }

    /// Where notice [id] lies while [lender] has it lent since [moment].
    private func lentURL(_ id: String, at moment: UInt64, by lender: String) -> URL {
        let digits = String(moment)
        let stamp = String(repeating: "0", count: max(0, 20 - digits.count)) + digits
        return directory.appendingPathComponent(
            Self.lentMark + stamp + "-" + lender + "-" + id, isDirectory: false)
    }

    /// The notices of the session lent now.
    private func lent(vendor: AgentVendor, sessionID: String) -> [Lent] {
        let own = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        return lent().filter {
            $0.id.hasPrefix(own + Self.noticeMark) || $0.id.hasPrefix(own + Self.processNoticeMark)
        }
    }

    /// Every notice lent and not finished nor given back yet, oldest lent
    /// first, then by their moments.
    func lent() -> [Lent] {
        names().compactMap { name -> Lent? in
            guard name.hasPrefix(Self.lentMark) else { return nil }
            let rest = name.dropFirst(Self.lentMark.count)
            let stamp = rest.prefix(20)
            guard stamp.count == 20, stamp.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let moment = UInt64(stamp), rest.dropFirst(20).first == "-"
            else { return nil }
            let after = rest.dropFirst(21)
            guard let dash = after.firstIndex(of: "-") else { return nil }
            let id = String(after[after.index(after: dash)...])
            guard !id.isEmpty else { return nil }
            return Lent(
                id: id, lentAt: moment, lender: String(after[..<dash]),
                url: directory.appendingPathComponent(name, isDirectory: false))
        }
        .sorted { ($0.lentAt, Self.moment(of: $0.id)) < ($1.lentAt, Self.moment(of: $1.id)) }
    }

    /// The lent notices [ids] name: by the id itself, or by its tail, which
    /// a hand-over to another id keeps (`handOn`) while the window still
    /// names the notice by the id it lent it under. Each with the id named.
    private func lent(named ids: Set<String>) -> [(named: String, lent: Lent)] {
        var byTail: [Substring: String] = [:]
        for id in ids where !Self.tail(ofNotice: id).isEmpty { byTail[Self.tail(ofNotice: id)] = id }
        return lent().compactMap { lent in
            if ids.contains(lent.id) { return (lent.id, lent) }
            let tail = Self.tail(ofNotice: lent.id)
            return tail.isEmpty ? nil : byTail[tail].map { ($0, lent) }
        }
    }

    /// The lent notice [lent] under the head of [to], a session's file name:
    /// lent still, by the same lender at the same moment.
    private func moveLent(_ lent: Lent, to: String) {
        let tail = Self.tail(ofNotice: lent.id)
        guard !tail.isEmpty, !lent.id.hasPrefix(to + tail) else { return }
        _ = rename(lent.url.path, lentURL(to + tail, at: lent.lentAt, by: lent.lender).path)
    }

    /// The window typed the lent notices [ids] into their session's
    /// console: they go for good. The ids found lent.
    @discardableResult
    func finish(_ ids: Set<String>) -> Set<String> {
        var finished: Set<String> = []
        for (named, lent) in lent(named: ids) {
            if (try? FileManager.default.removeItem(at: lent.url)) != nil { finished.insert(named) }
        }
        return finished
    }

    /// The lent notices [ids] go back into the box, whose window could not
    /// type them: each under the name its lent file has now, which a
    /// hand-over to another id (`handOn`) moved into the box of the id the
    /// session goes by, so that each keeps its moment, its process and its
    /// waking. The ids found lent, each with the name it has in the box.
    @discardableResult
    func giveBack(_ ids: Set<String>) -> [String: String] {
        var given: [String: String] = [:]
        for (named, lent) in lent(named: ids) {
            if let name = putBack(lent) { given[named] = name }
        }
        return given
    }

    /// The lent notices [due] says are due go back into the box as
    /// `giveBack` puts them: lent too long ago, or by a helper before this
    /// one. Their ids, each with the name it has in the box.
    @discardableResult
    func giveBackLent(where due: (Lent) -> Bool) -> [String: String] {
        var given: [String: String] = [:]
        for lent in lent() where due(lent) {
            if let name = putBack(lent) { given[lent.id] = name }
        }
        return given
    }

    /// [lent] back in the box under the name its lent file carries; the
    /// session's own file, which has no moment, as the oldest notice. The
    /// name, nil when it could not be moved.
    private func putBack(_ lent: Lent) -> String? {
        let name = Self.tail(ofNotice: lent.id).isEmpty
            ? lent.id + Self.noticeMark + String(repeating: "0", count: 20) + "-" + UUID().uuidString
            : lent.id
        return rename(lent.url.path, directory.appendingPathComponent(name, isDirectory: false).path) == 0
            ? name : nil
    }

    /// Leaves `text` for the session in place of whatever it has not taken.
    func put(_ text: String, vendor: AgentVendor, sessionID: String) throws {
        let own = file(vendor: vendor, sessionID: sessionID)
        for url in waiting(vendor: vendor, sessionID: sessionID) where url != own {
            try? FileManager.default.removeItem(at: url)
        }
        try write(text, as: own.lastPathComponent)
    }

    /// Hands the notices waiting for session `old` on to session `new`: the
    /// session went on under another id (`/clear`), and its calls name only
    /// that one now. Each notice keeps the moment in its name, so they are
    /// taken among the new one's by when they were posted; the one file
    /// goes on as the oldest notice. A notice a bridge takes meanwhile is
    /// passed by: it was read.
    ///
    /// Of [process], when given, only what it holds by `heldBy`: a notice
    /// for another process that runs is that one's, a conversation
    /// `/resume`d there under `old` (task 179). Every notice for [process]
    /// goes, under whatever id it was told: one told under an id the
    /// process left before, late after the cycle renamed it. [bare] false
    /// keeps under `old` the notices of no process: another running process
    /// carries `old` too, and which of the two they were for, nothing says.
    func handOn(
        vendor: AgentVendor, from old: String, to new: String, process: ProcessIdentity? = nil,
        running: (ProcessIdentity) -> Bool = { _ in true }, bare: Bool = true
    ) {
        let from = file(vendor: vendor, sessionID: old)
        let to = file(vendor: vendor, sessionID: new).lastPathComponent
        for url in waiting(vendor: vendor, sessionID: old) {
            let addressee = Self.process(ofNotice: url.lastPathComponent)
            if let process, let addressee, addressee != process, running(addressee) { continue }
            if addressee == nil, !bare, process != nil { continue }
            let tail = url == from
                ? Self.noticeMark + String(repeating: "0", count: 20) + "-" + UUID().uuidString
                : String(url.lastPathComponent.dropFirst(from.lastPathComponent.count))
            _ = rename(url.path, directory.appendingPathComponent(to + tail, isDirectory: false).path)
        }
        // A notice lent to the window goes too, lent still: given back by
        // the box itself (`giveBackLent`), it lands under the new id, which
        // the session's calls name (task 277).
        for lent in lent() {
            let addressee = Self.process(ofNotice: lent.id)
            let under = lent.id.hasPrefix(from.lastPathComponent + Self.noticeMark)
                || lent.id.hasPrefix(from.lastPathComponent + Self.processNoticeMark)
            if under {
                if let process, let addressee, addressee != process, running(addressee) { continue }
                if addressee == nil, !bare, process != nil { continue }
            } else {
                guard let process, addressee == process, lent.id.hasPrefix(vendor.rawValue + "-") else { continue }
            }
            moveLent(lent, to: to)
        }
        // A receipt of a notice the bridge took goes too: the session woken
        // by it goes by the new id (task 277).
        for receipt in receipts() {
            let addressee = Self.process(ofNotice: receipt.notice)
            let under = receipt.notice.hasPrefix(from.lastPathComponent + Self.noticeMark)
                || receipt.notice.hasPrefix(from.lastPathComponent + Self.processNoticeMark)
            if under {
                if let process, let addressee, addressee != process, running(addressee) { continue }
                if addressee == nil, !bare, process != nil { continue }
            } else {
                guard let process, addressee == process, receipt.notice.hasPrefix(vendor.rawValue + "-") else { continue }
            }
            let tail = Self.tail(ofNotice: receipt.notice)
            guard !tail.isEmpty, receipt.notice != to + tail else { continue }
            _ = rename(
                receipt.url.path,
                directory.appendingPathComponent(Self.receiptMark + to + tail, isDirectory: false).path)
        }
        guard let process, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return }
        for name in names
        where name.hasPrefix(vendor.rawValue + "-") && !name.hasPrefix(to + Self.processNoticeMark)
            && Self.process(ofNotice: name) == process {
            guard let mark = name.range(of: Self.processNoticeMark) else { continue }
            _ = rename(
                directory.appendingPathComponent(name, isDirectory: false).path,
                directory.appendingPathComponent(to + name[mark.lowerBound...], isDirectory: false).path)
        }
    }

    /// Takes away the notice left under [name]; true when it was there.
    @discardableResult
    func remove(named name: String) -> Bool {
        moveAside(directory.appendingPathComponent(name, isDirectory: false), as: "withdrawn").map {
            try? FileManager.default.removeItem(at: $0)
        } != nil
    }

    /// Takes away the session's notices unread, if there are any.
    func remove(vendor: AgentVendor, sessionID: String) {
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Takes the notice `text` out of the box; true when it was there. The
    /// rest stays for the session's next call.
    ///
    /// The file is moved aside before it counts as taken out: a bridge that
    /// moved it first took it, and the notice is not there to take out. The
    /// words of a file never change once it has its name, so the words read
    /// before the move are the words moved. In the file a helper before
    /// 2026-12-01 left, `text` is one of its paragraphs; the rest goes back
    /// as a notice older than any other.
    ///
    /// With [process], a notice for another process under the same id stays:
    /// it is that one's while it runs (task 179).
    func withdraw(
        _ text: String, vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil,
        running: (ProcessIdentity) -> Bool = { _ in true }
    ) -> Bool {
        let own = file(vendor: vendor, sessionID: sessionID)
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            if let process, let addressee = Self.process(ofNotice: url.lastPathComponent), addressee != process,
               running(addressee) {
                continue
            }
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if url != own {
                guard content == text, let aside = moveAside(url, as: "withdrawn") else { continue }
                try? FileManager.default.removeItem(at: aside)
                return true
            }
            var paragraphs = content.scalarComponents(separatedBy: "\n\n")
            guard let index = paragraphs.firstIndex(of: text),
                  let aside = moveAside(url, as: "withdrawn")
            else { continue }
            defer { try? FileManager.default.removeItem(at: aside) }
            paragraphs.remove(at: index)
            if !paragraphs.isEmpty {
                _ = try? post(paragraphs.joined(separator: "\n\n"), vendor: vendor, sessionID: sessionID, at: 0)
            }
            return true
        }
        return false
    }

    /// The session's notices, left where they are, oldest first; nil when
    /// there are none.
    func read(vendor: AgentVendor, sessionID: String) -> String? {
        gather(vendor: vendor, sessionID: sessionID) { $0 }
    }

    /// The session's notices, oldest first, removed as they are read; nil
    /// when there are none.
    ///
    /// Each file is moved aside before it is read: of two bridges taking at
    /// once, each notice goes to one, and a notice posted meanwhile waits for
    /// the next call. Notices past [maximumBytes] wait for it too.
    ///
    /// With [reader], the bridge's processes: of the session's notices, those
    /// `NoticeReader.takes`, and besides them a notice for one of its
    /// processes under any id, one told it before the cycle renamed it
    /// (task 179).
    ///
    /// A notice that wakes its session (`wakeMark`) leaves a receipt in its
    /// place, in the same rename that takes it (`receiptMark`): the helper
    /// counts the session woken by it (task 277).
    ///
    /// With [underItsID] nothing told the processes under another id is.
    func take(
        vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil, underItsID: Bool = false
    ) -> String? {
        gather(vendor: vendor, sessionID: sessionID, reader: reader, underItsID: underItsID) { url in
            let name = url.lastPathComponent
            guard Self.wake(ofNotice: name) != nil else { return moveAside(url, as: "taken") }
            let receipt = directory.appendingPathComponent(Self.receiptMark + name, isDirectory: false)
            return rename(url.path, receipt.path) == 0 ? receipt : nil
        }
    }

    /// [take] of a session's own notices ([commentFolder]) by a bridge that
    /// knows its processes only by [reader], which is asked when there is
    /// anything to take: reading them takes its time.
    func takeAtHand(vendor: AgentVendor, sessionID: String, reader: (AgentVendor) -> NoticeReader) -> String? {
        guard !waiting(vendor: vendor, sessionID: sessionID).isEmpty else { return nil }
        return take(vendor: vendor, sessionID: sessionID, reader: reader(vendor), underItsID: true)
    }

    // MARK: Receipts of the bridge (task 277)

    /// What the name of a bridge's receipt starts with (`take`): hidden, so
    /// that no session's notices start with it and no bridge takes it. Then
    /// the name the waking notice had: the head of its session's file, its
    /// tail, and the item it bids the session read.
    static let receiptMark = ".got-"

    /// A waking notice a bridge took: the name it had, the item it is
    /// about, and where its receipt lies.
    struct Receipt: Equatable, Sendable {
        let notice: String
        let item: Int
        let url: URL

        /// The name of the box file of the session the notice was for when
        /// it was taken: its name up to its tail.
        var head: String {
            String(notice.dropLast(LeaseNoticeBox.tail(ofNotice: notice).count))
        }

        /// Whether the notice was in the box of session [sessionID] of
        /// [vendor] when it was taken.
        func of(_ box: LeaseNoticeBox, vendor: AgentVendor, sessionID: String) -> Bool {
            head == box.file(vendor: vendor, sessionID: sessionID).lastPathComponent
        }
    }

    /// Every receipt a bridge left, oldest notice first.
    func receipts() -> [Receipt] {
        names().compactMap { name -> Receipt? in
            guard name.hasPrefix(Self.receiptMark) else { return nil }
            let notice = String(name.dropFirst(Self.receiptMark.count))
            guard let item = Self.wake(ofNotice: notice) else { return nil }
            return Receipt(notice: notice, item: item, url: directory.appendingPathComponent(name, isDirectory: false))
        }
        .sorted { Self.moment(of: $0.notice) < Self.moment(of: $1.notice) }
    }

    /// The receipts of session [sessionID] of [vendor].
    func receipts(vendor: AgentVendor, sessionID: String) -> [Receipt] {
        receipts().filter { $0.of(self, vendor: vendor, sessionID: sessionID) }
    }

    /// Takes [receipt] away, counted: true when it was there to take.
    @discardableResult
    func discard(_ receipt: Receipt) -> Bool {
        (try? FileManager.default.removeItem(at: receipt.url)) != nil
    }

    /// The words of the session's notices, oldest first and up to
    /// [maximumBytes], each read from where `reach` puts it: the notice
    /// itself, or nil to pass it by. A file that is not the notice itself is
    /// removed once read.
    private func gather(
        vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil, underItsID: Bool = false,
        reach: (URL) -> URL?
    ) -> String? {
        var texts: [String] = []
        var left = Self.maximumBytes
        for url in waiting(vendor: vendor, sessionID: sessionID, reader: reader, underItsID: underItsID) {
            guard left > 0 else { break }
            guard let source = reach(url) else { continue }
            // A receipt stays for the helper to count (`receiptMark`).
            defer {
                if source != url, !source.lastPathComponent.hasPrefix(Self.receiptMark) {
                    try? FileManager.default.removeItem(at: source)
                }
            }
            guard let handle = try? FileHandle(forReadingFrom: source) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: left), !data.isEmpty else { continue }
            left -= data.count
            texts.append(String(decoding: data, as: UTF8.self))
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }

    /// The files of the session's notices, oldest first: its own file, when a
    /// box of one word or an older helper left it, then the notices [post]
    /// left, by the moments in their names. With [reader], as `take` says.
    private func waiting(
        vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil, underItsID: Bool = false
    ) -> [URL] {
        let own = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        func ownName(_ name: String) -> Bool {
            name.hasPrefix(own + Self.noticeMark) || name.hasPrefix(own + Self.processNoticeMark)
        }
        var notices = names.filter { ownName($0) && reader?.takes(Self.process(ofNotice: $0)) ?? true }
        if let reader, !reader.ancestors.isEmpty, !underItsID {
            notices += names.filter { name in
                name.hasPrefix(vendor.rawValue + "-") && !ownName(name)
                    && Self.process(ofNotice: name).map(reader.ancestors.contains) == true
            }
        }
        notices.sort { Self.moment(of: $0) < Self.moment(of: $1) }
        return ((names.contains(own) ? [own] : []) + notices).map {
            directory.appendingPathComponent($0, isDirectory: false)
        }
    }

    /// What sorts a notice among others: its name from the moment on.
    private static func moment(of name: String) -> Substring {
        (name.range(of: noticeMark) ?? name.range(of: processNoticeMark)).map { name[$0.upperBound...] } ?? name[...]
    }

    /// Moves `url` to a hidden name of its own, which no session's notices
    /// start with; nil when it is not there to move: another moved it first.
    private func moveAside(_ url: URL, as kind: String) -> URL? {
        let aside = directory.appendingPathComponent(".\(kind)-\(getpid())-\(UUID().uuidString)", isDirectory: false)
        return rename(url.path, aside.path) == 0 ? aside : nil
    }

    /// Writes `text` under `name`, whole or not at all: first to a hidden
    /// name no reader looks at, then moved there. A file already there under
    /// `name` is replaced.
    private func write(_ text: String, as name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let draft = directory.appendingPathComponent(".writing-\(getpid())-\(UUID().uuidString)", isDirectory: false)
        do {
            try Data(text.utf8).write(to: draft)
            guard rename(draft.path, directory.appendingPathComponent(name, isDirectory: false).path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
    }
}

/// Whose notices a hook bridge takes: the process of its session, and which
/// processes still run. A notice for a process is the bridge's when that
/// process is its session's, or no longer runs, by the session's id then
/// (`heldBy`, task 179).
struct NoticeReader: Sendable {
    /// The process of the bridge's session: the nearest above it that runs
    /// the agent itself (`chain`). Under a service of the agent's that holds
    /// no session the bridge can read, the processes below the service; with
    /// no agent above at all, every process above. Called `ancestors` for the
    /// days it always held every process above: a session started inside
    /// another one's command then took the outer session's notices.
    let ancestors: Set<ProcessIdentity>
    let running: @Sendable (ProcessIdentity) -> Bool
    /// The bridge runs under Codex's shared server, which runs the threads
    /// of every window: no process is the thread's own, and its id alone
    /// names it, so a notice under that id is its own whatever process it
    /// names (task 179).
    var anyProcess = false
    /// The process of the bridge's session, when the chain shows one: what
    /// the guard's question names as the caller (`check_device_command`).
    var session: ProcessIdentity?

    /// Whether a notice for [process] under the reader's own id is its own.
    func takes(_ process: ProcessIdentity?) -> Bool {
        guard let process, !anyProcess else { return true }
        return ancestors.contains(process) || !running(process)
    }

    /// One process above the bridge, nearest first: its identity, what it was
    /// started as (`argv[0]`) and its subcommand (`argv[1]`).
    struct Step: Sendable {
        let process: ProcessIdentity
        let invocation: String?
        let first: String?
    }

    /// The reader of a bridge of [vendor] with [chain] above it: the session
    /// is the nearest process started as the vendor's agent
    /// (`AgentRecognizer.invokes`), unless that run serves others
    /// (`AgentRecognizer.serves`): then no session is named and nothing
    /// above the service is the bridge's. Codex's shared server
    /// (`app-server`) makes the reader take any process's notice under its
    /// id. A chain with
    /// no such process keeps all of it, as the bridge read it before: its
    /// notices are not lost to a session started some other way.
    static func reading(
        _ chain: [Step], vendor: AgentVendor, running: @escaping @Sendable (ProcessIdentity) -> Bool
    ) -> NoticeReader {
        guard let at = chain.firstIndex(where: { AgentRecognizer.invokes(vendor, $0.invocation) }) else {
            return NoticeReader(ancestors: Set(chain.map(\.process)), running: running)
        }
        let session = chain[at]
        if vendor == .codex, session.first == "app-server" {
            return NoticeReader(ancestors: [], running: running, anyProcess: true)
        }
        // The nearest run that serves others — claude's supervisor, a
        // background session's terminal — is a border, not the session: taken
        // for one, the supervisor made the owner's words foreign to the
        // process holding the task (2026-12-09). Nothing above it is the
        // bridge's either: the supervisor is a child of the session that
        // started it, and its words would count for that one. No process is
        // named then, and the words go by the session's id.
        if AgentRecognizer.serves(vendor, session.first) {
            return NoticeReader(ancestors: Set(chain[..<at].map(\.process)), running: running)
        }
        return NoticeReader(ancestors: [session.process], running: running, session: session.process)
    }

    /// The bridge's own, read with libproc and the processes' arguments. A
    /// process libproc does not show, another user's among them, counts as
    /// not running.
    static func own(vendor: AgentVendor) -> NoticeReader {
        let system = SystemServices.libprocSystem()
        let arguments = DarwinEphemeralArgumentReader()
        var chain: [Step] = []
        var pid = getppid()
        for _ in 0..<64 {
            guard pid > 1, let metadata = try? system.processMetadata(pid: pid) else { break }
            let read = (try? arguments.arguments(of: metadata.identity)) ?? EphemeralArguments()
            chain.append(Step(process: metadata.identity, invocation: read.invocation, first: read.first))
            pid = metadata.parentPID
        }
        return reading(chain, vendor: vendor) { process in
            (try? SystemServices.libprocSystem().processMetadata(pid: process.pid))??.identity == process
        }
    }
}

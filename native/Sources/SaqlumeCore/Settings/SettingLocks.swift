import Foundation

/// What the helper keeps beside the settings under the owner's lock (task
/// 560), in its state and written with it: a change of one and the debt of its
/// line are one write.
struct SettingLocks: Equatable, Sendable {
    /// The settings whose line in the settings file the helper has yet to put
    /// right. Till then the line is no proposal of anybody's. Nil till a helper
    /// that writes these lines first looks at the file.
    var owed: Set<String>?
    /// What the owner chose not to change, till they write to the session.
    var refused: [RefusedSetting] = []
    /// What sessions asked for and the owner has not answered, for a helper
    /// after this one (task 594).
    var waiting: [KeptSettingAsk] = []

    /// The oldest go past so many.
    static let refusedKept = 64

    mutating func refuse(_ one: RefusedSetting) {
        refused.removeAll { $0.isSame(as: one) }
        refused.append(one)
        refused = Array(refused.suffix(Self.refusedKept))
    }
}

extension SettingLocks: Codable {
    private enum CodingKeys: String, CodingKey {
        case owed = "lines_owed"
        case refused = "refused_asks"
        case waiting = "waiting_asks"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        owed = try fields.decodeIfPresent(Set<String>.self, forKey: .owed)
        refused = try fields.decodeIfPresent([RefusedSetting].self, forKey: .refused) ?? []
        // One nobody can read takes no refusal with it.
        waiting = (try? fields.decodeIfPresent([KeptSettingAsk].self, forKey: .waiting)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(owed?.sorted(), forKey: .owed)
        if !refused.isEmpty { try fields.encode(refused, forKey: .refused) }
        if !waiting.isEmpty { try fields.encode(waiting, forKey: .waiting) }
    }
}

/// A session's `SettingAsk` as the state keeps it.
struct KeptSettingAsk: Codable, Equatable, Sendable {
    let id: String
    let key: String
    let value: JSONValue
    let row: String
    let name: String?
    let cwd: String?
    let holder: String
    let process: String?
    let why: String?
    let at: Date

    init?(_ ask: SettingAsk) {
        guard let session = ask.session else { return nil }
        id = ask.id
        key = ask.key
        value = ask.value.json
        row = session.row
        name = session.name
        cwd = session.cwd
        holder = session.holder
        process = session.process?.written
        why = ask.why
        at = ask.at
    }

    var ask: SettingAsk? {
        SettingValue(value).map { value in
            SettingAsk(
                id: id, key: key, value: value,
                asker: .session(SettingAsk.Session(
                    row: row, name: name, cwd: cwd, holder: holder,
                    process: process.flatMap(ProcessIdentity.init(written:)))),
                why: why, at: at)
        }
    }
}

/// A change a session asked for and the owner chose not to make.
struct RefusedSetting: Codable, Equatable, Sendable {
    /// The session as the tracker writes it, `claude <id>`.
    let holder: String
    /// Its process, when known (`ProcessIdentity.written`): the session under
    /// a new id after `/clear` is still the one refused.
    let process: String?
    let key: String
    let value: JSONValue
    let at: Date

    func isOf(_ holder: String, process: String?) -> Bool {
        if let mine = self.process, let process { return mine == process }
        return self.holder == holder
    }

    func isSame(as other: RefusedSetting) -> Bool {
        isOf(other.holder, process: other.process) && key == other.key && value == other.value
    }
}

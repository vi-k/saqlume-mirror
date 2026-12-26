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
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        owed = try fields.decodeIfPresent(Set<String>.self, forKey: .owed)
        refused = try fields.decodeIfPresent([RefusedSetting].self, forKey: .refused) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(owed?.sorted(), forKey: .owed)
        if !refused.isEmpty { try fields.encode(refused, forKey: .refused) }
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

@testable import SaqlumeCore

extension RoutineKey {
    /// A key a case names: one of the grammar's (task 426).
    static func of(_ value: String) -> RoutineKey {
        guard let key = RoutineKey(value) else { preconditionFailure("not a routine key: \(value)") }
        return key
    }
}

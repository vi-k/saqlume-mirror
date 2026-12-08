import Darwin
import Foundation

struct ProcessIdentity: Codable, Equatable, Hashable, Sendable {
    let pid: Int32
    let startTime: UInt64
    let uid: uid_t

    init(pid: Int32, startTime: UInt64, uid: uid_t) {
        self.pid = pid
        self.startTime = startTime
        self.uid = uid
    }
}

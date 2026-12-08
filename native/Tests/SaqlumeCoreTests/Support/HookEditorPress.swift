import Foundation
@testable import SaqlumeCore

/// The editor's cases write hooks as the owner's press does: installing
/// Claude's wraps its status line, removing them gives it back. A case about
/// the other ways a status line is written — a bridge mend, a swap and its
/// rollback — names `statusLine` itself.
extension HookConfigurationEditor {
    func install(vendor: AgentVendor, bridgeURL: URL) throws {
        try install(vendor: vendor, bridgeURL: bridgeURL, statusLine: .wrap)
    }

    func remove(vendor: AgentVendor, bridgeURL: URL) throws {
        try remove(vendor: vendor, bridgeURL: bridgeURL, statusLine: .unwrap)
    }
}

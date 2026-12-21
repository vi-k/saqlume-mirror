import Foundation

/// What `/etc/resolv.conf` says of name servers (task 433): the reading of a
/// Linux without systemd-resolved, or one whose bus did not answer.
///
/// Where systemd-resolved runs the names, the file holds its stub, the same
/// with any network or none: that says nothing, and an «absent» drawn from it
/// would be a false alarm. Without resolved, whoever runs the network
/// (NetworkManager and others) writes the servers there, and takes them away.
enum ResolvConf {
    static let path = "/etc/resolv.conf"

    /// The addresses systemd-resolved answers on itself.
    static let stubs: Set<String> = ["127.0.0.53", "127.0.0.54"]

    /// `true` with a server that is not resolved's stub; `false` when the
    /// file was read and names no server at all; `nil` for the stub alone or
    /// a file not read.
    static func hasServers(_ text: String?) -> Bool? {
        guard let text else { return nil }
        var stubbed = false
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            // A comment starts with `#` or `;`, so its first word is never
            // `nameserver`.
            guard words.count >= 2, words[0] == "nameserver" else { continue }
            if stubs.contains(String(words[1])) {
                stubbed = true
            } else {
                return true
            }
        }
        return stubbed ? nil : false
    }
}

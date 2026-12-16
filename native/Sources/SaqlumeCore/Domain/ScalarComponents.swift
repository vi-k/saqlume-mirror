import Foundation

extension String {
    /// The pieces between every `separator`, a line end or a blank line, as
    /// `components(separatedBy:)` gives them on macOS: NSString finds "\n"
    /// inside "\r\n" and leaves the "\r" at the end of the line before.
    /// Linux's Foundation compares Characters, to which "\r\n" is one, so
    /// there a file written with Windows line ends came back as one line
    /// (task 108); on Linux the separator is matched scalar by scalar. macOS
    /// keeps Foundation's own answer, which differs only where "\n\n" would
    /// begin inside a "\r\n": NSString does not cut there.
    func scalarComponents(separatedBy separator: String) -> [String] {
        #if os(macOS)
        components(separatedBy: separator)
        #else
        let wanted = Array(separator.unicodeScalars)
        precondition(!wanted.isEmpty, "an empty separator")
        let scalars = unicodeScalars
        var pieces: [String] = []
        var start = scalars.startIndex
        var at = scalars.startIndex
        while at < scalars.endIndex {
            var probe = at
            var matched = 0
            while matched < wanted.count, probe < scalars.endIndex, scalars[probe] == wanted[matched] {
                probe = scalars.index(after: probe)
                matched += 1
            }
            if matched == wanted.count {
                pieces.append(String(String.UnicodeScalarView(scalars[start..<at])))
                start = probe
                at = probe
            } else {
                at = scalars.index(after: at)
            }
        }
        pieces.append(String(String.UnicodeScalarView(scalars[start...])))
        return pieces
        #endif
    }
}

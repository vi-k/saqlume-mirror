import Foundation

extension String {
    /// The path without its last component: `deletingLastPathComponent` of
    /// NSString, as macOS answers it. On Linux Swift 6.3's Foundation stops
    /// the process (SIGILL) on a path with no slash left once its trailing
    /// ones go ("a", "a/", "~"), and answers "" for "//", so there the
    /// macOS rules are kept here: runs of slashes count as one, trailing
    /// ones go, a name alone has no parent (""), and the root is its own.
    var parentPath: String {
        #if os(macOS)
        (self as NSString).deletingLastPathComponent
        #else
        var collapsed = ""
        collapsed.reserveCapacity(utf8.count)
        for character in self where !(character == "/" && collapsed.last == "/") {
            collapsed.append(character)
        }
        if collapsed.count > 1, collapsed.last == "/" { collapsed.removeLast() }
        guard let slash = collapsed.lastIndex(of: "/") else { return "" }
        if slash == collapsed.startIndex { return "/" }
        return String(collapsed[..<slash])
        #endif
    }
}

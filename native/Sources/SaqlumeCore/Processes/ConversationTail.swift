#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The lines of an agent's conversation file that carry a mark, read on from
/// where the last reading stopped. One way of reading such a file for every
/// reader of one: the owner's `!` commands (`DarwinOwnerShellCommands`),
/// codex's counts of tokens and limits (`DarwinCodexTokenCounts`) and the
/// errors its turns ended on (`DarwinCodexTurnFailures`).
///
/// The files are large and grow by a line at a time, so only what was added
/// since the last reading is read, after its last whole line: a line the
/// agent is still writing is read the next time. A line is taken apart only
/// when it carries the mark.
enum ConversationTail {
    /// The whole lines of [url] from [offset] on that carry [mark]. See
    /// `markedLines(_:from:marks:firstLook:mostRead:)`.
    static func markedLines(
        _ url: URL, from offset: UInt64?, mark: [UInt8], firstLook: Int, mostRead: Int
    ) -> (lines: [Data], next: UInt64)? {
        markedLines(url, from: offset, marks: [mark], firstLook: firstLook, mostRead: mostRead)
    }

    /// The whole lines of [url] from [offset] on that carry any of [marks],
    /// in the file's order, each without its line break, and where the next reading starts: after the
    /// last whole line. Read from the last [firstLook] bytes when [offset] is
    /// none, from the last [mostRead] when the file grew more than that since,
    /// and from the last [firstLook] again when it is shorter than [offset],
    /// written anew. A reading that does not start at [offset] starts inside
    /// a line, and that line is left out. Nothing when the file cannot be
    /// read.
    ///
    /// With [whole], a line the reading starts inside of is looked into
    /// whole when it carries [whole]'s mark: its start is looked for before
    /// the reading, at most [whole]'s `most` bytes back, and the line is the
    /// first of them. A line of codex's with pictures is their base64 whole,
    /// tens of megabytes, and its mark stands at its start (task 405).
    static func markedLines(
        _ url: URL, from offset: UInt64?, marks: [[UInt8]], firstLook: Int, mostRead: Int,
        whole: (mark: [UInt8], most: Int)? = nil
    ) -> (lines: [Data], next: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start: UInt64
        let inLine: Bool
        if let offset, offset <= size, size - offset <= UInt64(mostRead) {
            start = offset
            inLine = false
        } else {
            // Grown past the most, it is read on from the most before its end;
            // never read, or written anew, from its end alone.
            let grown = offset.map { $0 <= size } ?? false
            let look = UInt64(grown ? mostRead : firstLook)
            start = size > look ? size - look : 0
            inLine = start > 0
        }
        guard size > start else { return ([], start) }
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.read(upToCount: Int(size - start)) else { return nil }
        let bytes = [UInt8](data)
        guard let lastBreak = bytes.lastIndex(of: 0x0A) else { return ([], start) }
        var from = 0
        var lines: [Data] = []
        if inLine {
            guard let firstBreak = bytes.firstIndex(of: 0x0A) else { return ([], start) }
            from = firstBreak + 1
            if let whole, let line = lineAround(
                start, upTo: start + UInt64(firstBreak), in: handle, mark: whole.mark, most: whole.most
            ) {
                lines.append(line)
            }
        }
        let next = start + UInt64(lastBreak + 1)
        var lineStart = from
        while lineStart < lastBreak {
            // The first of the marks from here on: the lines come in order.
            guard let found = marks
                .compactMap({ firstIndex(of: $0, in: bytes, from: lineStart, before: lastBreak) })
                .min() else { break }
            // The line the mark stands in, whole.
            var begin = found
            while begin > lineStart, bytes[begin - 1] != 0x0A { begin -= 1 }
            var end = found
            while end < lastBreak, bytes[end] != 0x0A { end += 1 }
            lines.append(Data(bytes[begin ..< end]))
            lineStart = end + 1
        }
        return (lines, next)
    }

    /// The line of [handle] that [start] stands inside of and [end] ends,
    /// when it is at most [most] bytes and carries [mark]; nothing otherwise.
    /// Its start is looked for back from [start] a piece at a time.
    private static func lineAround(
        _ start: UInt64, upTo end: UInt64, in handle: FileHandle, mark: [UInt8], most: Int
    ) -> Data? {
        let piece: UInt64 = 1 << 20
        var begin = start
        var found = false
        while begin > 0, !found, end - begin < UInt64(most) {
            let from = begin > piece ? begin - piece : 0
            guard (try? handle.seek(toOffset: from)) != nil,
                  let data = try? handle.read(upToCount: Int(begin - from)) else { return nil }
            if let lastBreak = [UInt8](data).lastIndex(of: 0x0A) {
                begin = from + UInt64(lastBreak + 1)
                found = true
            } else {
                begin = from
            }
        }
        guard found || begin == 0, end - begin <= UInt64(most),
              (try? handle.seek(toOffset: begin)) != nil,
              let line = try? handle.read(upToCount: Int(end - begin)) else { return nil }
        let bytes = [UInt8](line)
        return firstIndex(of: mark, in: bytes, from: 0, before: bytes.count) == nil ? nil : line
    }

    /// Whether [url] is a plain file.
    static func isFile(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// Where [mark] first stands in [bytes] from [from] on and before [end].
    private static func firstIndex(of mark: [UInt8], in bytes: [UInt8], from: Int, before end: Int) -> Int? {
        guard end - from >= mark.count else { return nil }
        return bytes.withUnsafeBufferPointer { haystack in
            mark.withUnsafeBufferPointer { needle in
                guard let base = haystack.baseAddress else { return nil }
                // An empty mark stands at the start, as `memmem` has it.
                guard let pattern = needle.baseAddress else { return from }
                guard let found = memmem(base + from, end - from, pattern, needle.count) else { return nil }
                return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
            }
        }
    }
}

import Foundation

/// A type's own icon that passed its check (task 424, step 4b of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`): the absolute path
/// of the file and its stamp, the size and the time of its last change in
/// seconds since 1970 with their fractions. The window reads the file
/// itself and reads it again when the stamp changes.
struct TrackerTypeIcon: Equatable, Sendable {
    let path: String
    let size: Int64
    let modified: Double
}

extension TrackerTypeIcon {
    /// The most bytes an icon may have: 256 KB.
    static let largest: Int64 = 262_144

    /// Why an icon named in a type's file is not drawn; the default sign is.
    enum Refusal: Error, Equatable, Sendable {
        case missing
        case link
        case notRegular
        case tooLarge
        case opaque
        case broken
        case unreadable(String)
        /// A file picked to be an icon whose extension is not `.svg` or
        /// `.png` (step 8).
        case notAnIcon

        /// What the file of the tag says of the icon [name].
        func message(_ name: String) -> String {
            let icon = "The icon \"\(name)\""
            let fallback = "the default sign is drawn."
            switch self {
            case .missing: return "\(icon) is not there; \(fallback)"
            case .link: return "\(icon) is a link; it is not read, and \(fallback)"
            case .notRegular: return "\(icon) is not a regular file; \(fallback)"
            case .tooLarge: return "\(icon) is larger than \(TrackerTypeIcon.largest) bytes; \(fallback)"
            case .opaque: return "\(icon) has no transparency and would be drawn as a solid square; \(fallback)"
            case .broken: return "\(icon) does not read as a PNG; \(fallback)"
            case .unreadable(let why): return "\(icon) cannot be read: \(why); \(fallback)"
            case .notAnIcon: return "\(icon) is not an SVG or PNG file; \(fallback)"
            }
        }

        /// Why the file [name] the owner picked is not copied in as a
        /// type's icon (step 8): nothing is written.
        func refusal(_ name: String) -> String {
            let icon = "The icon \"\(name)\""
            switch self {
            case .missing: return "\(icon) is not there"
            case .link: return "\(icon) is a link, and saqlume copies no link: pick the file itself"
            case .notRegular: return "\(icon) is not a regular file"
            case .tooLarge: return "\(icon) is larger than \(TrackerTypeIcon.largest) bytes"
            case .opaque:
                return "\(icon) has no transparency, and it would be drawn as a solid square: "
                    + "save it as a PNG with an alpha channel"
            case .broken: return "\(icon) does not read as a PNG"
            case .unreadable(let why): return "\(icon) cannot be read: \(why)"
            case .notAnIcon: return "\(icon) is not an SVG or PNG file"
            }
        }
    }

    /// The icon [name] in [folder], the folder of the file whose `sign`
    /// names it, when it passes: a regular file, opened without following a
    /// link as a type's file is, so none put in its place between a look and
    /// the read leads out of the folder; at most [largest] bytes; a PNG with
    /// transparency, as the window tints it by its alpha and one without
    /// would be a solid square. Of a PNG only its signature and the chunks
    /// up to its IDAT are read, not its pixels nor its CRCs; an SVG is not
    /// read at all.
    static func check(named name: String, in folder: String) -> Result<TrackerTypeIcon, Refusal> {
        // The parse lets no other name through; a folder in it would lead
        // out of the folder.
        guard TrackerTypeSigns.isIconName(name) else { return .failure(.broken) }
        let path = (folder as NSString).appendingPathComponent(name)
        return opening(path, png: name.hasSuffix(".png")) { _, size, info in
            let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
            return .success(TrackerTypeIcon(path: path, size: size, modified: modified))
        }
    }

    /// The file at [path] the owner picked anywhere to be a type's own icon
    /// (step 8 of `docs/records/2026-12-21-types-in-own-files-plan.md`),
    /// when it passes the check an icon beside a type's file passes, its
    /// name aside: its extension, `svg` or `png` in lower case, and its
    /// bytes, read of the one file looked at, for the copy.
    static func pick(_ path: String) -> Result<(ext: String, bytes: Data), Refusal> {
        let ext = (path as NSString).pathExtension.lowercased()
        guard ext == "svg" || ext == "png" else { return .failure(.notAnIcon) }
        return opening(path, png: ext == "png") { descriptor, size, _ in
            var bytes = Data(count: Int(size))
            let read = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, Int(size), 0) }
            guard read == Int(size) else { return .failure(.unreadable("it changed while it was read")) }
            return .success((ext, bytes))
        }
    }

    /// [then] of the file at [path] opened as an icon is: without following
    /// a link, a regular file of at most [largest] bytes, with transparency
    /// when it is a [png]; its descriptor, its size and its status.
    private static func opening<T>(
        _ path: String, png: Bool, _ then: (Int32, Int64, stat) -> Result<T, Refusal>
    ) -> Result<T, Refusal> {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let error = errno
            switch error {
            case ELOOP: return .failure(.link)
            case ENOENT, ENOTDIR: return .failure(.missing)
            default: return .failure(.unreadable(String(cString: strerror(error))))
            }
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            return .failure(.unreadable(String(cString: strerror(errno))))
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .failure(.notRegular) }
        let size = Int64(info.st_size)
        guard size <= largest else { return .failure(.tooLarge) }
        if png {
            switch pngTransparency(descriptor, size: size) {
            case true?: break
            case false?: return .failure(.opaque)
            case nil: return .failure(.broken)
            }
        }
        return then(descriptor, size, info)
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// Whether the PNG of [descriptor], [size] bytes long, has transparency:
    /// an IHDR of colour type 4 or 6 (an alpha channel) or a tRNS chunk
    /// before its IDAT. Nil when it does not read as a PNG: another
    /// signature, no IHDR first, a chunk that runs past the end, no IDAT.
    private static func pngTransparency(_ descriptor: Int32, size: Int64) -> Bool? {
        func bytes(_ count: Int, at offset: Int64) -> [UInt8]? {
            var buffer = [UInt8](repeating: 0, count: count)
            let read = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, count, off_t(offset)) }
            return read == count ? buffer : nil
        }
        func number(_ bytes: ArraySlice<UInt8>) -> Int64 {
            bytes.reduce(0) { $0 << 8 | Int64($1) }
        }
        // The signature, then IHDR: a length of 13, its type, its data and
        // its CRC; the colour type is the 26th byte of the file.
        guard let head = bytes(33, at: 0), Array(head[0..<8]) == pngSignature,
            number(head[8..<12]) == 13, Array(head[12..<16]) == Array("IHDR".utf8)
        else { return nil }
        if head[25] == 4 || head[25] == 6 { return true }
        var offset: Int64 = 33
        while true {
            guard let chunk = bytes(8, at: offset) else { return nil }
            let length = number(chunk[0..<4])
            let next = offset + 12 + length
            guard length <= 0x7fff_ffff, next <= size else { return nil }
            switch String(decoding: chunk[4..<8], as: UTF8.self) {
            case "IDAT": return false
            case "tRNS": return true
            case "IEND": return nil
            default: offset = next
            }
        }
    }
}

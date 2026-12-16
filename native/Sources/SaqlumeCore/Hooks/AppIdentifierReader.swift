#if canImport(Compression)
import Compression
#endif
import Foundation

/// Reads the application id out of a build an install command names, in the
/// hook bridge's process, with no external tool.
///
/// - `.app`: `CFBundleIdentifier` of the bundle's own `Info.plist`.
/// - `.ipa`: the same key of the first `Payload/<name>.app/Info.plist` in the
///   archive's central directory.
/// - `.apk`: the `package` attribute of the first element of the compiled
///   `AndroidManifest.xml`, which must be `manifest`.
///
/// The device-lease skill's guard asked `aapt2` for an APK's package and
/// Python's `zipfile` for an IPA; this reads the zip and Android's binary XML
/// itself, so the bridge starts no process and needs no Android SDK. Zip
/// entries may be stored or deflated; ZIP64, split and encrypted archives
/// are not read.
///
/// Anything it cannot read gives `nil`, never an error: an unknown id is an
/// answer the guard already knows how to weigh.
enum AppIdentifierReader {
    /// An archive larger than this is not opened.
    static let maximumFileByteCount = 512 * 1024 * 1024
    /// An entry, or an `Info.plist`, larger than this is not read.
    static let maximumEntryByteCount = 8 * 1024 * 1024
    /// A central directory larger than this is not read: the 65 535 entries
    /// a zip without ZIP64 can count fit under it with names of 400 bytes.
    static let maximumDirectoryByteCount = 32 * 1024 * 1024

    /// The bundle id or package of `artifact`, chosen by its suffix; `nil`
    /// when the suffix is none of the three or the file does not read.
    static func identifier(of artifact: URL) -> String? {
        let identifier: String?
        switch artifact.pathExtension {
        case "app":
            identifier = bundleIdentifier(ofBundle: artifact)
        case "ipa":
            identifier = ZipArchive.contents(ofFirstEntryIn: artifact, where: isPayloadInfoPlist)
                .flatMap(bundleIdentifier(in:))
        case "apk":
            identifier = ZipArchive.contents(ofFirstEntryIn: artifact, where: { $0 == "AndroidManifest.xml" })
                .flatMap { BinaryManifest.package(in: [UInt8]($0)) }
        default:
            identifier = nil
        }
        guard let identifier, isAppIdentifier(identifier) else { return nil }
        return identifier
    }

    /// The shape of an application id, read from a build or from a command:
    /// `^[A-Za-z0-9_][A-Za-z0-9_.-]*$`, at most 200 characters. Android
    /// packages and Apple bundle ids both fit; anything else, a redirection
    /// or a path caught as an id, is an id unknown.
    static func isAppIdentifier(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard let head = scalars.first, scalars.count <= 200, isIdentifierScalar(head), head != ".", head != "-"
        else { return false }
        return scalars.allSatisfy(isIdentifierScalar)
    }

    private static func isIdentifierScalar(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            || scalar == "_" || scalar == "." || scalar == "-"
    }

    private static func bundleIdentifier(ofBundle bundle: URL) -> String? {
        let plist = bundle.appendingPathComponent("Info.plist", isDirectory: false)
        guard let (handle, size) = openRegularFile(plist), size <= maximumEntryByteCount else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumEntryByteCount + 1),
              data.count <= maximumEntryByteCount
        else { return nil }
        return bundleIdentifier(in: data)
    }

    /// The regular file at `url` opened for reading, symbolic links followed,
    /// as Python's `is_file` follows them, with its size; `nil` for anything
    /// else.
    ///
    /// The bridge reads it while the agent waits, so nothing here may wait
    /// on the file: it is opened without blocking, so a FIFO swapped in for
    /// it cannot hold the open, and judged by what was opened rather than by
    /// the name. A dataless file, a cloud placeholder whose bytes are not on
    /// this Mac, is not read: reading it would fetch it first.
    static func openRegularFile(_ url: URL) -> (FileHandle, Int)? {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0
        else {
            close(descriptor)
            return nil
        }
        return (FileHandle(fileDescriptor: descriptor, closeOnDealloc: true), Int(info.st_size))
    }

    private static func bundleIdentifier(in data: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any]
        else { return nil }
        return dictionary["CFBundleIdentifier"] as? String
    }

    /// `Payload/[^/]+\.app/Info\.plist`, matched whole.
    private static func isPayloadInfoPlist(_ name: String) -> Bool {
        let head = "Payload/"
        let tail = ".app/Info.plist"
        guard name.hasPrefix(head), name.hasSuffix(tail), name.count > head.count + tail.count else { return false }
        let middle = name.dropFirst(head.count).dropLast(tail.count)
        return !middle.contains("/")
    }
}

// MARK: - Zip

/// The central directory of a zip archive and the entries it points at.
///
/// Offsets are taken as the end record gives them, shifted by any bytes
/// standing in front of the archive, as Python's `zipfile` does.
private enum ZipArchive {
    struct Entry {
        let name: String
        let method: Int
        let flags: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// The bytes of the first entry, in central directory order, whose name
    /// `matches` accepts.
    static func contents(ofFirstEntryIn url: URL, where matches: (String) -> Bool) -> Data? {
        guard let (handle, size) = AppIdentifierReader.openRegularFile(url) else { return nil }
        defer { try? handle.close() }
        guard size <= AppIdentifierReader.maximumFileByteCount else { return nil }
        guard let entries = readDirectory(handle: handle, fileSize: size),
              let entry = entries.first(where: { matches($0.name) })
        else { return nil }
        return contents(of: entry, handle: handle, fileSize: size)
    }

    /// The entry's bytes, inflated when deflated; `nil` past the size limit,
    /// for an encrypted entry, an unknown method or a stream that does not
    /// inflate to the size the directory promised.
    private static func contents(of entry: Entry, handle: FileHandle, fileSize: Int) -> Data? {
        let limit = AppIdentifierReader.maximumEntryByteCount
        guard entry.flags & 0x1 == 0,
              entry.compressedSize <= limit, entry.uncompressedSize <= limit,
              let header = read(handle, at: entry.localHeaderOffset, count: 30, fileSize: fileSize),
              header.u32(0) == 0x0403_4B50,
              let nameLength = header.u16(26), let extraLength = header.u16(28)
        else { return nil }
        let dataOffset = entry.localHeaderOffset + 30 + nameLength + extraLength
        guard let stored = read(handle, at: dataOffset, count: entry.compressedSize, fileSize: fileSize) else {
            return nil
        }
        switch entry.method {
        case 0:
            return entry.compressedSize == entry.uncompressedSize ? Data(stored.bytes) : nil
        case 8:
            return inflate(stored.bytes, expected: entry.uncompressedSize)
        default:
            return nil
        }
    }

    private static func readDirectory(handle: FileHandle, fileSize: Int) -> [Entry]? {
        // The end record is 22 bytes and a comment of at most 65 535.
        let tailLength = min(fileSize, 22 + 0xFFFF)
        guard tailLength >= 22,
              let tail = read(handle, at: fileSize - tailLength, count: tailLength, fileSize: fileSize)
        else { return nil }
        var recordStart: Int?
        var candidate = tailLength - 22
        while candidate >= 0 {
            if tail.u32(candidate) == 0x0605_4B50, let comment = tail.u16(candidate + 20),
               candidate + 22 + comment <= tailLength {
                recordStart = candidate
                break
            }
            candidate -= 1
        }
        guard let recordStart,
              let disk = tail.u16(recordStart + 4), let directoryDisk = tail.u16(recordStart + 6),
              disk == 0, directoryDisk == 0,
              let count = tail.u16(recordStart + 10), count != 0xFFFF,
              let directorySize = tail.u32(recordStart + 12), directorySize != 0xFFFF_FFFF,
              let directoryOffset = tail.u32(recordStart + 16), directoryOffset != 0xFFFF_FFFF,
              directorySize <= AppIdentifierReader.maximumDirectoryByteCount
        else { return nil }
        let recordOffset = fileSize - tailLength + recordStart
        let shift = recordOffset - directorySize - directoryOffset
        guard shift >= 0,
              let directory = read(handle, at: directoryOffset + shift, count: directorySize, fileSize: fileSize)
        else { return nil }

        var entries: [Entry] = []
        var position = 0
        for _ in 0..<count {
            guard directory.u32(position) == 0x0201_4B50,
                  let flags = directory.u16(position + 8),
                  let method = directory.u16(position + 10),
                  let compressed = directory.u32(position + 20),
                  let uncompressed = directory.u32(position + 24),
                  let nameLength = directory.u16(position + 28),
                  let extraLength = directory.u16(position + 30),
                  let commentLength = directory.u16(position + 32),
                  let offset = directory.u32(position + 42),
                  let name = directory.slice(position + 46, nameLength)
            else { return nil }
            entries.append(Entry(
                name: String(decoding: name, as: UTF8.self),
                method: method,
                flags: flags,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: offset + shift
            ))
            position += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    private static func read(_ handle: FileHandle, at offset: Int, count: Int, fileSize: Int) -> Bytes? {
        guard offset >= 0, count >= 0, offset <= fileSize, count <= fileSize - offset else { return nil }
        if count == 0 { return Bytes([]) }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: count), data.count == count
        else { return nil }
        return Bytes([UInt8](data))
    }

    /// Raw deflate, the stream zip stores and `COMPRESSION_ZLIB` reads. One
    /// spare byte in the buffer tells a stream that runs long from one that
    /// fits.
    private static func inflate(_ stored: [UInt8], expected: Int) -> Data? {
        if expected == 0 { return Data() }
        guard !stored.isEmpty else { return nil }
        var output = [UInt8](repeating: 0, count: expected + 1)
        let written = output.withUnsafeMutableBufferPointer { destination in
            stored.withUnsafeBufferPointer { source in
                compression_decode_buffer(
                    destination.baseAddress!, destination.count,
                    source.baseAddress!, source.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == expected else { return nil }
        return Data(output.prefix(expected))
    }
}

/// Bounds-checked little-endian reads over a byte array: every read past
/// the end is `nil`, so a broken file can only ever give no answer.
private struct Bytes {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }

    func u8(_ offset: Int) -> Int? {
        guard offset >= 0, offset < bytes.count else { return nil }
        return Int(bytes[offset])
    }

    func u16(_ offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 2 else { return nil }
        return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    func u32(_ offset: Int) -> Int? {
        guard offset >= 0, offset <= bytes.count - 4 else { return nil }
        return (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
    }

    func slice(_ offset: Int, _ length: Int) -> ArraySlice<UInt8>? {
        guard offset >= 0, length >= 0, offset <= bytes.count, length <= bytes.count - offset else { return nil }
        return bytes[offset..<(offset + length)]
    }
}

// MARK: - Android binary XML

/// The compiled `AndroidManifest.xml` of an APK: a `RES_XML_TYPE` chunk
/// holding a string pool and the tree's nodes as chunks of their own.
///
/// Only what `aapt2 dump packagename` answers from is read: the first
/// `RES_XML_START_ELEMENT_TYPE` node, which must be `manifest`, and its
/// `package` attribute in no namespace, by its raw string or its typed
/// string value.
private enum BinaryManifest {
    private static let xmlType = 0x0003
    private static let stringPoolType = 0x0001
    private static let startElementType = 0x0102
    private static let noIndex = 0xFFFF_FFFF
    private static let stringValueType = 0x03

    static func package(in raw: [UInt8]) -> String? {
        let data = Bytes(raw)
        guard data.u16(0) == xmlType,
              let headerSize = data.u16(2), headerSize >= 8,
              let total = data.u32(4), total >= headerSize, total <= data.count
        else { return nil }
        var pool: StringPool?
        var position = headerSize
        while position <= total - 8 {
            guard let type = data.u16(position),
                  let chunkHeaderSize = data.u16(position + 2),
                  let size = data.u32(position + 4),
                  chunkHeaderSize >= 8, size >= chunkHeaderSize, size <= total - position
            else { return nil }
            switch type {
            case stringPoolType where pool == nil:
                guard let parsed = StringPool(data, at: position, headerSize: chunkHeaderSize, size: size) else {
                    return nil
                }
                pool = parsed
            case startElementType:
                guard let pool else { return nil }
                return manifestPackage(data, at: position, headerSize: chunkHeaderSize, size: size, pool: pool)
            default:
                break
            }
            position += size
        }
        return nil
    }

    private static func manifestPackage(
        _ data: Bytes,
        at start: Int,
        headerSize: Int,
        size: Int,
        pool: StringPool
    ) -> String? {
        let end = start + size
        let ext = start + headerSize
        guard ext + 20 <= end,
              let name = data.u32(ext + 4), pool.string(name) == "manifest",
              let attributeStart = data.u16(ext + 8),
              let attributeSize = data.u16(ext + 10), attributeSize >= 20,
              let attributeCount = data.u16(ext + 12)
        else { return nil }
        for index in 0..<attributeCount {
            let attribute = ext + attributeStart + index * attributeSize
            guard attribute + 20 <= end,
                  let namespace = data.u32(attribute),
                  let attributeName = data.u32(attribute + 4),
                  let rawValue = data.u32(attribute + 8),
                  let dataType = data.u8(attribute + 15),
                  let value = data.u32(attribute + 16)
            else { return nil }
            guard namespace == noIndex, pool.string(attributeName) == "package" else { continue }
            if rawValue != noIndex { return pool.string(rawValue) }
            return dataType == stringValueType ? pool.string(value) : nil
        }
        return nil
    }
}

/// `ResStringPool`: offsets into a run of strings, each UTF-16 with a
/// 16-bit length or, with `UTF8_FLAG`, UTF-8 behind two short lengths.
private struct StringPool {
    private static let utf8Flag = 0x100

    private let data: Bytes
    private let count: Int
    private let offsets: Int
    private let strings: Int
    private let end: Int
    private let utf8: Bool

    init?(_ data: Bytes, at start: Int, headerSize: Int, size: Int) {
        guard headerSize >= 28,
              let count = data.u32(start + 8),
              let flags = data.u32(start + 16),
              let stringsStart = data.u32(start + 20),
              count <= (size - headerSize) / 4,
              stringsStart <= size
        else { return nil }
        self.data = data
        self.count = count
        self.offsets = start + headerSize
        self.strings = start + stringsStart
        self.end = start + size
        self.utf8 = flags & Self.utf8Flag != 0
    }

    func string(_ index: Int) -> String? {
        guard index >= 0, index < count, let offset = data.u32(offsets + 4 * index) else { return nil }
        let position = strings + offset
        guard position < end else { return nil }
        return utf8 ? utf8String(at: position) : utf16String(at: position)
    }

    private func utf8String(at start: Int) -> String? {
        // The length in UTF-16 units, then in bytes, each one byte or two
        // with the high bit set on the first.
        guard let (_, afterUnits) = shortLength(at: start),
              let (byteCount, afterBytes) = shortLength(at: afterUnits),
              afterBytes + byteCount <= end,
              let bytes = data.slice(afterBytes, byteCount)
        else { return nil }
        return String(bytes: bytes, encoding: .utf8)
    }

    private func shortLength(at position: Int) -> (Int, Int)? {
        guard let first = data.u8(position) else { return nil }
        if first & 0x80 == 0 { return (first, position + 1) }
        guard let second = data.u8(position + 1) else { return nil }
        return ((first & 0x7F) << 8 | second, position + 2)
    }

    private func utf16String(at start: Int) -> String? {
        guard let first = data.u16(start) else { return nil }
        var length = first
        var position = start + 2
        if first & 0x8000 != 0 {
            guard let second = data.u16(position) else { return nil }
            length = (first & 0x7FFF) << 16 | second
            position += 2
        }
        guard length <= (end - position) / 2 else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(length)
        for index in 0..<length {
            guard let unit = data.u16(position + 2 * index) else { return nil }
            units.append(UInt16(unit))
        }
        return String(decoding: units, as: UTF16.self)
    }
}

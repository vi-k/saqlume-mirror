#if canImport(Compression)
import Compression
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The archives here are built byte by byte in the test, the way `zip`,
/// Xcode and aapt2 lay them out, so no binary fixture rides in the tree and
/// every case says exactly which bytes it reads.
final class AppIdentifierReaderTests: XCTestCase {
    func testAppBundleIdentifier() throws {
        let app = try directory().appendingPathComponent("Runner.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try infoPlist("com.example.runner").write(to: app.appendingPathComponent("Info.plist"))

        XCTAssertEqual(AppIdentifierReader.identifier(of: app), "com.example.runner")
    }

    func testIpaIdentifier() throws {
        let ipa = try directory().appendingPathComponent("Runner.ipa")
        try ZipBuilder()
            .adding("Payload/", Data(), deflated: false)
            .adding("Payload/Runner.app/Frameworks/X.framework/Info.plist", try infoPlist("com.example.framework"))
            .adding("Payload/Runner.app/Runner", Data(repeating: 0xCF, count: 4096))
            .adding("Payload/Runner.app/Info.plist", try infoPlist("com.example.ipa"))
            .data()
            .write(to: ipa)

        XCTAssertEqual(AppIdentifierReader.identifier(of: ipa), "com.example.ipa")
    }

    func testApkPackageUtf16Pool() throws {
        let apk = try directory().appendingPathComponent("app.apk")
        try ZipBuilder()
            .adding("classes.dex", Data(repeating: 0x64, count: 2048))
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.utf16", utf8: false).data())
            .adding("resources.arsc", Data(repeating: 0x02, count: 512), deflated: false)
            .data()
            .write(to: apk)

        XCTAssertEqual(AppIdentifierReader.identifier(of: apk), "com.example.utf16")
    }

    func testApkPackageUtf8Pool() throws {
        let apk = try directory().appendingPathComponent("app.apk")
        try ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.utf8", utf8: true).data(), deflated: false)
            .data()
            .write(to: apk)

        XCTAssertEqual(AppIdentifierReader.identifier(of: apk), "com.example.utf8")
    }

    /// A build reached through a symbolic link reads, as Python's `is_file`
    /// follows links.
    func testSymlinkedApkReads() throws {
        let root = try directory()
        let apk = root.appendingPathComponent("app-release.apk")
        try ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.linked", utf8: true).data())
            .data()
            .write(to: apk)
        let link = root.appendingPathComponent("latest.apk")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: apk)

        XCTAssertEqual(AppIdentifierReader.identifier(of: link), "com.example.linked")
    }

    /// A manifest whose first element is not `manifest` names no package,
    /// even when a `package` attribute stands on it.
    func testApkWhoseFirstElementIsNotManifestGivesNil() throws {
        let apk = try directory().appendingPathComponent("app.apk")
        try ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.a", utf8: false, element: "application").data())
            .data()
            .write(to: apk)

        XCTAssertNil(AppIdentifierReader.identifier(of: apk))
    }

    func testBrokenZipGivesNil() throws {
        let root = try directory()
        let good = ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.a", utf8: false).data())
            .data()

        let garbage = root.appendingPathComponent("garbage.apk")
        try Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }).write(to: garbage)
        XCTAssertNil(AppIdentifierReader.identifier(of: garbage))

        let truncated = root.appendingPathComponent("truncated.apk")
        try good.prefix(good.count / 2).write(to: truncated)
        XCTAssertNil(AppIdentifierReader.identifier(of: truncated))

        // The deflate stream itself is garbled; the directory still says it is whole.
        var corrupted = good
        let start = 30 + "AndroidManifest.xml".utf8.count
        for index in start..<(start + 16) { corrupted[index] ^= 0xFF }
        let corruptedURL = root.appendingPathComponent("corrupted.apk")
        try corrupted.write(to: corruptedURL)
        XCTAssertNil(AppIdentifierReader.identifier(of: corruptedURL))

        let noManifest = root.appendingPathComponent("empty.apk")
        try ZipBuilder().adding("classes.dex", Data(count: 10)).data().write(to: noManifest)
        XCTAssertNil(AppIdentifierReader.identifier(of: noManifest))

        let ipaWithoutPayload = root.appendingPathComponent("Runner.ipa")
        try ZipBuilder().adding("Runner.app/Info.plist", try infoPlist("com.example.a")).data().write(to: ipaWithoutPayload)
        XCTAssertNil(AppIdentifierReader.identifier(of: ipaWithoutPayload))

        let notAManifest = root.appendingPathComponent("text.apk")
        try ZipBuilder().adding("AndroidManifest.xml", Data("<manifest package=\"a\"/>".utf8)).data().write(to: notAManifest)
        XCTAssertNil(AppIdentifierReader.identifier(of: notAManifest))
    }

    func testMissingFileGivesNil() throws {
        let root = try directory()
        for name in ["missing.apk", "missing.ipa", "Missing.app"] {
            XCTAssertNil(AppIdentifierReader.identifier(of: root.appendingPathComponent(name)), name)
        }
        let appWithoutPlist = root.appendingPathComponent("Empty.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appWithoutPlist, withIntermediateDirectories: true)
        XCTAssertNil(AppIdentifierReader.identifier(of: appWithoutPlist))
    }

    /// Only the three suffixes are read, as the Python's `app_id`.
    func testOtherSuffixGivesNil() throws {
        let zip = try directory().appendingPathComponent("app.zip")
        try ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.a", utf8: false).data())
            .data()
            .write(to: zip)

        XCTAssertNil(AppIdentifierReader.identifier(of: zip))
    }

    func testEntryOverEightMegabytesGivesNil() throws {
        let ipa = try directory().appendingPathComponent("Runner.ipa")
        var plist = try infoPlist("com.example.big")
        plist.append(Data(repeating: 0x20, count: AppIdentifierReader.maximumEntryByteCount + 1 - plist.count))
        try ZipBuilder().adding("Payload/Runner.app/Info.plist", plist).data().write(to: ipa)

        XCTAssertNil(AppIdentifierReader.identifier(of: ipa))
    }

    func testFileOverFiveHundredTwelveMegabytesGivesNil() throws {
        let apk = try directory().appendingPathComponent("app.apk")
        try writeArchive(after: AppIdentifierReader.maximumFileByteCount, to: apk)

        XCTAssertNil(AppIdentifierReader.identifier(of: apk))
    }

    /// The same layout with a short hole reads, so the case above fails on
    /// the size and not on an archive that starts past its file's front.
    func testArchiveAfterLeadingBytesReads() throws {
        let apk = try directory().appendingPathComponent("app.apk")
        try writeArchive(after: 1024, to: apk)

        XCTAssertEqual(AppIdentifierReader.identifier(of: apk), "com.example.a")
    }

    /// A hole of `offset` bytes, sparse on APFS, then an archive whose
    /// offsets count from the file's front, as a self-extracting zip's do.
    private func writeArchive(after offset: Int, to url: URL) throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: ZipBuilder(baseOffset: offset)
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.a", utf8: false).data())
            .data())
        try handle.close()
    }

    // MARK: - Hostile and unusual archives

    func testStringPoolCountPastTheChunkGivesNil() throws {
        let manifest = patched(
            AxmlBuilder(package: "com.example.a", utf8: false).data(),
            at: AxmlBuilder.stringCountOffset, 0x00FF_FFFF
        )
        XCTAssertNil(AppIdentifierReader.identifier(of: try apk(manifest)))
    }

    func testStringOffsetPastTheChunkGivesNil() throws {
        for utf8 in [false, true] {
            let manifest = patched(
                AxmlBuilder(package: "com.example.a", utf8: utf8).data(),
                at: AxmlBuilder.stringOffsetOffset(AxmlBuilder.packageValueIndex), 0x0010_0000
            )
            XCTAssertNil(AppIdentifierReader.identifier(of: try apk(manifest)), "utf8: \(utf8)")
        }
    }

    func testLongStringLengthsRead() throws {
        for utf8 in [false, true] {
            let manifest = AxmlBuilder(package: "com.example.long", utf8: utf8, longLengths: true).data()
            XCTAssertEqual(AppIdentifierReader.identifier(of: try apk(manifest)), "com.example.long", "utf8: \(utf8)")
        }
    }

    /// A deflate stream that inflates past the size its headers declare is
    /// a zip bomb's shape: nothing is read, however small the claim.
    func testDeflateLongerThanDeclaredGivesNil() throws {
        let manifest = AxmlBuilder(package: "com.example.a", utf8: false).data()
        let url = try directory().appendingPathComponent("bomb.apk")
        try ZipBuilder()
            .adding("AndroidManifest.xml", manifest, declaredSize: manifest.count - 1)
            .data()
            .write(to: url)
        XCTAssertNil(AppIdentifierReader.identifier(of: url))

        let ipa = try directory().appendingPathComponent("bomb.ipa")
        try ZipBuilder()
            .adding("Payload/Runner.app/Info.plist", Data(repeating: 0x20, count: 1_000_000), declaredSize: 16)
            .data()
            .write(to: ipa)
        XCTAssertNil(AppIdentifierReader.identifier(of: ipa))
    }

    func testEncryptedEntryGivesNil() throws {
        let url = try directory().appendingPathComponent("locked.apk")
        try ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.a", utf8: false).data(), flags: 0x1)
            .data()
            .write(to: url)
        XCTAssertNil(AppIdentifierReader.identifier(of: url))
    }

    /// Bytes in front of an archive whose offsets count from its own start,
    /// as a self-extracting stub leaves them: the reader shifts the offsets
    /// by the gap the end record reveals, as Python's `zipfile` does.
    func testPrefixedArchiveReads() throws {
        let url = try directory().appendingPathComponent("prefixed.apk")
        var data = Data(repeating: 0x5A, count: 1000)
        data.append(ZipBuilder()
            .adding("AndroidManifest.xml", AxmlBuilder(package: "com.example.prefixed", utf8: false).data())
            .data())
        try data.write(to: url)

        XCTAssertEqual(AppIdentifierReader.identifier(of: url), "com.example.prefixed")
    }

    /// An id read from a build must have an id's shape, the same check the
    /// parser holds a command's id to.
    func testIdOfAnotherShapeGivesNil() throws {
        for package in ["com.a/../x", "a b", ".hidden", "-x", String(repeating: "a", count: 201)] {
            // UTF-16, whose short length runs to 0x7FFF, so the 201 fits.
            let manifest = AxmlBuilder(package: package, utf8: false).data()
            XCTAssertNil(AppIdentifierReader.identifier(of: try apk(manifest)), package)
        }
        let app = try directory().appendingPathComponent("Runner.app", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try infoPlist("com.example/x").write(to: app.appendingPathComponent("Info.plist"))
        XCTAssertNil(AppIdentifierReader.identifier(of: app))

        XCTAssertTrue(AppIdentifierReader.isAppIdentifier("com.example.app-name_2"))
        XCTAssertTrue(AppIdentifierReader.isAppIdentifier(String(repeating: "a", count: 200)))
        XCTAssertFalse(AppIdentifierReader.isAppIdentifier(""))
        XCTAssertFalse(AppIdentifierReader.isAppIdentifier("2>"))
    }

    private func apk(_ manifest: Data) throws -> URL {
        let url = try directory().appendingPathComponent("app.apk")
        try ZipBuilder().adding("AndroidManifest.xml", manifest).data().write(to: url)
        return url
    }

    private func patched(_ data: Data, at offset: Int, _ value: UInt32) -> Data {
        var copy = data
        copy.replaceSubrange(offset..<(offset + 4), with: le32(value))
        return copy
    }

    // MARK: - Builders

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-app-id-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func infoPlist(_ identifier: String) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundleName": "Runner"],
            format: .binary,
            options: 0
        )
    }
}

/// A zip archive as `zip` writes one: local headers with the data, then the
/// central directory, then its end record. Deflated entries are raw deflate,
/// the stream `COMPRESSION_ZLIB` reads and writes.
private struct ZipBuilder {
    private struct Entry {
        let name: String
        let data: Data
        let deflated: Bool
        let flags: UInt16
        let declaredSize: Int?
    }

    private var entries: [Entry] = []
    private let baseOffset: Int

    init(baseOffset: Int = 0) {
        self.baseOffset = baseOffset
    }

    /// `flags` and `declaredSize` (the uncompressed size the headers claim)
    /// let a case lie about an entry the way a hostile archive would.
    func adding(
        _ name: String,
        _ data: Data,
        deflated: Bool = true,
        flags: UInt16 = 0,
        declaredSize: Int? = nil
    ) -> ZipBuilder {
        var copy = self
        copy.entries.append(Entry(name: name, data: data, deflated: deflated, flags: flags, declaredSize: declaredSize))
        return copy
    }

    func data() -> Data {
        var body = Data()
        var directory = Data()
        for entry in entries {
            let stored = entry.deflated ? deflate(entry.data) : entry.data
            let name = Data(entry.name.utf8)
            let offset = baseOffset + body.count
            let method: UInt16 = entry.deflated ? 8 : 0
            let size = UInt32(entry.declaredSize ?? entry.data.count)

            body.append(le32(0x0403_4B50))
            body.append(le16(20))
            body.append(le16(entry.flags))
            body.append(le16(method))
            body.append(le16(0))
            body.append(le16(0))
            body.append(le32(0))
            body.append(le32(UInt32(stored.count)))
            body.append(le32(size))
            body.append(le16(UInt16(name.count)))
            body.append(le16(0))
            body.append(name)
            body.append(stored)

            directory.append(le32(0x0201_4B50))
            directory.append(le16(0x031E))
            directory.append(le16(20))
            directory.append(le16(entry.flags))
            directory.append(le16(method))
            directory.append(le16(0))
            directory.append(le16(0))
            directory.append(le32(0))
            directory.append(le32(UInt32(stored.count)))
            directory.append(le32(size))
            directory.append(le16(UInt16(name.count)))
            directory.append(le16(0))
            directory.append(le16(0))
            directory.append(le16(0))
            directory.append(le16(0))
            directory.append(le32(0))
            directory.append(le32(UInt32(offset)))
            directory.append(name)
        }
        var out = body
        out.append(directory)
        out.append(le32(0x0605_4B50))
        out.append(le16(0))
        out.append(le16(0))
        out.append(le16(UInt16(entries.count)))
        out.append(le16(UInt16(entries.count)))
        out.append(le32(UInt32(directory.count)))
        out.append(le32(UInt32(baseOffset + body.count)))
        out.append(le16(0))
        return out
    }

    private func deflate(_ data: Data) -> Data {
        let capacity = data.count + 1024
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        precondition(written > 0, "deflate failed")
        return out.prefix(written)
    }
}

/// A compiled `AndroidManifest.xml` as aapt2 lays it out: the XML chunk
/// holding a string pool, a resource map, the `android` namespace and the
/// first element with `versionCode`, `versionName` and then `package`, the
/// order aapt2 writes them in.
///
/// `longLengths` writes every string length in its long form (UTF-16: two
/// units, the first with 0x8000 set; UTF-8: two bytes, the first with 0x80
/// set), which aapt2 uses only past 0x7FFF and 0x7F but a reader must take
/// at any length.
private struct AxmlBuilder {
    let package: String
    let utf8: Bool
    var element = "manifest"
    var longLengths = false

    /// Where the pool's string count and offsets sit in `data()`: the file
    /// header is 8 bytes, the pool's own header 28.
    static let stringCountOffset = 8 + 8
    static func stringOffsetOffset(_ index: Int) -> Int { 8 + 28 + 4 * index }
    /// The index of the package value in the pool.
    static let packageValueIndex = 7

    func data() -> Data {
        let strings = ["versionCode", "versionName", "package", "android",
                       "http://schemas.android.com/apk/res/android", element, "1.0", package]
        let index = { (value: String) in UInt32(strings.firstIndex(of: value)!) }

        var chunks = Data()
        chunks.append(stringPool(strings))
        chunks.append(chunk(type: 0x0180, headerSize: 8, body: le32(0x0101_021B) + le32(0x0101_021C)))
        chunks.append(chunk(
            type: 0x0100, headerSize: 16,
            body: le32(1) + le32(0xFFFF_FFFF) + le32(index("android")) + le32(index("http://schemas.android.com/apk/res/android"))
        ))

        let android = index("http://schemas.android.com/apk/res/android")
        var attributes = Data()
        attributes.append(attribute(namespace: android, name: index("versionCode"), raw: 0xFFFF_FFFF, type: 0x10, data: 1))
        attributes.append(attribute(namespace: android, name: index("versionName"), raw: index("1.0"), type: 0x03, data: index("1.0")))
        attributes.append(attribute(namespace: 0xFFFF_FFFF, name: index("package"), raw: index(package), type: 0x03, data: index(package)))
        var node = Data()
        node.append(le32(1))
        node.append(le32(0xFFFF_FFFF))
        node.append(le32(0xFFFF_FFFF))
        node.append(le32(index(element)))
        node.append(le16(20))
        node.append(le16(20))
        node.append(le16(3))
        node.append(le16(0))
        node.append(le16(0))
        node.append(le16(0))
        node.append(attributes)
        chunks.append(chunk(type: 0x0102, headerSize: 16, body: node))

        return le16(0x0003) + le16(8) + le32(UInt32(8 + chunks.count)) + chunks
    }

    private func attribute(namespace: UInt32, name: UInt32, raw: UInt32, type: UInt8, data: UInt32) -> Data {
        le32(namespace) + le32(name) + le32(raw) + le16(8) + Data([0, type]) + le32(data)
    }

    private func stringPool(_ strings: [String]) -> Data {
        var offsets = Data()
        var bytes = Data()
        for string in strings {
            offsets.append(le32(UInt32(bytes.count)))
            if utf8 {
                for length in [string.utf16.count, string.utf8.count] {
                    if longLengths {
                        bytes.append(UInt8(0x80 | (length >> 8)))
                        bytes.append(UInt8(length & 0xFF))
                    } else {
                        bytes.append(UInt8(length))
                    }
                }
                bytes.append(contentsOf: Array(string.utf8))
                bytes.append(0)
            } else {
                let length = string.utf16.count
                if longLengths {
                    bytes.append(le16(UInt16(0x8000 | (length >> 16))))
                    bytes.append(le16(UInt16(length & 0xFFFF)))
                } else {
                    bytes.append(le16(UInt16(length)))
                }
                for unit in string.utf16 { bytes.append(le16(unit)) }
                bytes.append(le16(0))
            }
        }
        while bytes.count % 4 != 0 { bytes.append(0) }
        let headerSize = 28
        let stringsStart = headerSize + offsets.count
        let flags: UInt32 = utf8 ? 0x100 : 0
        let header = le32(UInt32(strings.count)) + le32(0) + le32(flags) + le32(UInt32(stringsStart)) + le32(0)
        return chunk(type: 0x0001, headerSize: UInt16(headerSize), body: header + offsets + bytes)
    }

    private func chunk(type: UInt16, headerSize: UInt16, body: Data) -> Data {
        le16(type) + le16(headerSize) + le32(UInt32(8 + body.count)) + body
    }
}

private func le16(_ value: UInt16) -> Data {
    Data([UInt8(value & 0xFF), UInt8(value >> 8)])
}

private func le32(_ value: UInt32) -> Data {
    Data((0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) })
}

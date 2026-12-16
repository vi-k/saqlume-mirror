#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The portable digests name files on disk on Linux, so they must give the
/// bytes CryptoKit gives on a Mac: FIPS 180-4's vectors on both systems,
/// CryptoKit itself on random input where it exists.
final class PortableDigestTests: XCTestCase {
    private func hex<C: Sequence>(_ digest: C) -> String where C.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    func testSHA256Vectors() {
        XCTAssertEqual(
            hex(PortableSHA256.hash(data: Data())),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(
            hex(PortableSHA256.hash(data: Data("abc".utf8))),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            hex(PortableSHA256.hash(data: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        XCTAssertEqual(
            hex(PortableSHA256.hash(data: Data(repeating: 0x61, count: 1_000_000))),
            "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    func testSHA1Vectors() {
        XCTAssertEqual(hex(PortableSHA1.hash(data: Data())), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        XCTAssertEqual(hex(PortableSHA1.hash(data: Data("abc".utf8))), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(
            hex(PortableSHA1.hash(data: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))),
            "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
        XCTAssertEqual(
            hex(PortableSHA1.hash(data: Data(repeating: 0x61, count: 1_000_000))),
            "34aa973cd4c4daa4f61eeb2bdbad27316534016f")
    }

    /// A git blob id, as the tracker archive computes it.
    func testSHA1GitBlob() {
        var hasher = PortableSHA1()
        hasher.update(data: Data("blob 6\0hello\n".utf8))
        XCTAssertEqual(hex(hasher.finalize()), "ce013625030ba8dba906f756967f9e9ca394464a")
    }

    /// Fed in pieces that cross block boundaries, the digest is the one of the whole.
    func testPiecesGiveTheWhole() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let length = Int.random(in: 0...300, using: &generator)
            let bytes = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            var sha256 = PortableSHA256()
            var sha1 = PortableSHA1()
            var start = 0
            while start < bytes.count {
                let end = min(bytes.count, start + Int.random(in: 1...70, using: &generator))
                sha256.update(data: bytes[start..<end])
                sha1.update(data: bytes[start..<end])
                start = end
            }
            XCTAssertEqual(sha256.finalize(), PortableSHA256.hash(data: bytes))
            XCTAssertEqual(sha1.finalize(), PortableSHA1.hash(data: bytes))
        }
    }

    /// `finalize` leaves the hasher as it was, as CryptoKit's does.
    func testFinalizeLeavesTheHasher() {
        var hasher = PortableSHA256()
        hasher.update(data: Data("ab".utf8))
        _ = hasher.finalize()
        hasher.update(data: Data("c".utf8))
        XCTAssertEqual(hex(hasher.finalize()), hex(PortableSHA256.hash(data: Data("abc".utf8))))
    }

    #if os(macOS)
    func testMatchesCryptoKit() {
        var generator = SystemRandomNumberGenerator()
        for length in Array(0...130) + [1000, 4095, 4096, 65_537] {
            let bytes = Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) })
            XCTAssertEqual(hex(PortableSHA256.hash(data: bytes)), hex(CryptoKit.SHA256.hash(data: bytes)), "\(length)")
            XCTAssertEqual(hex(PortableSHA1.hash(data: bytes)), hex(Insecure.SHA1.hash(data: bytes)), "\(length)")
        }
    }
    #endif
}

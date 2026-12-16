#if !canImport(CryptoKit)
/// CryptoKit's names over the portable digests, where CryptoKit is missing.
/// The code hashes through `SHA256` and `Insecure.SHA1` on macOS and must not
/// change for Linux; `PortableDigest.swift` says why the bytes must match.
public typealias SHA256 = PortableSHA256

public enum Insecure {
    public typealias SHA1 = PortableSHA1
}
#endif

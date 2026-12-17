#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Linux executables carry no code signature: nothing is taken for signed.
/// The recognizer asks `LinuxFileTrust` instead (task 109).
struct LinuxSignatureProvider: ExecutableSignatureProviding {
    func signature(forExecutableAt path: String) throws -> ExecutableSignature? { nil }
}

/// A file trusted for an agent's on Linux: a regular file, not a link,
/// owned by the helper's user or root, and written by nobody else — neither
/// the group nor others may write it (task 109).
struct LinuxFileTrust: ExecutableTrust {
    var owner: uid_t = geteuid()

    func provenance(ofExecutableAt path: String) throws -> ExecutableProvenance? {
        var status = stat()
        guard lstat(path, &status) == 0 else { return nil }
        return Self.trusts(status, owner: owner) ? .trustedFile : nil
    }

    static func trusts(_ status: stat, owner: uid_t) -> Bool {
        status.st_mode & S_IFMT == S_IFREG
            && (status.st_uid == owner || status.st_uid == 0)
            && status.st_mode & (S_IWGRP | S_IWOTH) == 0
    }
}
#endif

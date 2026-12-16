#if os(Linux)
/// Linux executables carry no code signature; how an agent is told from its
/// impostor there is task 109's. Nothing is taken for signed.
struct LinuxSignatureProvider: ExecutableSignatureProviding {
    func signature(forExecutableAt path: String) throws -> ExecutableSignature? { nil }
}
#endif

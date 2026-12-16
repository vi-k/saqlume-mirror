#if os(Linux)
/// Whether the machine has a resolver is not read yet (task 109): «unknown».
struct LinuxNameService: NameServiceReading {
    func hasNameService() -> Bool? { nil }
}
#endif

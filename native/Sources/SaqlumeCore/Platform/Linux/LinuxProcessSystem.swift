#if os(Linux)
/// No process table yet: task 109 reads `/proc`. The helper sees no
/// processes, so it recognizes no agents and stops none.
struct LinuxProcessSystem: LibprocSystemCalling {
    func listProcessIDs() throws -> [Int32] { [] }
    func processMetadata(pid: Int32) throws -> LibprocProcessMetadata? { nil }
    func processDetails(for metadata: LibprocProcessMetadata) throws -> LibprocProcessDetails? { nil }
}

/// No per-process readings yet: task 109 reads `/proc/<pid>`.
struct LinuxRunTimes: RunTimeReading {
    func times(of identity: ProcessIdentity) -> RunTimes? { nil }
}

struct LinuxOpenFileIDs: OpenFileIDReading {
    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID> { [] }
}

struct LinuxLocalConnections: LocalConnectionReading {
    func connections(of identity: ProcessIdentity) -> LocalConnections { LocalConnections() }
}

struct LinuxProcessStarts: ProcessStartReading {
    func startTime(of pid: Int32) -> ProcessStart? { nil }
}
#endif

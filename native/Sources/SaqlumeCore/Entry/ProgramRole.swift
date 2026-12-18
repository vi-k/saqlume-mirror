import Foundation

/// Which of Saqlume's native programs a process is, by the name it was
/// started under (task 109).
///
/// On Linux the four programs ship as one static binary, `saqlume-helper`,
/// with the others as links to it: one Swift runtime instead of four. The
/// name the process was started by — the last component of `argv[0]` —
/// picks the role. macOS still builds four programs; each calls its role
/// directly and never comes here.
public enum ProgramRole: Equatable, Sendable {
    case helper
    case hook
    case mcp
    case run

    /// The binary's own name: the helper role. `saqlume` is the window's.
    public static let helperName = "saqlume-helper"

    /// Every name the binary answers to, with its role. `saqlume-run-routine`
    /// and its name before task 393, `saqlume-run-periodic`, are the MCP role:
    /// `RoutineRunCommand` tells them apart by the same names.
    public static let names: [(name: String, role: ProgramRole)] = [
        (helperName, .helper),
        ("saqlume-hook", .hook),
        ("saqlume-mcp", .mcp),
        (RoutineRunCommand.name, .mcp),
        (RoutineRunCommand.formerName, .mcp),
        ("saqlume-run", .run),
    ]

    /// The role for a process started as `argv0`; nil for a name not in
    /// `names`.
    public init?(argv0: String) {
        let name = (argv0 as NSString).lastPathComponent
        guard let role = Self.names.first(where: { $0.name == name })?.role else { return nil }
        self = role
    }

    /// The exit code for a name not in `names`: `EX_USAGE`.
    public static let unknownNameExit: Int32 = 64

    /// What the binary says to standard error when started by a name not in
    /// `names`.
    public static func unknownNameMessage(argv0: String) -> String {
        let name = (argv0 as NSString).lastPathComponent
        let known = names.map(\.name).joined(separator: ", ")
        return "\(name): not a name of saqlume-helper; start it as one of: \(known)\n"
    }
}

/// The entry of the one binary: picks the role by `argv[0]` and runs it;
/// never returns.
public enum MultiCallEntry {
    public static func run(commandLine: [String]) async -> Never {
        let argv0 = commandLine.first ?? ""
        switch ProgramRole(argv0: argv0) {
        case .helper:
            // With arguments, one of its commands (task 110): install, status.
            if commandLine.count > 1 { HelperCommand.main(arguments: Array(commandLine.dropFirst())) }
            await HelperEntry.run()
        case .hook:
            HookEntry.run(arguments: Array(commandLine.dropFirst()))
        case .mcp:
            await MCPEntry.run(commandLine: commandLine)
        case .run:
            Libc.exit(SaqlumeRunMain.run(Array(commandLine.dropFirst())))
        case nil:
            FileHandle.standardError.write(Data(ProgramRole.unknownNameMessage(argv0: argv0).utf8))
            Libc.exit(ProgramRole.unknownNameExit)
        }
    }
}

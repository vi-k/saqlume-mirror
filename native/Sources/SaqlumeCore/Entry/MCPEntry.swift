#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The MCP role, `saqlume-mcp`, and under the link `saqlume-run-routine` (or
/// `saqlume-run-periodic`, its name before task 393) a routine's run; never
/// returns.
public enum MCPEntry {
    /// `commandLine` is the whole command line, the program's name first:
    /// the name tells the routine's run from the server.
    public static func run(commandLine: [String]) async -> Never {
        // An MCP client that went away mid-answer must end this process quietly, not
        // with a signal it reports as a crash.
        signal(SIGPIPE, SIG_IGN)

        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            Libc.exit(1)
        }
        let socketURL = applicationSupport
            .appendingPathComponent("Saqlume", isDirectory: true)
            .appendingPathComponent("run", isDirectory: true)
            .appendingPathComponent("helper.sock")

        // The same binary under the link `saqlume-run-routine`, or
        // `saqlume-run-periodic` as before task 393: a run of a routine asked for,
        // one line said, and the exit code.
        if let command = RoutineRunCommand(arguments: commandLine) {
            Libc.exit(command.run(directory: FileManager.default.currentDirectoryPath, socketURL: socketURL) { line, failed in
                let text = Data((line + "\n").utf8)
                (failed ? FileHandle.standardError : FileHandle.standardOutput).write(text)
            })
        }

        let server = MCPServer(socketURL: socketURL)

        let output = StandardOutputLines()

        // Asleep between polls; the helper is asked only once the client is ready.
        Task {
            while true {
                try? await Task.sleep(for: await server.nextPoll())
                output.write(await server.poll())
            }
        }

        // Each line is handled on its own, so that a capture waiting for the owner
        // holds nothing behind it. The client closing stdin is the end of the session;
        // the answers already under way are written before the process leaves.
        //
        // Split at the byte, not by `lines`: that also breaks at U+2028, which JSON
        // lets a string carry unescaped, and would cut such a message in two.
        let finished = await withTaskGroup(of: Void.self) { answers in
            var pending = Data()
            do {
                for try await byte in FileHandle.standardInput.bytes {
                    guard byte == UInt8(ascii: "\n") else {
                        pending.append(byte)
                        continue
                    }
                    let frame = pending
                    pending = Data()
                    guard frame.contains(where: { ![0x20, 0x09, 0x0D].contains($0) }) else { continue }
                    answers.addTask { output.write(await server.handle(frame)) }
                }
            } catch {
                return false
            }
            return true
        }
        Libc.exit(finished ? 0 : 1)
    }
}

/// Every frame is one line, and lines from answers handled side by side must
/// not interleave.
final class StandardOutputLines: @unchecked Sendable {
    private let lock = NSLock()

    func write(_ frames: [Data]) {
        guard !frames.isEmpty else { return }
        var text = Data()
        for frame in frames {
            text.append(frame)
            text.append(UInt8(ascii: "\n"))
        }
        lock.withLock { FileHandle.standardOutput.write(text) }
    }
}

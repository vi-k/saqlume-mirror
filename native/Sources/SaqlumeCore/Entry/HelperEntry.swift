#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Dispatch
import Foundation
#if canImport(os)
import os
#endif

/// The helper role: `SaqlumeHelper` on macOS, `saqlume-helper` on Linux.
public enum HelperEntry {
    private static let log = Logger(
        subsystem: "com.saqlume.Saqlume", category: "helper")

    /// The helper's whole life: started, run until SIGTERM or SIGINT, shut
    /// down; never returns.
    public static func run() async -> Never {
        #if !canImport(os)
        // Without the unified log the journal is standard error, which only
        // the helper may write to: the hook and the tools stay silent.
        LogOutput.openStandardError()
        #endif
        let termination = RuntimeTerminationSignal()
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        // A client that asks and leaves before its answer is written turns that
        // write into SIGPIPE, and the default disposition for it is death. The
        // dashboard reconnects exactly that way, so the helper died about once a
        // second and launchd respawned it into the same end. Every write here
        // already checks what it returns, which makes EPIPE the useful answer and
        // the signal nothing but a way to lose the process.
        signal(SIGPIPE, SIG_IGN)

        let signalQueue = DispatchQueue(label: "com.saqlume.helper.signals")
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: signalQueue)
        let interruptSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: signalQueue)
        for source in [termSource, interruptSource] {
            // This handler runs on `signalQueue`, so it must not inherit the main
            // actor from `main()`. An inheriting `Task` makes Swift check that it
            // is on the main executor, and that check traps the process on the
            // very signal it exists to handle: the helper died from every SIGTERM
            // instead of shutting down, leaving its socket and its write-ahead
            // log behind.
            source.setEventHandler { @Sendable in
                Task.detached { await termination.requestShutdown() }
            }
            source.resume()
        }

        do {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("Saqlume", isDirectory: true)
            let daemon = LiveHelperDaemon(
                baseDirectory: support,
                bundle: .main,
                termination: termination
            )
            let runtime = HelperRuntime(components: await daemon.components())
            try await runtime.start()
            // Samples land beside the settings, never in the logs the owner
            // exports: a sample is the helper's own business until someone
            // asks for it.
            let sampler = ThreadSampler(directory: support.appendingPathComponent("stalls", isDirectory: true))
            let pid = getpid()
            let stallWatch = HelperStallWatch(
                probe: { [daemon] in await daemon.heartbeat() },
                sample: { sampler.sample(pid: pid) }
            )
            stallWatch.start()
            await termination.wait()
            stallWatch.stop()
            await runtime.shutdown()
            termSource.cancel()
            interruptSource.cancel()
            if await runtime.status().shutdownFailure != nil {
                Libc.exit(EXIT_FAILURE)
            }
        } catch {
            // Said out loud before dying. A helper that exits with nothing but a
            // status leaves whoever is looking — the panel, launchd, the person
            // reading a log from another machine — with «it did not start» and
            // no second sentence. That silence cost a morning once already: the
            // one thing that told us what was wrong was a fatal error the Swift
            // runtime printed on its own. See
            // `docs/records/2026-09-09-helper-cannot-start-report.md`.
            Self.log.error(
                "the helper could not start: \(error.localizedDescription, privacy: .public)")
            FileHandle.standardError.write(
                Data("saqlume helper could not start: \(error)\n".utf8))
            termSource.cancel()
            interruptSource.cancel()
            Libc.exit(EXIT_FAILURE)
        }
        Libc.exit(EXIT_SUCCESS)
    }
}

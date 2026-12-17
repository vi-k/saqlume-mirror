#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import SaqlumeCore

// The logic is `SaqlumeRunMain`'s in SaqlumeCore, where the cases run it.
exit(SaqlumeRunMain.run(Array(CommandLine.arguments.dropFirst())))

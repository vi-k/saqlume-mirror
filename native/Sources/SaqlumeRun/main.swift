import Darwin
import SaqlumeCore

// The logic is `SaqlumeRunMain`'s in SaqlumeCore, where the cases run it.
exit(SaqlumeRunMain.run(Array(CommandLine.arguments.dropFirst())))

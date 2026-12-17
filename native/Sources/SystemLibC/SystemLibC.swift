// The C library of the system the package is built for, by one name.
//
// Code that has a method of its own named `close`, `read` or `send` reaches
// the C call by its module's name. glibc's module is `Glibc`, musl's (the
// static Linux SDK, task 109) `Musl`; `SystemLibC.close` is the one that was
// built, either way.
#if canImport(Darwin)
@_exported import Darwin
#elseif canImport(Glibc)
@_exported import Glibc
#elseif canImport(Musl)
@_exported import Musl
#endif

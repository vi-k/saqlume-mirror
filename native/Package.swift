// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SaqlumeNative",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SaqlumeHelper", targets: ["SaqlumeHelper"]),
        .executable(name: "saqlume-hook", targets: ["SaqlumeHook"]),
        .executable(name: "saqlume-mcp", targets: ["SaqlumeMCP"]),
        .executable(name: "saqlume-run", targets: ["SaqlumeRun"]),
        // Linux ships the four as this one binary, the others links to it
        // (task 109); macOS builds it too, and ships the four above.
        .executable(name: "saqlume-helper", targets: ["SaqlumeMultiCall"]),
    ],
    targets: [
        // On Linux the C libraries the helper links have no Swift module of
        // their own, and Glibc's module leaves out what glibc hides behind
        // `_GNU_SOURCE`: these three give them one. macOS takes SQLite3 and
        // its compression from the SDK and needs none of them.
        .systemLibrary(name: "SQLite3", pkgConfig: "sqlite3", providers: [.apt(["libsqlite3-dev"])]),
        .systemLibrary(name: "CZlib", pkgConfig: "zlib", providers: [.apt(["zlib1g-dev"])]),
        .target(name: "CSaqlumeLinux"),
        .target(name: "SystemLibC"),
        .target(
            name: "SaqlumeCore",
            dependencies: [
                .target(name: "SQLite3", condition: .when(platforms: [.linux])),
                .target(name: "CZlib", condition: .when(platforms: [.linux])),
                .target(name: "CSaqlumeLinux", condition: .when(platforms: [.linux])),
                .target(name: "SystemLibC", condition: .when(platforms: [.linux])),
            ],
            // The migrations are read from `BundledMigrations.swift`, which
            // `scripts/generate_migrations.sh` writes from these files. They
            // used to ship as a resource bundle, and a resource bundle has to
            // sit beside the application: nothing put it there, and the helper
            // died in the generated accessor on every machine but the one that
            // built it. See
            // `docs/records/2026-09-09-helper-cannot-start-report.md`.
            exclude: [
                "Persistence/Migrations",
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("CoreGraphics", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS])),
            ]
        ),
        .executableTarget(name: "SaqlumeHelper", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeHook", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeMCP", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeRun", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeMultiCall", dependencies: ["SaqlumeCore"]),
        // In the tests alone: takes the bundle's entry out of macOS's symbols
        // cache when a run ends (task 494). Empty on Linux.
        .target(name: "CSymbolsTidy", path: "Tests/CSymbolsTidy"),
        .testTarget(
            name: "SaqlumeCoreTests",
            dependencies: [
                "SaqlumeCore",
                .target(name: "CSymbolsTidy", condition: .when(platforms: [.macOS])),
            ]
        ),
    ]
)

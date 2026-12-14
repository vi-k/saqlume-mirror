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
    ],
    targets: [
        .target(
            name: "SaqlumeCore",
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
                .linkedFramework("IOKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(name: "SaqlumeHelper", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeHook", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeMCP", dependencies: ["SaqlumeCore"]),
        .executableTarget(name: "SaqlumeRun", dependencies: ["SaqlumeCore"]),
        .testTarget(name: "SaqlumeCoreTests", dependencies: ["SaqlumeCore"]),
    ]
)

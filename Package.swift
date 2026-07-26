// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Pacer",
    // macOS 15 minimum: the widget appex crashes at ExtensionFoundation
    // bootstrap (MainActor.assumeIsolated trap) on current macOS when built
    // with an older deployment target's concurrency runtime semantics.
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "Pacer",
            path: "Sources/Pacer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "PacerWidgets",
            path: "Sources/PacerWidgets",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                // Xcode compiles appex code with -application-extension;
                // without it (and the matching linker flag) macOS 26's
                // ExtensionFoundation refuses to bootstrap the extension.
                .unsafeFlags(["-application-extension"]),
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-application_extension"]),
            ]
        ),
    ]
)

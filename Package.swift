// swift-tools-version: 6.0
//
// Tidy: a safe macOS cleaner.
// Build with Scripts/build.sh (wraps `swift build` and assembles Tidy.app),
// or open Package.swift in Xcode / use `xcodebuild -scheme Tidy`.
import PackageDescription

let package = Package(
    name: "Tidy",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(name: "TidyCore", targets: ["TidyCore"]),
        .executable(name: "Tidy", targets: ["Tidy"])
    ],
    targets: [
        // UI-free engine: every scan, size, safety and delete decision lives here.
        .target(
            name: "TidyCore",
            path: "Sources/TidyCore",
            swiftSettings: [.define("TIDY_CORE")]
        ),
        // SwiftUI app (main window, menu bar extra, scheduler, notifications).
        .executableTarget(
            name: "Tidy",
            dependencies: ["TidyCore"],
            path: "Sources/Tidy"
        ),
        .testTarget(
            name: "TidyCoreTests",
            dependencies: ["TidyCore"],
            path: "Tests/TidyCoreTests"
        )
    ],
    swiftLanguageModes: [.v5]
)

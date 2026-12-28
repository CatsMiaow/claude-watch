// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeWatch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ClaudeWatch"),
        .testTarget(name: "ClaudeWatchTests", dependencies: ["ClaudeWatch"]),
    ],
    // Swift 5 mode: the app keeps AppKit state in globals and main-thread classes without Sendable annotations.
    swiftLanguageModes: [.v5]
)

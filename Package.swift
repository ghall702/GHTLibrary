// swift-tools-version:5.9
// Builds the app's Copilot logic (GeorgeHallLibrary/Copilot/Core) on its own
// so it can be unit tested with `swift test`. The app compiles the same files.
import PackageDescription

let package = Package(
    name: "CopilotCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CopilotCore", path: "GeorgeHallLibrary/Copilot/Core"),
        .testTarget(name: "CopilotCoreTests", dependencies: ["CopilotCore"], path: "Tests/CopilotCoreTests"),
    ]
)

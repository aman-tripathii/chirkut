// swift-tools-version: 6.2
import PackageDescription

// Each feature area is its own target so the compiler enforces the boundaries.
// Add a target when its phase starts (see docs/ROADMAP.md), not before.
let package = Package(
    name: "Chirkut",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Chirkut", targets: ["Chirkut"]),
    ],
    targets: [
        // The menu-bar app. Composition root only: wires modules together, holds no feature logic.
        .executableTarget(
            name: "Chirkut",
            dependencies: ["NotchShell", "AgentBridge"]
        ),

        // The island itself: geometry, the panel, expand and collapse.
        .target(name: "NotchShell"),

        // Coding agents (Claude Code first): hook wire protocol, socket policy, later the server.
        .target(name: "AgentBridge"),

        .testTarget(name: "NotchShellTests", dependencies: ["NotchShell"]),
        .testTarget(name: "AgentBridgeTests", dependencies: ["AgentBridge"]),
    ]
)

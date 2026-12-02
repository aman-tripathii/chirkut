// swift-tools-version: 6.2
import PackageDescription

// Each feature area is its own target so the compiler enforces the boundaries.
// Add a target when its phase starts (see docs/ROADMAP.md), not before.
let package = Package(
    name: "Chirkut",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Chirkut", targets: ["Chirkut"]),
        .executable(name: "chirkut-hook", targets: ["chirkut-hook"]),
        .executable(name: "chirkut-cli", targets: ["chirkut-cli"]),
    ],
    targets: [
        // The menu-bar app. Composition root only: wires modules together, holds no feature logic.
        .executableTarget(
            name: "Chirkut",
            dependencies: ["NotchShell", "AgentBridge", "MediaKit", "Assistant", "CalendarKit"],
            // Privacy usage strings for the bare debug binary; see packaging/Embedded-Info.plist.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", Context.packageDirectory + "/packaging/Embedded-Info.plist",
            ])]
        ),

        // The command agents' hooks run. Tiny, fails open, see Sources/chirkut-hook/main.swift.
        .executableTarget(
            name: "chirkut-hook",
            dependencies: ["AgentBridge"]
        ),

        // Developer and support tool: hook status, preview, install, uninstall.
        .executableTarget(
            name: "chirkut-cli",
            dependencies: ["AgentBridge", "Assistant"]
        ),

        // The island itself: geometry, the panel, expand and collapse.
        .target(name: "NotchShell"),

        // Coding agents (Claude Code first): hook wire protocol, socket server and client.
        .target(name: "AgentBridge"),

        // Now playing: Music and Spotify through their public AppleScript dictionaries.
        .target(name: "MediaKit"),

        // The assistant: chat providers (Apple's on-device model first) and the conversation.
        .target(name: "Assistant"),

        // Upcoming events through EventKit, read only.
        .target(name: "CalendarKit"),

        .testTarget(name: "NotchShellTests", dependencies: ["NotchShell"]),
        .testTarget(name: "AgentBridgeTests", dependencies: ["AgentBridge"]),
        .testTarget(name: "MediaKitTests", dependencies: ["MediaKit"]),
        .testTarget(name: "AssistantTests", dependencies: ["Assistant"]),
        .testTarget(name: "CalendarKitTests", dependencies: ["CalendarKit"]),
    ]
)

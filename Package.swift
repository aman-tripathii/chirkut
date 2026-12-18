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
        .executable(name: "chirkut-browser-host", targets: ["chirkut-browser-host"]),
    ],
    dependencies: [
        // Signed auto-updates (MIT). Embedded and signed in scripts/package.sh.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
        // Runs WebAssembly in-process (MIT): the run_javascript tool's QuickJS-ng, with no file system or network.
        .package(url: "https://github.com/swiftwasm/WasmKit.git", exact: "0.5.1"),
    ],
    targets: [
        // The menu-bar app. Composition root only: wires modules together, holds no feature logic.
        .executableTarget(
            name: "Chirkut",
            dependencies: ["NotchShell", "AgentBridge", "MediaKit", "Assistant", "CalendarKit", "BrowserBridge",
                           .product(name: "Sparkle", package: "Sparkle")],
            // Privacy usage strings for the bare debug binary; see packaging/Embedded-Info.plist.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", Context.packageDirectory + "/packaging/Embedded-Info.plist",
                // Find the embedded Sparkle.framework in the packaged .app bundle.
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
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

        // Chrome's native messaging host: Chrome starts it for the Chirkut extension, and it relays
        // messages to the app's browser socket. See Sources/BrowserBridge.
        .executableTarget(
            name: "chirkut-browser-host",
            dependencies: ["BrowserBridge"]
        ),

        // Development only: the stand-in app the task suite's multi-step tasks run in.
        // Wrapped as "Suite Desk.app" by scripts/suite-desk.sh; never packaged.
        .executableTarget(name: "suite-desk"),

        // The browser channel: native messaging framing, the app-side socket, the host manifest.
        .target(name: "BrowserBridge", dependencies: ["AgentBridge"]),

        // The island itself: geometry, the panel, expand and collapse.
        .target(name: "NotchShell"),

        // Coding agents (Claude Code first): hook wire protocol, socket server and client.
        .target(name: "AgentBridge"),

        // Now playing: Music and Spotify through their public AppleScript dictionaries.
        .target(name: "MediaKit", dependencies: ["BundleTools"]),

        // The assistant: chat providers (Apple's on-device model first) and the conversation.
        .target(name: "Assistant", dependencies: ["BundleTools", "CEar",
                                                  .product(name: "WasmKit", package: "WasmKit"),
                                                  .product(name: "WasmKitWASI", package: "WasmKit")]),

        // A second recogniser and a voice print, loaded at run time from libraries in the app.
        .target(name: "CEar", exclude: ["vendor"]),

        // Runs helpers bundled in a downloaded app (the media adapter, the model engine).
        .target(name: "BundleTools"),

        // Upcoming events through EventKit, read only.
        .target(name: "CalendarKit"),

        .testTarget(name: "NotchShellTests", dependencies: ["NotchShell"]),
        .testTarget(name: "NotchWindowTests", dependencies: ["NotchShell"]),
        .testTarget(name: "AgentBridgeTests", dependencies: ["AgentBridge"]),
        .testTarget(name: "BundleToolsTests", dependencies: ["BundleTools"]),
        .testTarget(name: "MediaKitTests", dependencies: ["MediaKit"]),
        .testTarget(name: "AssistantTests", dependencies: ["Assistant"]),
        .testTarget(name: "CalendarKitTests", dependencies: ["CalendarKit"]),
        .testTarget(name: "BrowserBridgeTests", dependencies: ["BrowserBridge"]),
    ]
)

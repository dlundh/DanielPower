// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DanielPower",
    platforms: [.macOS(.v14)],
    targets: [
        // Thin C layer over the AppleSMC user client (struct layout must match the kernel's exactly).
        .target(
            name: "SMCKit",
            path: "Sources/SMCKit",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Constants, XPC protocol, status model and Swift SMC wrappers shared by every binary.
        .target(
            name: "DPShared",
            dependencies: ["SMCKit"],
            path: "Sources/DPShared"
        ),
        // Root LaunchDaemon that performs SMC writes and pmset changes on behalf of the app.
        .executableTarget(
            name: "DanielPowerHelper",
            dependencies: ["SMCKit", "DPShared"],
            path: "Sources/DanielPowerHelper"
        ),
        // Menu bar app.
        .executableTarget(
            name: "DanielPower",
            dependencies: ["SMCKit", "DPShared"],
            path: "Sources/DanielPower",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("ServiceManagement")]
        ),
        // Command-line control / status tool.
        .executableTarget(
            name: "dpctl",
            dependencies: ["SMCKit", "DPShared"],
            path: "Sources/dpctl"
        ),
    ],
    swiftLanguageVersions: [.v5]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-voicememos-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "VoiceMemosMCPCore"),
        .executableTarget(
            name: "apple-voicememos-mcp",
            dependencies: ["VoiceMemosMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "VoiceMemosMCPCoreTests", dependencies: ["VoiceMemosMCPCore"]),
    ]
)

// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentScreen",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AgentScreen", targets: ["AgentScreen"])
    ],
    targets: [
        .executableTarget(
            name: "AgentScreen",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("IOSurface"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ApplicationServices")
            ]
        )
    ]
)

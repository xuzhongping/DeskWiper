// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DeskWiper",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DeskWiper", targets: ["DeskWiper"])
    ],
    targets: [
        .executableTarget(
            name: "DeskWiper",
            path: "Sources/DeskWiper",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)

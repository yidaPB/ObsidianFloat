// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ObsidianFloat",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ObsidianFloatCore", targets: ["ObsidianFloatCore"]),
        .executable(name: "ObsidianFloat", targets: ["ObsidianFloat"])
    ],
    targets: [
        .target(
            name: "ObsidianFloatCore",
            path: "Sources/ObsidianFloatCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "ObsidianFloat",
            dependencies: ["ObsidianFloatCore"],
            path: "Sources/ObsidianFloat",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "ObsidianFloatVerify",
            dependencies: ["ObsidianFloatCore"],
            path: "Sources/ObsidianFloatVerify"
        )
    ]
)

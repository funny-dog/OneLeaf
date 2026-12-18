// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OneLeaf",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "OneLeafCore",
            targets: ["OneLeafCore"]
        ),
        .executable(
            name: "OneLeaf",
            targets: ["OneLeafApp"]
        )
    ],
    targets: [
        .target(
            name: "OneLeafCore",
            dependencies: [],
            path: "Sources/OneLeafCore",
            linkerSettings: [
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "OneLeafApp",
            dependencies: ["OneLeafCore"],
            path: "Sources/OneLeafApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("QuickLookThumbnailing")
            ]
        ),
        .testTarget(
            name: "OneLeafCoreTests",
            dependencies: ["OneLeafCore"],
            path: "Tests/OneLeafCoreTests"
        )
    ]
)

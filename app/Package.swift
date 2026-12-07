// swift-tools-version: 5.9
// Space-Clean desktop app: a SwiftUI window over the `sc` command line.
// Open this file in Xcode, or run `swift run` from this folder.
import PackageDescription

let package = Package(
    name: "SpaceClean",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SpaceClean", targets: ["SpaceClean"]),
    ],
    targets: [
        .executableTarget(
            name: "SpaceClean",
            path: "Sources/SpaceClean"
        ),
        .testTarget(
            name: "SpaceCleanTests",
            dependencies: ["SpaceClean"],
            path: "Tests/SpaceCleanTests"
        ),
    ]
)

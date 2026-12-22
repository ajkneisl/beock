// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BeockKit",
    platforms: [.iOS(.v26), .watchOS("10.6"), .macOS(.v26)],
    products: [
        .library(name: "BeockKit", targets: ["BeockKit"]),
    ],
    targets: [
        .target(
            name: "BeockKit"
        ),
        .testTarget(
            name: "BeockKitTests",
            dependencies: ["BeockKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Downloads",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Downloads", targets: ["Downloads"])
    ],
    targets: [
        .executableTarget(
            name: "Downloads",
            path: "Sources/Downloads"
        )
    ]
)

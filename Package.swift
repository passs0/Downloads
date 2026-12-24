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
        .target(
            name: "DownloadsCore",
            path: "Sources/DownloadsCore"
        ),
        .executableTarget(
            name: "Downloads",
            dependencies: ["DownloadsCore"],
            path: "Sources/Downloads"
        ),
        .testTarget(
            name: "DownloadsCoreTests",
            dependencies: ["DownloadsCore"],
            path: "Tests/DownloadsCoreTests"
        )
    ]
)

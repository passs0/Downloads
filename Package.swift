// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DirectLinkResolver",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DirectLinkResolver", targets: ["DirectLinkResolver"])
    ],
    targets: [
        .executableTarget(
            name: "DirectLinkResolver",
            path: "Sources/DirectLinkResolver"
        )
    ]
)

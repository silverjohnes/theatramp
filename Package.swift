// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "theatramp",
    platforms: [.macOS("15.0")],
    targets: [
        .executableTarget(
            name: "theatramp",
            path: "Sources/theatramp"
        )
    ]
)

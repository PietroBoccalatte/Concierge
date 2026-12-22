// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PaperFinder",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "PaperFinder",
            path: "Sources/PaperFinder"
        )
    ]
)

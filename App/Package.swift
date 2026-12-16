// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clewline",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "clewline", targets: ["ClewlineApp"])],
    targets: [
        .target(name: "ClewlineCore"),
        .executableTarget(name: "ClewlineApp", dependencies: ["ClewlineCore"]),
        .testTarget(name: "ClewlineCoreTests", dependencies: ["ClewlineCore"], resources: [.copy("Fixtures")]),
    ]
)

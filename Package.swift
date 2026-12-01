// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "doornamer",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "doornamer", targets: ["Doornamer"])],
    targets: [
        .executableTarget(name: "Doornamer"),
        .testTarget(name: "DoornamerTests", dependencies: ["Doornamer"])
    ]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacDynPaperKit",
    defaultLocalization: "en",
    platforms: [.macOS("27.0"), .iOS("27.0")],
    products: [
        .library(name: "MacDynPaperKit", targets: ["MacDynPaperKit"]),
        .executable(name: "mdp", targets: ["mdp"]),
    ],
    targets: [
        .target(name: "MacDynPaperKit"),
        .executableTarget(name: "mdp", dependencies: ["MacDynPaperKit"]),
        .testTarget(name: "MacDynPaperKitTests", dependencies: ["MacDynPaperKit"]),
    ]
)

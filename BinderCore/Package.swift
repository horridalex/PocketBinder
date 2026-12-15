// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "BinderCore",
    platforms: [.iOS(.v16), .macOS(.v12)],
    products: [.library(name: "BinderCore", targets: ["BinderCore"])],
    targets: [
        .target(name: "BinderCore"),
        .testTarget(name: "BinderCoreTests", dependencies: ["BinderCore"]),
    ]
)

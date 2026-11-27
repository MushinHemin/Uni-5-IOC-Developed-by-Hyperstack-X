// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UniNative",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "UniNative", targets: ["UniNative"])],
    targets: [
        .target(name: "UniNativeCore"),
        .executableTarget(name: "UniNative", dependencies: ["UniNativeCore"]),
        .testTarget(name: "UniNativeCoreTests", dependencies: ["UniNativeCore"])
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UniNative",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "UniNative", targets: ["UniNative"]),
        .library(name: "UniGlassEngine", targets: ["UniGlassEngine"]),
        .library(name: "UniMotionEngine", targets: ["UniMotionEngine"])
    ],
    targets: [
        .target(name: "UniNativeCore"),
        .target(name: "UniGlassEngine"),
        .target(name: "UniMotionEngine"),
        .executableTarget(name: "UniNative", dependencies: ["UniNativeCore", "UniGlassEngine", "UniMotionEngine"]),
        .testTarget(name: "UniNativeCoreTests", dependencies: ["UniNativeCore"])
    ]
)

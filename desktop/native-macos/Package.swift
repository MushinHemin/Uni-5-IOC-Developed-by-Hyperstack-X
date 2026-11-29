// swift-tools-version: 5.9
import PackageDescription
import Foundation

let webRTC: Target = ProcessInfo.processInfo.environment["UNI_USE_LOCAL_WEBRTC"] == "1"
    ? .binaryTarget(name: "LiveKitWebRTC", path: ".build/resonance-vendor/LiveKitWebRTC.xcframework")
    : .binaryTarget(
        name: "LiveKitWebRTC",
        url: "https://github.com/livekit/webrtc-xcframework/releases/download/144.7559.15/LiveKitWebRTC.xcframework.zip",
        checksum: "2edf0cd197590157d5f07c1c619d6eab302711c5e9a6dc0e81b08c7989375821"
    )

let package = Package(
    name: "UniNative",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "UniNative", targets: ["UniNative"]),
        .library(name: "UniCacheCore", targets: ["UniCacheCore"]),
        .library(name: "UniMessageCore", targets: ["UniMessageCore"]),
        .library(name: "UniAudioCore", targets: ["UniAudioCore"]),
        .library(name: "UniCallNative", targets: ["UniCallNative"]),
        .library(name: "UniNativeEditor", targets: ["UniNativeEditor"]),
        .library(name: "UniGlassEngine", targets: ["UniGlassEngine"]),
        .library(name: "UniMotionEngine", targets: ["UniMotionEngine"])
    ],
    targets: [
        webRTC,
        .target(name: "UniAudioCore"),
        .target(name: "UniCallNative", dependencies: ["LiveKitWebRTC", "UniNativeCore"]),
        .target(name: "UniMessageCore"),
        .target(name: "UniCacheCore"),
        .target(name: "UniNativeCore", dependencies: ["UniMessageCore"]),
        .target(name: "UniGlassEngine"),
        .target(name: "UniNativeEditor"),
        .target(name: "UniMotionEngine"),
        .executableTarget(name: "UniNative", dependencies: ["UniNativeCore", "UniNativeEditor", "UniAudioCore", "UniCallNative", "UniGlassEngine", "UniMotionEngine", "UniCacheCore"]),
        .testTarget(name: "UniNativeCoreTests", dependencies: ["UniNativeCore", "UniNativeEditor", "UniAudioCore", "UniCallNative", "LiveKitWebRTC", "UniMessageCore", "UniCacheCore", "UniMotionEngine"])
    ]
)

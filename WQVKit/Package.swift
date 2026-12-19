// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WQVKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WQVKit", targets: ["WQVKit"]),
        .executable(name: "wqv", targets: ["wqv"]),
        .executable(name: "WristCameraConnect", targets: ["WristCameraConnect"]),
    ],
    targets: [
        .target(name: "WQVKit"),
        .executableTarget(name: "wqv", dependencies: ["WQVKit"]),
        .executableTarget(name: "WristCameraConnect", dependencies: ["WQVKit"]),
        .testTarget(name: "WQVKitTests", dependencies: ["WQVKit"]),
    ]
)

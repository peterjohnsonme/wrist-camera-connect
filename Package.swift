// swift-tools-version: 6.0
import PackageDescription

// One package for every platform:
//   WQVKit                  the WQV-1 protocol, serial ports, adapter detection, photo decoding
//   WristCameraConnectCore  the app's shared logic: library, downloads, wording
//   WristCameraConnect      the app: SwiftUI on macOS, Win32 on Windows
//   wqv                     command-line tool (macOS, Windows, Linux)
let package = Package(
    name: "WristCameraConnect",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WQVKit", targets: ["WQVKit"]),
        .executable(name: "wqv", targets: ["wqv"]),
        .executable(name: "WristCameraConnect", targets: ["WristCameraConnect"]),
    ],
    targets: [
        .target(name: "WQVKit"),
        .target(name: "WristCameraConnectCore", dependencies: ["WQVKit"]),
        .executableTarget(name: "wqv", dependencies: ["WQVKit"]),
        .executableTarget(
            name: "WristCameraConnect",
            dependencies: ["WQVKit", "WristCameraConnectCore"],
            linkerSettings: [
                // A windowed app: no console window, but still started through main().
                // The app icon, as a compiled resource (scripts/make-icons.mjs makes it).
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup",
                              "-Xlinker", Context.packageDirectory + "/assets/AppIcon.res"],
                             .when(platforms: [.windows])),
                .linkedLibrary("comctl32", .when(platforms: [.windows])),
                .linkedLibrary("comdlg32", .when(platforms: [.windows])),
                .linkedLibrary("gdi32", .when(platforms: [.windows])),
                .linkedLibrary("shell32", .when(platforms: [.windows])),
                .linkedLibrary("ole32", .when(platforms: [.windows])),
            ]
        ),
        .target(name: "WQVTestSupport", dependencies: ["WQVKit"], path: "Tests/WQVTestSupport"),
        .testTarget(name: "WQVKitTests", dependencies: ["WQVKit", "WQVTestSupport"]),
        .testTarget(name: "WristCameraConnectCoreTests", dependencies: ["WristCameraConnectCore", "WQVTestSupport"]),
    ]
)

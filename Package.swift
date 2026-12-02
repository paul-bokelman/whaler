// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Whaler",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Whaler", targets: ["Whaler"]),
    ],
    targets: [
        // Docker Engine API client: no UI, no dependencies.
        .target(name: "WhalerCore"),
        // The SwiftUI app (menu bar extra + main window).
        .executableTarget(name: "Whaler", dependencies: ["WhalerCore"]),
        .testTarget(name: "WhalerCoreTests", dependencies: ["WhalerCore"]),
    ]
)

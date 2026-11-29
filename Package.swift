// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnipLiteMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SnipLiteMac", targets: ["SnipLiteMac"])
    ],
    targets: [
        // Pure logic (geometry, file naming, OCR text layout); no AppKit, unit tested.
        .target(name: "SnipCore", path: "Sources/SnipCore"),
        .executableTarget(
            name: "SnipLiteMac",
            dependencies: ["SnipCore"],
            path: "Sources/SnipLiteMac"
        ),
        .testTarget(name: "SnipCoreTests", dependencies: ["SnipCore"], path: "Tests/SnipCoreTests")
    ]
)

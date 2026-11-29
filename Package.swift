// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ViewShot",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ViewShot", targets: ["ViewShot"])
    ],
    targets: [
        // Pure logic (geometry, file naming, OCR text layout); no AppKit, unit tested.
        .target(name: "ViewShotCore", path: "Sources/ViewShotCore"),
        .executableTarget(
            name: "ViewShot",
            dependencies: ["ViewShotCore"],
            path: "Sources/ViewShot"
        ),
        .testTarget(name: "ViewShotCoreTests", dependencies: ["ViewShotCore"], path: "Tests/ViewShotCoreTests")
    ]
)

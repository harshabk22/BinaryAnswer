// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotchAnswer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NotchAnswer", targets: ["NotchAnswer"]),
    ],
    targets: [
        // Platform services + pure logic (unit-testable, no UI).
        .target(
            name: "NotchAnswerCore",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security"),
            ]
        ),
        // AppKit/SwiftUI shell: menu bar agent + notch HUD.
        .executableTarget(
            name: "NotchAnswer",
            dependencies: ["NotchAnswerCore"]
        ),
        .testTarget(
            name: "NotchAnswerCoreTests",
            dependencies: ["NotchAnswerCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Tandem",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "Tandem", targets: ["Tandem"])
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.4", traits: [])
    ],
    targets: [
        .executableTarget(
            name: "Tandem",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/Tandem",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Speech"),
                .linkedFramework("CoreML"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreText"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "TandemTests",
            dependencies: ["Tandem"],
            path: "Tests/TandemTests"
        )
    ]
)

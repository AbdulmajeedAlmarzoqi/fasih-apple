// swift-tools-version: 6.0
// FasihKit: the engine, text pipeline and shared code of Fasih for Apple platforms.
// The app and its speech-synthesis extension (App/) link these libraries.
import PackageDescription

let package = Package(
    name: "FasihKit",
    platforms: [.iOS(.v17), .macOS(.v14), .visionOS(.v1)],
    products: [
        .library(name: "FasihText", targets: ["FasihText"]),
    ],
    targets: [
        // Fasih's Arabic/French text pipeline, ported from the NVDA add-on's Python.
        .target(name: "FasihText", path: "Sources/FasihText"),
        .testTarget(name: "FasihTextTests", dependencies: ["FasihText"], path: "Tests/FasihTextTests"),
    ],
    swiftLanguageModes: [.v5],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx17
)

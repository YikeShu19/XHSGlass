// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "XHSGlassCore",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "XHSGlassCore", targets: ["XHSGlassCore"])
    ],
    targets: [
        .target(name: "XHSGlassCore"),
        .testTarget(name: "XHSGlassCoreTests", dependencies: ["XHSGlassCore"])
    ]
)

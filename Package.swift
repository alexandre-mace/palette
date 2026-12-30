// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "palette",
    platforms: [.macOS("14.4")],
    products: [
        .library(name: "PaletteKit", targets: ["PaletteKit"]),
        .executable(name: "Palette", targets: ["Palette"]),
    ],
    targets: [
        .target(name: "PaletteKit", resources: [.copy("Resources")]),
        .executableTarget(name: "Palette", dependencies: ["PaletteKit"]),
        .testTarget(name: "PaletteKitTests", dependencies: ["PaletteKit"]),
    ]
)

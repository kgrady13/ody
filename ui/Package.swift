// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ody",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Ody", targets: ["Ody"]),
        .executable(name: "arcy-mcp", targets: ["ArcyMCP"]),
    ],
    dependencies: [
        .package(path: "../devkit"),
        // The version Arc bundles, for its public suffix list.
        .package(url: "https://github.com/Dashlane/SwiftDomainParser", exact: "1.0.0"),
        // Ody's own choice of version: Arc bundles a fork of 2.9.4.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "Ody",
            dependencies: [
                .product(name: "DevKit", package: "devkit"),
                .product(name: "DevKitLive", package: "devkit"),
                .product(name: "DomainParser", package: "SwiftDomainParser"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            resources: [
                .copy("Resources/ThemeTextures"), .copy("Resources/AppIcons"), .copy("Resources/mark-github.svg"),
                .copy("Resources/web_content_behavior.json"), .copy("Resources/Credits.html"),
            ],
            // SwiftPM gives the executable no path to the bundle's Frameworks, where Sparkle.framework goes.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "ArcyMCP"),
    ]
)

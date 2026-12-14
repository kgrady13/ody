// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ody",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Ody", targets: ["Ody"])],
    dependencies: [
        .package(path: "../devkit"),
        // The version Arc bundles, for its public suffix list.
        .package(url: "https://github.com/Dashlane/SwiftDomainParser", exact: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Ody",
            dependencies: [
                .product(name: "DevKit", package: "devkit"),
                .product(name: "DevKitLive", package: "devkit"),
                .product(name: "DomainParser", package: "SwiftDomainParser"),
            ],
            resources: [
                .copy("Resources/ThemeTextures"), .copy("Resources/mark-github.svg"),
                .copy("Resources/web_content_behavior.json"), .copy("Resources/Credits.html"),
            ]
        )
    ]
)

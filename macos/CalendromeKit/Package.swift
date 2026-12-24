// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CalendromeKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CalendromeKit", targets: ["CalendromeKit"]),
        .library(name: "CalendromeUI", targets: ["CalendromeUI"]),
        .executable(name: "calendrome-snap", targets: ["calendrome-snap"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.6"),
    ],
    targets: [
        // UI-free: Foundation and CoreGraphics only.
        .target(name: "CalendromeKit", exclude: ["Timeline/README.md", "Panels/README.md"]),
        // SwiftUI/AppKit. One directory per owner: see macos/ARCHITECTURE.md.
        .target(
            name: "CalendromeUI",
            dependencies: [
                "CalendromeKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ]
        ),
        // Renders registered views to PNG: `swift run calendrome-snap --list`.
        .executableTarget(name: "calendrome-snap", dependencies: ["CalendromeUI"]),
        .testTarget(
            name: "CalendromeKitTests",
            dependencies: ["CalendromeKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "CalendromeUITests", dependencies: ["CalendromeUI"]),
    ],
    swiftLanguageModes: [.v6]
)

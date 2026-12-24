// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CalendromeKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CalendromeKit", targets: ["CalendromeKit"]),
    ],
    targets: [
        .target(name: "CalendromeKit", exclude: ["Timeline/README.md", "Panels/README.md"]),
        .testTarget(
            name: "CalendromeKitTests",
            dependencies: ["CalendromeKit"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)

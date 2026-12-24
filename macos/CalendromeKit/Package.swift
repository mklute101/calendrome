// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CalendromeKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CalendromeKit", targets: ["CalendromeKit"]),
        .library(name: "CalendromeUI", targets: ["CalendromeUI"]),
        .library(name: "CalendromeWidgetViews", targets: ["CalendromeWidgetViews"]),
        .executable(name: "calendrome-snap", targets: ["calendrome-snap"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.6"),
    ],
    targets: [
        // UI-free: Foundation and CoreGraphics only.
        .target(name: "CalendromeKit", exclude: ["Timeline/README.md", "Panels/README.md"]),
        // The widgets' SwiftUI views, over Kit only: the sandboxed widget
        // extension links this and never SwiftTerm or the app's UI.
        .target(name: "CalendromeWidgetViews", dependencies: ["CalendromeKit"]),
        // SwiftUI/AppKit. One directory per owner: see macos/ARCHITECTURE.md.
        .target(
            name: "CalendromeUI",
            dependencies: [
                "CalendromeKit",
                "CalendromeWidgetViews",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ]
        ),
        // Renders registered views to PNG: `swift run calendrome-snap --list`.
        .executableTarget(name: "calendrome-snap", dependencies: ["CalendromeUI"]),
        // The widget extension's data path as a command-line tool, so it can
        // be run inside the extension's sandbox: scripts/widget-probe.sh.
        .executableTarget(name: "calendrome-widget-probe", dependencies: ["CalendromeKit"]),
        .testTarget(
            name: "CalendromeKitTests",
            dependencies: ["CalendromeKit"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "CalendromeUITests", dependencies: ["CalendromeUI"]),
    ],
    swiftLanguageModes: [.v6]
)

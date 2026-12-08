// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SwissKit",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Pinned to an exact release: Apple's cmark-gfm fork (Markdown → HTML).
        .package(url: "https://github.com/swiftlang/swift-cmark", exact: "0.9.0"),
    ],
    targets: [
        // System zlib, used by the indexed-PNG encoder.
        .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
        .executableTarget(
            name: "SwissKit",
            dependencies: [
                "CZlib",
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ],
            path: "Sources/SwissKit",
            exclude: [],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release))]
        ),
        .testTarget(
            name: "SwissKitTests",
            dependencies: ["SwissKit"],
            path: "Tests/SwissKitTests"
        ),
    ]
)

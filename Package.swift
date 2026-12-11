// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "vtx",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "vtx",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ],
            path: "Sources/VTX"
        ),
    ]
)

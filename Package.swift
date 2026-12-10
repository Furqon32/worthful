// swift-tools-version: 6.0
//
// Lets the code build and the tests run without an Xcode project, e.g. on GitHub Actions
// (see .github/workflows/tests.yml). The real app still uses the Xcode project from the README;
// App/WorthfulApp.swift (the @main entry point) is left out here because a library can't have one.

import PackageDescription

let package = Package(
    name: "Worthful",
    platforms: [.iOS(.v18)],
    products: [
        .library(name: "Worthful", targets: ["Worthful"])
    ],
    targets: [
        .target(
            name: "Worthful",
            path: "Worthful",
            exclude: ["App"]
        ),
        .testTarget(
            name: "WorthfulTests",
            dependencies: ["Worthful"],
            path: "WorthfulTests"
        )
    ]
)

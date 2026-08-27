// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "tuckie",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "tuckie",
            path: "Sources",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)

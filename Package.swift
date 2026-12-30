// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Bistre",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "BistreCore", targets: ["BistreCore"]),
        .executable(name: "Bistre", targets: ["Bistre"])
    ],
    targets: [
        .target(
            name: "BistreCore",
            path: "Sources/BistreCore",
            linkerSettings: [
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "Bistre",
            dependencies: ["BistreCore"],
            path: "Sources/Bistre",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("WebKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "BistreCoreTests",
            dependencies: ["BistreCore"],
            path: "Tests/BistreCoreTests"
        )
    ]
)

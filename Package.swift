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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4")
    ],
    targets: [
        .target(
            name: "BistreCore",
            path: "Sources/BistreCore",
            linkerSettings: [
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "Bistre",
            dependencies: [
                "BistreCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/Bistre",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("WebKit"),
                .linkedFramework("Carbon"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "BistreCoreTests",
            dependencies: ["BistreCore"],
            path: "Tests/BistreCoreTests"
        )
    ]
)

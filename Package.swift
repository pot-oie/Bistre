// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Bistre",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Bistre", targets: ["Bistre"])
    ],
    targets: [
        .executableTarget(
            name: "Bistre",
            path: "Sources/Bistre",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("WebKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit")
            ]
        )
    ]
)

// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Lumina",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lumina", targets: ["Lumina"]),
    ],
    targets: [
        .target(
            name: "LuminaKit",
            path: "Sources/LuminaKit",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(name: "Lumina", dependencies: ["LuminaKit"], path: "Sources/Lumina"),
        .testTarget(name: "LuminaKitTests", dependencies: ["LuminaKit"], path: "Tests/LuminaKitTests"),
    ]
)

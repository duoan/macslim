// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DeepClean",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "DeepClean", targets: ["DeepClean"]),
        .executable(name: "macslim", targets: ["macslim"]),
    ],
    targets: [
        .target(name: "DeepCleanCore"),
        .executableTarget(name: "DeepClean", dependencies: ["DeepCleanCore"]),
        .executableTarget(name: "macslim", dependencies: ["DeepCleanCore"]),
        .testTarget(name: "DeepCleanCoreTests", dependencies: ["DeepCleanCore"]),
    ]
)

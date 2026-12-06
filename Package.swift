// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Qingo",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Qingo", targets: ["Qingo"]),
        .executable(name: "qingo-mcp", targets: ["QingoMCP"])
    ],
    targets: [
        .executableTarget(name: "Qingo", path: "Sources/Qingo"),
        .executableTarget(name: "QingoMCP", path: "Sources/QingoMCP"),
        .testTarget(name: "QingoTests", dependencies: ["Qingo"])
    ]
)

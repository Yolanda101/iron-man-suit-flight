// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "IronManSuitFlight",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "SuitFlight", targets: ["SuitFlight"]),
        .executable(name: "SuitTrace", targets: ["SuitTrace"]),
        .executable(name: "SuitLab", targets: ["SuitLab"])
    ],
    targets: [
        .target(name: "SuitFlight"),
        .executableTarget(name: "SuitTrace", dependencies: ["SuitFlight"]),
        .executableTarget(name: "SuitLab", dependencies: ["SuitFlight"]),
        .testTarget(name: "SuitFlightTests", dependencies: ["SuitFlight"])
    ]
)

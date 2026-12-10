// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Seatswap",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SeatswapCore", targets: ["SeatswapCore"]),
        .executable(name: "Seatswap", targets: ["Seatswap"]),
    ],
    targets: [
        .target(name: "SeatswapCore"),
        .executableTarget(name: "Seatswap", dependencies: ["SeatswapCore"]),
        .executableTarget(name: "seatswap-launcher", dependencies: ["SeatswapCore"], path: "Sources/SeatswapLauncher"),
        .executableTarget(name: "seatswap-demo-data", dependencies: ["SeatswapCore"], path: "Sources/SeatswapDemoData"),
        .testTarget(name: "SeatswapCoreTests", dependencies: ["SeatswapCore"]),
    ]
)

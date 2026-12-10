// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClaudeAccounts",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClaudeAccountsCore", targets: ["ClaudeAccountsCore"]),
        .executable(name: "ClaudeAccounts", targets: ["ClaudeAccounts"]),
    ],
    targets: [
        .target(name: "ClaudeAccountsCore"),
        .executableTarget(name: "ClaudeAccounts", dependencies: ["ClaudeAccountsCore"]),
        .testTarget(name: "ClaudeAccountsCoreTests", dependencies: ["ClaudeAccountsCore"]),
    ]
)

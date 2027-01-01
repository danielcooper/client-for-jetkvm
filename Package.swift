// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CloudCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "CloudCore", targets: ["CloudCore"])],
    targets: [
        .target(name: "CloudCore", path: "JetKVM/Cloud", exclude: ["CloudAccount.swift", "CloudBrowserLogin.swift"]),
        .testTarget(name: "CloudCoreTests", dependencies: ["CloudCore"], path: "Tests/CloudCoreTests")
    ]
)

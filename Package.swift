// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FilamentCore", platforms: [.macOS(.v12), .iOS(.v16)], products: [.library(name: "FilamentCore", targets: ["FilamentCore"])], targets: [.target(name: "FilamentCore", path: "Sources/Core"), .testTarget(name: "FilamentCoreTests", dependencies: ["FilamentCore"], path: "Tests")])

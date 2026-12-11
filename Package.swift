// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "UphillSwift",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .executable(name: "uphill-swift", targets: ["CLI"]),
    .library(name: "UphillSwift", targets: ["UphillSwift"]),
    .library(name: "UphillProbe", targets: ["UphillProbe"]),
  ],
  targets: [
    .executableTarget(name: "CLI", dependencies: ["UphillSwift"]),
    .target(name: "UphillProbe"),
    .target(name: "UphillSwift", dependencies: ["UphillProbe"], resources: [.copy("Resources")]),
    .testTarget(name: "UphillSwiftTests", dependencies: ["UphillSwift", "UphillProbe"]),
  ]
)

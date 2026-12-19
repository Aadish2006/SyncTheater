// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "SyncHostMac",
  platforms: [
    .macOS(.v14),
  ],
  products: [
    .library(name: "SyncHostCore", targets: ["SyncHostCore"]),
    .executable(name: "SyncHostCLI", targets: ["SyncHostCLI"]),
  ],
  targets: [
    .target(
      name: "CSyncProtocol",
      path: "Sources/CSyncProtocol",
      publicHeadersPath: "include"
    ),
    .target(
      name: "SyncHostCore",
      dependencies: ["CSyncProtocol"],
      path: "Sources/SyncHostCore"
    ),
    .executableTarget(
      name: "SyncHostCLI",
      dependencies: ["SyncHostCore"],
      path: "Sources/SyncHostCLI"
    ),
    .testTarget(
      name: "SyncHostCoreTests",
      dependencies: ["SyncHostCore", "CSyncProtocol"],
      path: "Tests/SyncHostCoreTests"
    ),
  ]
)

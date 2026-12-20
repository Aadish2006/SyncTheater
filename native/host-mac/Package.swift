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
    .executable(name: "SyncTheaterHost", targets: ["SyncTheaterHost"]),
  ],
  targets: [
    .target(
      name: "CSyncProtocol",
      path: "Sources/CSyncProtocol",
      publicHeadersPath: "include"
    ),
    .target(
      name: "CSyncOpus",
      path: "Sources/CSyncOpus",
      publicHeadersPath: "include",
      cSettings: [
        .unsafeFlags(["-I/opt/homebrew/opt/opus/include"]),
      ],
      linkerSettings: [
        .unsafeFlags(["/opt/homebrew/opt/opus/lib/libopus.a"]),
      ]
    ),
    .target(
      name: "CTapBridge",
      path: "Sources/CTapBridge",
      publicHeadersPath: "include",
      cSettings: [
        .unsafeFlags(["-fobjc-arc"]),
      ],
      linkerSettings: [
        .linkedFramework("CoreAudio"),
        .linkedFramework("Foundation"),
      ]
    ),
    .target(
      name: "SyncHostCore",
      dependencies: ["CSyncProtocol", "CSyncOpus", "CTapBridge"],
      path: "Sources/SyncHostCore"
    ),
    .executableTarget(
      name: "SyncHostCLI",
      dependencies: ["SyncHostCore"],
      path: "Sources/SyncHostCLI",
      exclude: ["Info.plist"],
      linkerSettings: [
        .unsafeFlags([
          "-Xlinker", "-sectcreate",
          "-Xlinker", "__TEXT",
          "-Xlinker", "__info_plist",
          "-Xlinker", "Sources/SyncHostCLI/Info.plist",
        ]),
      ]
    ),
    .executableTarget(
      name: "SyncTheaterHost",
      dependencies: ["SyncHostCore"],
      path: "Sources/SyncTheaterHost",
      exclude: ["Info.plist"],
      linkerSettings: [
        .unsafeFlags([
          "-Xlinker", "-sectcreate",
          "-Xlinker", "__TEXT",
          "-Xlinker", "__info_plist",
          "-Xlinker", "Sources/SyncTheaterHost/Info.plist",
        ]),
      ]
    ),
    .testTarget(
      name: "SyncHostCoreTests",
      dependencies: ["SyncHostCore", "CSyncProtocol"],
      path: "Tests/SyncHostCoreTests"
    ),
  ]
)

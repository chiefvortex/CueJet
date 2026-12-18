// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "CueJet",
  platforms: [.macOS(.v26)],
  products: [
    .executable(name: "CueJet", targets: ["CueJet"]),
    .executable(name: "cuebench", targets: ["CueBench"]),
  ],
  dependencies: [
    .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: [])
  ],
  targets: [
    .target(name: "Decision"),
    .target(
      name: "CueCore",
      dependencies: ["Decision", .product(name: "FluidAudio", package: "FluidAudio")]),
    .executableTarget(name: "CueJet", dependencies: ["CueCore"]),
    .executableTarget(name: "CueBench", dependencies: ["CueCore"]),
    .testTarget(name: "CueJetTests", dependencies: ["CueJet", "CueCore"]),
    .testTarget(name: "CueCoreTests", dependencies: ["CueCore", "Decision"]),
  ]
)
